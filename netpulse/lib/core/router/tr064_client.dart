// Automated router configuration over standard LAN-side protocols.
//
// * TR-064 (Broadband Forum) — authenticated SOAP with HTTP Digest auth.
//   Supported on AVM FRITZ!Box and many ISP CPEs. We use only standard
//   actions: WLANConfiguration Get/SetChannel and LANHostConfigManagement
//   Get/SetDNSServer.
// * UPnP IGD — unauthenticated, read-only here (WAN IP, link status).
//
// Every write first reads the current value so the caller can store a
// rollback snapshot. Credentials are passed in per call and never persisted
// by this class.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'gateway_discovery.dart';

class RouterAuthException implements Exception {
  RouterAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SoapClient {
  SoapClient({http.Client? client, this.username, this.password}) : _http = client ?? http.Client();
  final http.Client _http;
  final String? username;
  final String? password;

  Future<Map<String, String>> call(UpnpService svc, String action, [Map<String, String> args = const {}]) async {
    final argXml = args.entries.map((e) => '<${e.key}>${_esc(e.value)}</${e.key}>').join();
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$action xmlns:u="${svc.serviceType}">$argXml</u:$action></s:Body></s:Envelope>';
    final headers = {
      'Content-Type': 'text/xml; charset="utf-8"',
      'SOAPAction': '"${svc.serviceType}#$action"',
    };
    final uri = Uri.parse(svc.controlUrl);
    var resp = await _http.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 8));
    if (resp.statusCode == 401 && username != null) {
      final challenge = resp.headers['www-authenticate'] ?? '';
      headers['Authorization'] = _digest(challenge, 'POST', uri.path, username!, password ?? '');
      resp = await _http.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 8));
    }
    if (resp.statusCode == 401) throw RouterAuthException('Router rejected the admin credentials');
    if (resp.statusCode != 200) {
      final fault = RegExp(r'<errorDescription>([^<]+)').firstMatch(resp.body)?.group(1);
      throw Exception('$action failed: HTTP ${resp.statusCode}${fault != null ? ' ($fault)' : ''}');
    }
    final out = <String, String>{};
    final inner = RegExp('<u:${action}Response[^>]*>(.*)</u:${action}Response>', dotAll: true).firstMatch(resp.body)?.group(1) ?? '';
    for (final m in RegExp(r'<(New\w+)>([^<]*)</\1>').allMatches(inner)) {
      out[m.group(1)!] = m.group(2)!;
    }
    return out;
  }

  /// RFC 7616 / 2617 Digest (MD5, qop=auth) — what TR-064 devices use.
  static String _digest(String challenge, String method, String path, String user, String pass) {
    String? p(String k) => RegExp('$k="?([^",]+)"?').firstMatch(challenge)?.group(1);
    final realm = p('realm') ?? '';
    final nonce = p('nonce') ?? '';
    final qop = p('qop');
    final opaque = p('opaque');
    String md5s(String s) => md5.convert(utf8.encode(s)).toString();
    final ha1 = md5s('$user:$realm:$pass');
    final ha2 = md5s('$method:$path');
    final cnonce = List.generate(16, (_) => Random.secure().nextInt(16).toRadixString(16)).join();
    const nc = '00000001';
    final response = qop != null ? md5s('$ha1:$nonce:$nc:$cnonce:auth:$ha2') : md5s('$ha1:$nonce:$ha2');
    return 'Digest username="$user", realm="$realm", nonce="$nonce", uri="$path", response="$response"'
        '${qop != null ? ', qop=auth, nc=$nc, cnonce="$cnonce"' : ''}${opaque != null ? ', opaque="$opaque"' : ''}';
  }

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  void close() => _http.close();
}

/// High-level router operations the optimizer can automate.
class RouterAutomation {
  RouterAutomation(this.router, this.soap);
  final RouterInfo router;
  final SoapClient soap;

  UpnpService? _svc(String contains, {bool tr064 = true, int index = 0}) {
    final list = (tr064 ? router.tr064Services : router.services).where((s) => s.serviceType.contains(contains)).toList();
    return index < list.length ? list[index] : null;
  }

  bool get canSetChannel => _svc('WLANConfiguration') != null;
  bool get canSetDns => _svc('LANHostConfigManagement') != null;

  /// WAN IP via UPnP IGD (no credentials needed). Used for double-NAT checks.
  Future<String?> externalIp() async {
    final s = _svc('WANIPConnection', tr064: false) ?? _svc('WANPPPConnection', tr064: false);
    if (s == null) return null;
    try {
      return (await soap.call(s, 'GetExternalIPAddress'))['NewExternalIPAddress'];
    } catch (_) {
      return null;
    }
  }

  /// Reads every value we may change, for the rollback snapshot.
  Future<Map<String, dynamic>> readState() async {
    final state = <String, dynamic>{};
    for (var i = 0; i < 3; i++) {
      final s = _svc('WLANConfiguration', index: i);
      if (s == null) break;
      final info = await soap.call(s, 'GetInfo');
      state['wlan$i'] = {
        'channel': info['NewChannel'],
        'ssid': info['NewSSID'],
        'standard': info['NewStandard'],
        'enable': info['NewEnable'],
      };
    }
    final lan = _svc('LANHostConfigManagement');
    if (lan != null) {
      state['dnsServers'] = (await soap.call(lan, 'GetDNSServers'))['NewDNSServers'];
    }
    return state;
  }

  /// [wlanIndex] 0 is usually 2.4 GHz and 1 is 5 GHz on dual-band devices.
  Future<void> setChannel(int wlanIndex, int channel) async {
    final s = _svc('WLANConfiguration', index: wlanIndex);
    if (s == null) throw UnsupportedError('Router does not expose WLANConfiguration');
    await soap.call(s, 'SetChannel', {'NewChannel': '$channel'});
  }

  /// Sets the DNS servers the router hands out by DHCP (comma separated).
  Future<void> setDnsServers(List<String> servers) async {
    final s = _svc('LANHostConfigManagement');
    if (s == null) throw UnsupportedError('Router does not expose LANHostConfigManagement');
    await soap.call(s, 'SetDNSServer', {'NewDNSServers': servers.join(',')});
  }

  /// Restores values captured by [readState].
  Future<void> restore(Map<String, dynamic> state) async {
    for (var i = 0; i < 3; i++) {
      final w = state['wlan$i'] as Map<String, dynamic>?;
      if (w == null) continue;
      final ch = int.tryParse('${w['channel']}');
      if (ch != null) await setChannel(i, ch);
    }
    final dns = state['dnsServers'] as String?;
    if (dns != null) await setDnsServers(dns.split(',').where((e) => e.trim().isNotEmpty).toList());
  }
}
