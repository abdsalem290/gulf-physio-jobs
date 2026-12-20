// NetPlatform for Windows 10/11: WLAN API over FFI + PowerShell.

import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../../core/wifi/channel_analyzer.dart';
import '../native_bridge.dart';
import 'windows_optimizer.dart';
import 'windows_wlan.dart';

class WindowsNetPlatform extends NetPlatform {
  WindowsAdapter? _adapter;
  Map<String, dynamic>? _dnsSnapshot;

  Future<WindowsAdapter?> adapter({bool refresh = false}) async {
    if (_adapter == null || refresh) _adapter = await WindowsOptimizer.activeAdapter();
    return _adapter;
  }

  @override
  Capabilities get capabilities => const Capabilities(
    wifiScan: true,
    linkDetails: true,
    systemDnsAutomatic: true,
    dnsMethod: 'Adapter DNS via PowerShell (UAC), DoH auto-upgrade on Windows 11',
    tcpTuning: true,
    adapterPower: true,
    pmtud: true,
  );

  @override
  Future<bool> ensurePermissions() async {
    // Windows 11 24H2+ requires Location permission for apps that read
    // BSSIDs/SSIDs. If the scan comes back empty, the UI links to
    // ms-settings:privacy-location.
    return true;
  }

  @override
  Future<WifiLink?> wifiLink() async {
    final c = WindowsWlan.currentConnection();
    if (c == null) return null;
    final aps = WindowsWlan.bssList(connectedBssid: c.bssid);
    final me = aps.where((a) => a.isConnected).firstOrNull;
    return WifiLink(
      ssid: c.ssid,
      bssid: c.bssid,
      rssi: c.rssi ?? me?.rssi,
      linkSpeedMbps: c.rxRateMbps,
      rxMbps: c.rxRateMbps,
      txMbps: c.txRateMbps,
      frequencyMhz: me?.frequencyMhz,
      channelWidthMhz: me?.channelWidthMhz,
      standard: c.phy,
      signalPercent: c.signalQuality,
    );
  }

  @override
  Future<List<AccessPoint>> scan() async {
    WindowsWlan.triggerScan();
    await Future<void>.delayed(const Duration(seconds: 4));
    final c = WindowsWlan.currentConnection();
    return WindowsWlan.bssList(connectedBssid: c?.bssid);
  }

  @override
  Future<NetInfo> netInfo() async {
    final a = await adapter(refresh: true);
    return NetInfo(
      gatewayIp: a?.gateway,
      gatewayMac: a?.gatewayMac,
      localIp: a?.ipv4,
      dnsServers: a?.dnsServers ?? const [],
      interfaceName: a?.name,
      transport: a == null ? null : (a.isWifi ? 'wifi' : 'ethernet'),
    );
  }

  @override
  Future<String> applyDns(String primary, String? secondary, {String? dohUrl, String? dotHost}) async {
    final a = await adapter(refresh: true);
    if (a == null) throw StateError('No active network adapter');
    final t = WindowsAdapterTarget(a);
    _dnsSnapshot ??= await t.capture();
    final r = await t.optimize(
      dns: [primary, ?secondary],
      enableDoh: true,
      tcpAutoTuning: false,
      rss: false,
      disableWifiPowerSaving: false,
    );
    if (!r.ok) throw StateError(r.error ?? 'Failed');
    return 'DNS applied to "${a.name}"';
  }

  @override
  Future<void> clearDns() async {
    final a = await adapter();
    if (a == null || _dnsSnapshot == null) return;
    await WindowsAdapterTarget(a).restore(_dnsSnapshot!);
  }

  @override
  Future<void> openSettings(String page) async {
    final uri = switch (page) {
      'location' => 'ms-settings:privacy-location',
      'wifi' => 'ms-settings:network-wifi',
      _ => 'ms-settings:network-status',
    };
    if (!await launchUrl(Uri.parse(uri))) await Process.run('explorer.exe', [uri]);
  }
}
