// App state: runs the engines and holds their latest results for the UI.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/dns/dns_benchmark.dart';
import 'core/mtu/mtu_probe.dart';
import 'core/net/public_info.dart';
import 'core/rollback/snapshot_manager.dart';
import 'core/router/credential_vault.dart';
import 'core/router/gateway_discovery.dart';
import 'core/router/router_guides.dart';
import 'core/router/tr064_client.dart';
import 'core/speed/speed_test.dart';
import 'core/wifi/channel_analyzer.dart';
import 'platform/native_bridge.dart';
import 'platform/windows/windows_optimizer.dart';

class RouterRollbackTarget implements RollbackTarget {
  RouterRollbackTarget(this.automation);
  final RouterAutomation automation;
  @override
  String get id => 'router.${automation.router.gatewayIp}';
  @override
  String get description => 'Router ${automation.router.displayName}';
  @override
  Future<Map<String, dynamic>> capture() => automation.readState();
  @override
  Future<void> restore(Map<String, dynamic> state) => automation.restore(state);
}

/// Android/iOS DNS: the "state" is simply whether our DNS tunnel/profile is on.
class MobileDnsTarget implements RollbackTarget {
  MobileDnsTarget(this.platform, this.prefs);
  final NetPlatform platform;
  final SharedPreferences prefs;
  @override
  String get id => 'mobile.dns';
  @override
  String get description => Platform.isIOS ? 'Encrypted DNS profile' : 'DNS tunnel';
  @override
  Future<Map<String, dynamic>> capture() async => {'resolver': prefs.getString('active_dns')};
  @override
  Future<void> restore(Map<String, dynamic> state) async {
    await platform.clearDns();
    await prefs.remove('active_dns');
  }
}

class AppController extends ChangeNotifier {
  AppController(this.platform);
  final NetPlatform platform;
  late final SnapshotManager snapshots;
  late final SharedPreferences prefs;

  WifiLink? link;
  NetInfo? net;
  PublicInfo? publicInfo;
  NatResult? nat;
  SpeedTestResult? speed;
  String? speedPhase;
  double speedLive = 0;
  List<AccessPoint> aps = [];
  List<BandRecommendation> channelRecs = [];
  List<DnsBenchmarkResult> dnsResults = [];
  String? dnsProgress;
  MtuResult? mtu;
  RouterInfo? router;
  String? routerWanIp;
  String? activeDns;
  WindowsAdapter? winAdapter;
  final Map<String, bool> busy = {};
  final List<String> log = [];

  bool isBusy(String k) => busy[k] ?? false;

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    snapshots = await SnapshotManager.open();
    activeDns = prefs.getString('active_dns');
    if (!Platform.isWindows) snapshots.register(MobileDnsTarget(platform, prefs));
    await platform.ensurePermissions();
    await refreshBasics();
  }

  Future<T?> _task<T>(String key, Future<T> Function() fn) async {
    busy[key] = true;
    notifyListeners();
    try {
      return await fn();
    } catch (e) {
      log.insert(0, '$key: $e');
      return null;
    } finally {
      busy[key] = false;
      notifyListeners();
    }
  }

  Future<void> refreshBasics() => _task('basics', () async {
    // Each source fills in independently, so one slow or failing probe
    // (e.g. no internet for the ISP lookup) never blanks the others.
    await Future.wait([
      platform.wifiLink().then((v) => link = v).catchError((Object e) { log.insert(0, 'wifi: $e'); return null; }),
      platform.netInfo().then((v) => net = v).catchError((Object e) { log.insert(0, 'net: $e'); return NetInfo(); }),
      PublicInfo.fetch().then((v) => publicInfo = v),
    ].map((f) => f.whenComplete(notifyListeners)));
    if (Platform.isWindows) {
      winAdapter = await WindowsOptimizer.activeAdapter();
      if (winAdapter != null) snapshots.register(WindowsAdapterTarget(winAdapter!));
    }
  });

  Future<void> runFullDiagnosis() async {
    await refreshBasics();
    await Future.wait([discoverRouter(), scanWifi()]);
    await detectNat();
    await benchmarkDns();
    await probeMtu();
    await runSpeedTest();
  }

  Future<void> detectNat() => _task('nat', () async {
    final locals = <String>[];
    for (final ni in await NetworkInterface.list()) {
      locals.addAll(ni.addresses.map((a) => a.address));
    }
    nat = await NatDetector.detect(localAddresses: locals, routerWanIp: routerWanIp);
  });

  Future<void> runSpeedTest() => _task('speed', () async {
    final t = SpeedTester();
    try {
      speed = await t.run(onProgress: (phase, v) {
        speedPhase = phase;
        speedLive = v;
        notifyListeners();
      });
    } finally {
      speedPhase = null;
      t.close();
    }
  });

  Future<void> scanWifi() => _task('scan', () async {
    aps = await platform.scan();
    final own = <String>{if (link?.bssid != null) link!.bssid!.toLowerCase()};
    // Treat other radios of the same SSID (mesh / other band) as ours too.
    if (link?.ssid != null) {
      own.addAll(aps.where((a) => a.ssid == link!.ssid).map((a) => a.bssid.toLowerCase()));
    }
    channelRecs = aps.isEmpty ? [] : ChannelAnalyzer.analyze(aps, ownBssids: own);
  });

  Future<void> benchmarkDns() => _task('dns', () async {
    final sys = <DnsResolver>[
      for (final (i, ip) in (net?.dnsServers ?? const <String>[]).where((ip) => !ip.contains(':')).take(2).indexed)
        DnsResolver(name: i == 0 ? 'Current (ISP/router)' : 'Current #2', ipv4: ip, isSystem: true),
    ];
    final b = DnsBenchmarker();
    try {
      dnsResults = await b.run(
        [...sys, ...DnsResolver.publicResolvers],
        includeDoh: true,
        onProgress: (d, t, label) {
          dnsProgress = '$label ($d/$t)';
          notifyListeners();
        },
      );
    } finally {
      dnsProgress = null;
      b.close();
    }
  });

  DnsResolver? get fastestPublicDns {
    for (final r in dnsResults) {
      if (!r.resolver.isSystem && r.transport == DnsTransport.udp && r.successRate > 0.9) return r.resolver;
    }
    return null;
  }

  Future<void> probeMtu() => _task('mtu', () async {
    mtu = await MtuProbe.discover();
  });

  Future<void> discoverRouter() => _task('router', () async {
    final gw = net?.gatewayIp;
    if (gw == null) throw StateError('No gateway found. Are you connected to Wi-Fi?');
    final d = GatewayDiscovery();
    try {
      router = await d.discover(gw, macAddress: net?.gatewayMac);
      routerWanIp = await RouterAutomation(router!, SoapClient()).externalIp();
    } finally {
      d.close();
    }
  });

  Recommendation get recommendation {
    BandRecommendation? band(WifiBand b) => channelRecs.where((r) => r.band == b).firstOrNull;
    final fast = fastestPublicDns;
    return Recommendation(
      channel24: band(WifiBand.ghz24)?.channel,
      channel5: band(WifiBand.ghz5)?.channel,
      width5: band(WifiBand.ghz5)?.widthMhz,
      dns: fast == null ? null : [fast.ipv4, ?fast.secondary],
      mtu: (mtu?.pathMtu != null && mtu!.pathMtu! < 1500) ? mtu!.pathMtu : null,
    );
  }

  /// Device DNS (all platforms), guarded by the rollback manager.
  Future<ApplyOutcome?> applyDeviceDns(DnsResolver r, {Future<bool> Function(Duration)? confirm}) =>
      _task('applyDns', () async {
        final target = Platform.isWindows ? WindowsAdapterTarget(winAdapter!) : MobileDnsTarget(platform, prefs);
        snapshots.register(target);
        final outcome = await snapshots.guardedApply(
          target: target,
          changeSummary: 'DNS -> ${r.name} (${r.ipv4})',
          probe: ConnectivityProbe(gatewayIp: net?.gatewayIp),
          confirm: confirm,
          apply: () async {
            final msg = await platform.applyDns(r.ipv4, r.secondary, dohUrl: r.dohUrl, dotHost: r.dotHost);
            log.insert(0, msg);
            activeDns = r.name;
            await prefs.setString('active_dns', r.name);
          },
        );
        if (outcome != ApplyOutcome.kept) {
          activeDns = null;
          await prefs.remove('active_dns');
        }
        return outcome;
      });

  /// Windows full local optimization (DNS, TCP auto-tuning, RSS, Wi-Fi power).
  Future<ApplyOutcome?> optimizeWindows({
    required bool dns,
    required bool tcp,
    required bool power,
    required bool applyMtu,
    Future<bool> Function(Duration)? confirm,
  }) => _task('winOptimize', () async {
    final a = winAdapter ?? await WindowsOptimizer.activeAdapter();
    if (a == null) throw StateError('No active adapter');
    final target = WindowsAdapterTarget(a);
    snapshots.register(target);
    final fast = fastestPublicDns;
    return snapshots.guardedApply(
      target: target,
      changeSummary: [
        if (dns && fast != null) 'DNS ${fast.name}',
        if (tcp) 'TCP auto-tuning + RSS',
        if (power) 'Wi-Fi power saving off',
        if (applyMtu && recommendation.mtu != null) 'MTU ${recommendation.mtu}',
      ].join(', '),
      probe: ConnectivityProbe(gatewayIp: a.gateway),
      confirm: confirm,
      apply: () async {
        final r = await target.optimize(
          dns: dns && fast != null ? [fast.ipv4, ?fast.secondary] : null,
          enableDoh: true,
          tcpAutoTuning: tcp,
          rss: tcp,
          disableWifiPowerSaving: power,
          mtu: applyMtu ? recommendation.mtu : null,
        );
        if (!r.ok) throw StateError(r.error ?? 'Failed');
        final lines = ((r.data as Map?)?['log'] as List?) ?? const [];
        log.insertAll(0, lines.map((e) => '$e'));
      },
    );
  });

  /// Router automated mode (TR-064), credentials only from the vault.
  Future<ApplyOutcome?> optimizeRouter({
    required RouterCredentials creds,
    required bool channel,
    required bool dns,
    Future<bool> Function(Duration)? confirm,
  }) => _task('routerOptimize', () async {
    final r = router!;
    final soap = SoapClient(username: creds.username, password: creds.password);
    final auto = RouterAutomation(r, soap);
    final target = RouterRollbackTarget(auto);
    snapshots.register(target);
    final rec = recommendation;
    try {
      return await snapshots.guardedApply(
        target: target,
        changeSummary: [
          if (channel) 'Wi-Fi channels ${rec.channel24}/${rec.channel5}',
          if (dns && rec.dns != null) 'Router DNS ${rec.dns!.join(',')}',
        ].join(', '),
        probe: ConnectivityProbe(gatewayIp: r.gatewayIp),
        settle: const Duration(seconds: 15), // radios restart after a channel change
        confirm: confirm,
        apply: () async {
          if (channel && rec.channel24 != null) await auto.setChannel(0, rec.channel24!);
          if (channel && rec.channel5 != null && r.tr064Services.where((s) => s.serviceType.contains('WLANConfiguration')).length > 1) {
            await auto.setChannel(1, rec.channel5!);
          }
          if (dns && rec.dns != null) await auto.setDnsServers(rec.dns!);
        },
      );
    } finally {
      soap.close();
    }
  });

  Future<List<String>> restoreAllDefaults() async {
    final targets = <String, RollbackTarget>{
      if (winAdapter != null) 'windows.adapter.${winAdapter!.guid}': WindowsAdapterTarget(winAdapter!),
      if (!Platform.isWindows) 'mobile.dns': MobileDnsTarget(platform, prefs),
    };
    final errors = await _task('restore', () => snapshots.restoreAllDefaults(targets)) ?? ['Restore failed'];
    if (!Platform.isWindows) {
      activeDns = null;
    }
    notifyListeners();
    return errors;
  }

  /// 0-100 overall health for the dashboard.
  int? get healthScore {
    final parts = <double>[];
    final r = link?.rssi;
    if (r != null) parts.add(((r + 90) / 40 * 100).clamp(0, 100));
    final s = speed;
    if (s != null) {
      parts.add((100 - s.idle.median).clamp(0, 100).toDouble());
      parts.add((100 - s.bufferbloatMs / 2).clamp(0, 100).toDouble());
      parts.add((100 - s.packetLossPct * 20).clamp(0, 100).toDouble());
    }
    if (parts.isEmpty) return null;
    return (parts.reduce((a, b) => a + b) / parts.length).round();
  }

  /// Plain-language findings for the dashboard.
  List<String> get findings {
    final f = <String>[];
    final l = link;
    if (l?.rssi != null && l!.rssi! < -70) {
      f.add('Weak Wi-Fi signal (${l.rssi} dBm). Move closer to the router, raise it off the floor, or add a mesh node.');
    }
    if (l?.band == WifiBand.ghz24 && channelRecs.any((r) => r.band == WifiBand.ghz5)) {
      f.add('You are on 2.4 GHz. 5 GHz is usually 3-5x faster at short range: enable band steering or join the 5 GHz network.');
    }
    for (final r in channelRecs) {
      if (r.changeAdvised) f.add('${r.band.label}: switch from channel ${r.currentChannel} to ${r.channel} (${r.widthMhz} MHz).');
    }
    final s = speed;
    if (s != null && s.bufferbloatMs > 60) {
      f.add('Bufferbloat grade ${s.bufferbloatGrade}: latency rises ${s.bufferbloatMs.round()} ms under load. Enable QoS/SQM on the router at ~90% of your speed.');
    }
    if (s != null && s.packetLossPct >= 1) f.add('Packet loss ${s.packetLossPct.toStringAsFixed(1)}%. Check cables, Wi-Fi interference, or contact your ISP.');
    final fast = fastestPublicDns;
    final cur = dnsResults.where((r) => r.resolver.isSystem && r.transport == DnsTransport.udp).firstOrNull;
    if (fast != null && cur != null) {
      final best = dnsResults.firstWhere((r) => r.resolver == fast && r.transport == DnsTransport.udp);
      if (best.medianMs + 5 < cur.medianMs) {
        f.add('${fast.name} DNS answers in ${best.medianMs.round()} ms vs ${cur.medianMs.round()} ms for your current DNS.');
      }
    }
    if (mtu?.pathMtu != null && mtu!.pathMtu! < 1500) f.add(mtu!.verdict);
    if (nat?.note != null) f.add(nat!.note!);
    return f;
  }
}
