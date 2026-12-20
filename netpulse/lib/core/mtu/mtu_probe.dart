// Path MTU Discovery by binary search with "Don't Fragment" pings.
//
// Windows: ping -f -l <payload>;  Android: ping -M do -s <payload>.
// iOS forbids spawning processes and raw ICMP, so PMTUD is unavailable there
// and the UI shows a guided explanation instead.
//
// MTU = ICMP payload + 8 (ICMP header) + 20 (IPv4 header).

import 'dart:io';

class MtuResult {
  MtuResult({required this.pathMtu, required this.target, required this.probes, this.error});
  final int? pathMtu;
  final String target;
  final int probes;
  final String? error;

  bool get supported => error == null;

  String get verdict {
    final m = pathMtu;
    if (m == null) return error ?? 'Could not determine path MTU';
    if (m >= 1500) return 'Path MTU is 1500: no fragmentation. Leave MTU at its default.';
    if (m == 1492) return 'Path MTU is 1492: typical for PPPoE (DSL/fibre). Set router WAN MTU to 1492 if it is higher.';
    if (m >= 1400) return 'Path MTU is $m: a tunnel or PPPoE link is in the path. Set MTU to $m on the router WAN (or this PC) to avoid fragmentation.';
    return 'Path MTU is unusually low ($m). Check VPNs, mobile tethering or ISP equipment.';
  }
}

class MtuProbe {
  static bool get isSupported => Platform.isWindows || Platform.isAndroid || Platform.isLinux || Platform.isMacOS;

  static Future<MtuResult> discover({String target = '1.1.1.1'}) async {
    if (!isSupported) {
      return MtuResult(pathMtu: null, target: target, probes: 0, error: 'Not available on this platform');
    }
    // Sanity check: the host must answer a small ping at all.
    var probes = 1;
    if (!await _ping(target, 64)) {
      return MtuResult(pathMtu: null, target: target, probes: probes, error: 'Target does not answer ping (ICMP blocked?)');
    }
    var lo = 1172; // payload that always fits (MTU 1200)
    var hi = 1472; // payload for MTU 1500
    probes++;
    if (await _ping(target, hi)) return MtuResult(pathMtu: hi + 28, target: target, probes: probes);
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      probes++;
      if (await _ping(target, mid)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return MtuResult(pathMtu: lo + 28, target: target, probes: probes);
  }

  static Future<bool> _ping(String host, int payload) async {
    try {
      final ProcessResult r;
      if (Platform.isWindows) {
        r = await Process.run('ping', ['-n', '1', '-w', '1500', '-f', '-l', '$payload', host]);
        // Windows returns 0 for some failures, so also require a reply line.
        return r.exitCode == 0 && r.stdout.toString().toUpperCase().contains('TTL=');
      } else if (Platform.isMacOS) {
        r = await Process.run('ping', ['-c', '1', '-t', '2', '-D', '-s', '$payload', host]);
      } else {
        // Android (iputils / toybox) and Linux.
        r = await Process.run('ping', ['-c', '1', '-W', '2', '-M', 'do', '-s', '$payload', host]);
      }
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
