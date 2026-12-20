// Router gateway discovery and fingerprinting.
//
// 1. Gateway IP: from the OS (native bridge: LinkProperties routes on Android,
//    Get-NetRoute on Windows, a .1 guess verified by HTTP on iOS).
// 2. UPnP/SSDP: M-SEARCH for an InternetGatewayDevice, then read its device
//    description XML (manufacturer, model, TR-064 / IGD control URLs).
// 3. HTTP fingerprint of the admin page: Server header, auth realm, <title>.
// 4. MAC OUI of the gateway (Windows ARP table; Android 10+ hides it).
//
// Everything stays on the LAN; nothing about the router is sent anywhere.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class UpnpService {
  UpnpService(this.serviceType, this.controlUrl);
  final String serviceType; // e.g. urn:dslforum-org:service:WLANConfiguration:1
  final String controlUrl; // absolute URL
}

class RouterInfo {
  RouterInfo({
    required this.gatewayIp,
    this.vendor,
    this.model,
    this.friendlyName,
    this.macAddress,
    this.adminUrl,
    this.httpServer,
    this.httpTitle,
    this.authRealm,
    this.upnpLocation,
    this.services = const [],
    this.tr064Location,
    this.tr064Services = const [],
  });

  final String gatewayIp;
  String? vendor;
  String? model;
  String? friendlyName;
  String? macAddress;
  String? adminUrl;
  String? httpServer;
  String? httpTitle;
  String? authRealm;
  String? upnpLocation;
  List<UpnpService> services;
  String? tr064Location;
  List<UpnpService> tr064Services;

  bool get hasUpnpIgd => services.any((s) => s.serviceType.contains('WANIPConnection') || s.serviceType.contains('WANPPPConnection'));
  bool get hasTr064 => tr064Services.isNotEmpty;

  /// Key used to pick model-specific guided steps.
  String get vendorKey => (vendor ?? '').toLowerCase();

  String get displayName {
    final parts = [vendor, model].whereType<String>().where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Router at $gatewayIp' : parts.join(' ');
  }
}

class GatewayDiscovery {
  GatewayDiscovery({http.Client? client}) : _http = client ?? http.Client();
  final http.Client _http;

  Future<RouterInfo> discover(String gatewayIp, {String? macAddress}) async {
    final info = RouterInfo(gatewayIp: gatewayIp, macAddress: macAddress);
    if (macAddress != null) info.vendor = ouiVendor(macAddress);
    await Future.wait([
      _fingerprintHttp(info),
      _ssdp(info),
      _tr064(info),
    ]);
    info.vendor ??= _vendorFromStrings([info.httpServer, info.httpTitle, info.authRealm, info.friendlyName]);
    return info;
  }

  // ----------------------------------------------------------------- HTTP
  Future<void> _fingerprintHttp(RouterInfo info) async {
    for (final scheme in ['http', 'https']) {
      try {
        final uri = Uri.parse('$scheme://${info.gatewayIp}/');
        final r = await _http.get(uri).timeout(const Duration(seconds: 3));
        info.adminUrl ??= uri.toString();
        info.httpServer ??= r.headers['server'];
        final realm = RegExp(r'realm="([^"]*)"').firstMatch(r.headers['www-authenticate'] ?? '');
        info.authRealm ??= realm?.group(1);
        final title = RegExp(r'<title[^>]*>([^<]{1,120})</title>', caseSensitive: false).firstMatch(r.body);
        info.httpTitle ??= title?.group(1)?.trim();
        return;
      } catch (_) {
        // try next scheme (self-signed HTTPS certificates fail here; that is fine)
      }
    }
  }

  // ----------------------------------------------------------------- SSDP
  Future<void> _ssdp(RouterInfo info) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      const msg = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n';
      final locations = <String>{};
      socket.listen((e) {
        if (e != RawSocketEvent.read) return;
        final dg = socket!.receive();
        if (dg == null || dg.address.address != info.gatewayIp) return;
        final text = utf8.decode(dg.data, allowMalformed: true);
        final loc = RegExp(r'^LOCATION:\s*(\S+)', multiLine: true, caseSensitive: false).firstMatch(text);
        if (loc != null) locations.add(loc.group(1)!);
      });
      final target = InternetAddress('239.255.255.250');
      socket.send(utf8.encode(msg), target, 1900);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      socket.send(utf8.encode(msg), target, 1900); // UDP: send twice
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      for (final loc in locations) {
        final ok = await _readDescription(loc, info, tr064: false);
        if (ok) break;
      }
    } catch (_) {
      // multicast may be blocked (e.g. iOS without the multicast entitlement)
    } finally {
      socket?.close();
    }
  }

  // ---------------------------------------------------------------- TR-064
  /// TR-064 (CWMP LAN-side) lives on port 49000 on AVM FRITZ!Box and several
  /// ISP-branded routers; its description is at /tr64desc.xml.
  Future<void> _tr064(RouterInfo info) async {
    await _readDescription('http://${info.gatewayIp}:49000/tr64desc.xml', info, tr064: true);
  }

  Future<bool> _readDescription(String location, RouterInfo info, {required bool tr064}) async {
    try {
      final r = await _http.get(Uri.parse(location)).timeout(const Duration(seconds: 3));
      if (r.statusCode != 200) return false;
      final xml = r.body;
      String? tag(String name) =>
          RegExp('<$name>([^<]*)</$name>', caseSensitive: false).firstMatch(xml)?.group(1)?.trim();
      info.vendor ??= _normaliseVendor(tag('manufacturer'));
      info.model ??= [tag('modelName'), tag('modelNumber')].whereType<String>().toSet().join(' ').trim();
      info.friendlyName ??= tag('friendlyName');
      final base = Uri.parse(location);
      final services = <UpnpService>[];
      for (final m in RegExp(r'<service>(.*?)</service>', dotAll: true, caseSensitive: false).allMatches(xml)) {
        final s = m.group(1)!;
        final type = RegExp(r'<serviceType>([^<]+)</serviceType>', caseSensitive: false).firstMatch(s)?.group(1);
        final ctrl = RegExp(r'<controlURL>([^<]+)</controlURL>', caseSensitive: false).firstMatch(s)?.group(1);
        if (type != null && ctrl != null) services.add(UpnpService(type.trim(), base.resolve(ctrl.trim()).toString()));
      }
      if (tr064) {
        info.tr064Location = location;
        info.tr064Services = services;
      } else {
        info.upnpLocation = location;
        info.services = services;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- vendor
  static const _knownVendors = {
    'tp-link': 'TP-Link', 'tplink': 'TP-Link', 'asus': 'ASUS', 'netgear': 'NETGEAR',
    'linksys': 'Linksys', 'd-link': 'D-Link', 'dlink': 'D-Link', 'huawei': 'Huawei',
    'zte': 'ZTE', 'avm': 'AVM FRITZ!Box', 'fritz': 'AVM FRITZ!Box', 'mikrotik': 'MikroTik',
    'ubiquiti': 'Ubiquiti', 'unifi': 'Ubiquiti', 'xiaomi': 'Xiaomi', 'mi router': 'Xiaomi',
    'tenda': 'Tenda', 'nokia': 'Nokia', 'sagemcom': 'Sagemcom', 'technicolor': 'Technicolor',
    'openwrt': 'OpenWrt', 'luci': 'OpenWrt', 'eero': 'eero', 'google': 'Google Nest Wifi',
    'arris': 'ARRIS', 'mercusys': 'Mercusys', 'stc': 'STC (Huawei/ZTE)', 'orange': 'Orange',
    'zyxel': 'Zyxel', 'cisco': 'Cisco', 'synology': 'Synology',
  };

  static String? _normaliseVendor(String? s) {
    if (s == null || s.isEmpty) return null;
    return _vendorFromStrings([s]) ?? s;
  }

  static String? _vendorFromStrings(List<String?> strings) {
    final text = strings.whereType<String>().join(' ').toLowerCase();
    for (final e in _knownVendors.entries) {
      if (text.contains(e.key)) return e.value;
    }
    return null;
  }

  /// Tiny OUI table for the most common home-router makers. A full table
  /// (IEEE MA-L, ~5 MB) can be bundled as an asset in production.
  static String? ouiVendor(String mac) {
    final p = mac.toUpperCase().replaceAll(RegExp('[^0-9A-F]'), '');
    if (p.length < 6) return null;
    const table = {
      '50C7BF': 'TP-Link', 'F4F26D': 'TP-Link', 'C006C3': 'TP-Link', '98DAC4': 'TP-Link', '3460F9': 'TP-Link',
      '04D9F5': 'ASUS', '2C56DC': 'ASUS', 'F832E4': 'ASUS', '107B44': 'ASUS',
      'A040A0': 'NETGEAR', '9C3DCF': 'NETGEAR', 'C40415': 'NETGEAR',
      '00E04C': 'Realtek-based', '3810D5': 'AVM FRITZ!Box', 'C80E14': 'AVM FRITZ!Box', 'E0286D': 'AVM FRITZ!Box',
      '001E58': 'D-Link', 'C4A81D': 'D-Link', '00259E': 'Huawei', '00E0FC': 'Huawei', '48DB50': 'Huawei',
      '34CE00': 'Xiaomi', '64093A': 'Xiaomi', '4C1FCC': 'Huawei', 'E4C2D1': 'Huawei', '00D0D0': 'ZTE', '4CAC0A': 'ZTE',
      '485D36': 'Linksys', 'E8DE27': 'TP-Link', 'B4FBE4': 'Ubiquiti', '788A20': 'Ubiquiti', '4C5E0C': 'MikroTik', 'CC2DE0': 'MikroTik',
    };
    return table[p.substring(0, 6)];
  }

  void close() => _http.close();
}
