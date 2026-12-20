// Platform abstraction. The shared UI talks only to [NetPlatform]; each OS
// supplies its own implementation:
//   Android  -> MethodChannel "netpulse/native" -> Kotlin (WifiManager,
//               ConnectivityManager, VpnService)
//   iOS      -> MethodChannel "netpulse/native" -> Swift (NEHotspotNetwork,
//               NWPathMonitor, NEDNSSettingsManager)
//   Windows  -> Dart FFI to wlanapi.dll + PowerShell/netsh (see windows/)

import 'dart:io';

import 'package:flutter/services.dart';

import '../core/wifi/channel_analyzer.dart';
import 'windows/windows_platform.dart';

class WifiLink {
  WifiLink({
    this.ssid,
    this.bssid,
    this.rssi,
    this.linkSpeedMbps,
    this.txMbps,
    this.rxMbps,
    this.frequencyMhz,
    this.channelWidthMhz,
    this.standard,
    this.signalPercent,
  });

  final String? ssid;
  final String? bssid;
  final int? rssi; // dBm
  final int? linkSpeedMbps; // PHY rate
  final int? txMbps;
  final int? rxMbps;
  final int? frequencyMhz;
  final int? channelWidthMhz;
  final String? standard; // "Wi-Fi 6 (802.11ax)" ...
  final int? signalPercent; // iOS gives 0..1 only; Windows gives 0..100

  WifiBand? get band => frequencyMhz == null ? null : bandOf(frequencyMhz!);
  int? get channel => frequencyMhz == null ? null : channelOf(frequencyMhz!);

  String get signalLabel {
    final r = rssi;
    if (r == null) return signalPercent != null ? '$signalPercent%' : 'Unknown';
    if (r >= -55) return 'Excellent ($r dBm)';
    if (r >= -67) return 'Good ($r dBm)';
    if (r >= -75) return 'Fair ($r dBm)';
    return 'Weak ($r dBm)';
  }

  factory WifiLink.fromMap(Map<dynamic, dynamic> m) => WifiLink(
    ssid: m['ssid'] as String?,
    bssid: m['bssid'] as String?,
    rssi: (m['rssi'] as num?)?.toInt(),
    linkSpeedMbps: (m['linkSpeed'] as num?)?.toInt(),
    txMbps: (m['txLinkSpeed'] as num?)?.toInt(),
    rxMbps: (m['rxLinkSpeed'] as num?)?.toInt(),
    frequencyMhz: (m['frequency'] as num?)?.toInt(),
    channelWidthMhz: (m['channelWidth'] as num?)?.toInt(),
    standard: m['standard'] as String?,
    signalPercent: (m['signalPercent'] as num?)?.toInt(),
  );
}

class NetInfo {
  NetInfo({
    this.gatewayIp,
    this.gatewayMac,
    this.localIp,
    this.dnsServers = const [],
    this.interfaceName,
    this.transport,
    this.privateDnsServer,
    this.privateDnsActive = false,
  });

  final String? gatewayIp;
  final String? gatewayMac;
  final String? localIp;
  final List<String> dnsServers;
  final String? interfaceName;
  final String? transport; // wifi / ethernet / cellular
  final String? privateDnsServer;
  final bool privateDnsActive;

  factory NetInfo.fromMap(Map<dynamic, dynamic> m) => NetInfo(
    gatewayIp: m['gateway'] as String?,
    gatewayMac: m['gatewayMac'] as String?,
    localIp: m['localIp'] as String?,
    dnsServers: ((m['dnsServers'] as List?) ?? const []).cast<String>(),
    interfaceName: m['interfaceName'] as String?,
    transport: m['transport'] as String?,
    privateDnsServer: m['privateDnsServer'] as String?,
    privateDnsActive: m['privateDnsActive'] as bool? ?? false,
  );
}

/// What each OS lets us do (drives the UI: automate vs. guide).
class Capabilities {
  const Capabilities({
    required this.wifiScan,
    required this.linkDetails,
    required this.systemDnsAutomatic,
    required this.dnsMethod,
    required this.tcpTuning,
    required this.adapterPower,
    required this.pmtud,
  });

  final bool wifiScan;
  final bool linkDetails; // RSSI, PHY rate, channel
  final bool systemDnsAutomatic;
  final String dnsMethod;
  final bool tcpTuning;
  final bool adapterPower;
  final bool pmtud;
}

abstract class NetPlatform {
  static NetPlatform? _instance;
  static NetPlatform get instance =>
      _instance ??= Platform.isWindows ? WindowsNetPlatform() : MethodChannelNetPlatform();

  Capabilities get capabilities;
  Future<bool> ensurePermissions();
  Future<WifiLink?> wifiLink();
  Future<List<AccessPoint>> scan();
  Future<NetInfo> netInfo();

  /// Apply a resolver system-wide where the OS allows it.
  /// Android: local VpnService DNS tunnel. iOS: NEDNSSettingsManager DoH
  /// profile (user enables it in Settings). Windows: adapter DNS (+ DoH on 11).
  Future<String> applyDns(String primary, String? secondary, {String? dohUrl, String? dotHost});
  Future<void> clearDns();

  /// Open the OS settings page used by a guided step.
  Future<void> openSettings(String page);
}

class MethodChannelNetPlatform extends NetPlatform {
  static const _ch = MethodChannel('netpulse/native');

  @override
  Capabilities get capabilities => Platform.isAndroid
      ? const Capabilities(
          wifiScan: true,
          linkDetails: true,
          systemDnsAutomatic: true,
          dnsMethod: 'Local VPN DNS tunnel (no root), or Private DNS (DoT) guided',
          tcpTuning: false,
          adapterPower: false,
          pmtud: true,
        )
      : const Capabilities(
          wifiScan: false,
          linkDetails: false,
          systemDnsAutomatic: false,
          dnsMethod: 'Encrypted DNS (DoH) profile via NEDNSSettingsManager; user switches it on in Settings',
          tcpTuning: false,
          adapterPower: false,
          pmtud: false,
        );

  @override
  Future<bool> ensurePermissions() async => (await _ch.invokeMethod<bool>('ensurePermissions')) ?? false;

  @override
  Future<WifiLink?> wifiLink() async {
    final m = await _ch.invokeMethod<Map<dynamic, dynamic>>('wifiLink');
    return m == null ? null : WifiLink.fromMap(m);
  }

  @override
  Future<List<AccessPoint>> scan() async {
    if (!capabilities.wifiScan) return const [];
    final list = await _ch.invokeMethod<List<dynamic>>('scan') ?? const [];
    return list.map((e) => AccessPoint.fromMap(e as Map)).toList();
  }

  @override
  Future<NetInfo> netInfo() async =>
      NetInfo.fromMap(await _ch.invokeMethod<Map<dynamic, dynamic>>('netInfo') ?? const {});

  @override
  Future<String> applyDns(String primary, String? secondary, {String? dohUrl, String? dotHost}) async =>
      await _ch.invokeMethod<String>('applyDns', {
        'primary': primary,
        'secondary': secondary,
        'dohUrl': dohUrl,
        'dotHost': dotHost,
      }) ??
      'Requested';

  @override
  Future<void> clearDns() => _ch.invokeMethod<void>('clearDns');

  @override
  Future<void> openSettings(String page) => _ch.invokeMethod<void>('openSettings', {'page': page});
}
