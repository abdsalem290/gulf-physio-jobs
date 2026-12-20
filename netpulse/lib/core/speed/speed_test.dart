// Throughput, latency, jitter, packet loss and bufferbloat measurement.
//
// Uses Cloudflare's public speed-test endpoints (speed.cloudflare.com), the
// same ones its web test uses. Packet loss is measured with UDP DNS probes to
// 1.1.1.1 because ICMP needs raw sockets that mobile sandboxes forbid.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../dns/dns_packet.dart';

class LatencyStats {
  LatencyStats(this.samplesMs);
  final List<double> samplesMs;

  double get median {
    if (samplesMs.isEmpty) return double.nan;
    final s = [...samplesMs]..sort();
    return s[s.length ~/ 2];
  }

  /// RFC 3550-style jitter: mean absolute difference between consecutive RTTs.
  double get jitter {
    if (samplesMs.length < 2) return 0;
    var sum = 0.0;
    for (var i = 1; i < samplesMs.length; i++) {
      sum += (samplesMs[i] - samplesMs[i - 1]).abs();
    }
    return sum / (samplesMs.length - 1);
  }
}

class SpeedTestResult {
  SpeedTestResult({
    required this.downloadMbps,
    required this.uploadMbps,
    required this.idle,
    required this.loadedDown,
    required this.loadedUp,
    required this.packetLossPct,
  });

  final double downloadMbps;
  final double uploadMbps;
  final LatencyStats idle;
  final LatencyStats loadedDown;
  final LatencyStats loadedUp;
  final double packetLossPct;

  /// Extra latency added under load (bufferbloat), in ms.
  double get bufferbloatMs {
    final worst = max(loadedDown.median, loadedUp.median);
    if (worst.isNaN || idle.median.isNaN) return double.nan;
    return max(0, worst - idle.median);
  }

  /// Grade thresholds follow the widely used Waveform/DSLReports scale.
  String get bufferbloatGrade {
    final b = bufferbloatMs;
    if (b.isNaN) return '?';
    if (b < 5) return 'A+';
    if (b < 30) return 'A';
    if (b < 60) return 'B';
    if (b < 200) return 'C';
    if (b < 400) return 'D';
    return 'F';
  }

  Map<String, dynamic> toJson() => {
    'downloadMbps': downloadMbps,
    'uploadMbps': uploadMbps,
    'pingMs': idle.median,
    'jitterMs': idle.jitter,
    'loadedPingMs': max(loadedDown.median, loadedUp.median),
    'bufferbloatMs': bufferbloatMs,
    'bufferbloatGrade': bufferbloatGrade,
    'packetLossPct': packetLossPct,
  };
}

typedef SpeedProgress = void Function(String phase, double value);

class SpeedTester {
  SpeedTester({
    this.host = 'speed.cloudflare.com',
    this.streams = 4,
    this.phaseDuration = const Duration(seconds: 8),
  });

  final String host;
  final int streams;
  final Duration phaseDuration;
  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);

  Future<SpeedTestResult> run({SpeedProgress? onProgress}) async {
    onProgress?.call('ping', 0);
    final idle = await measureLatency(20);
    onProgress?.call('ping', idle.median);

    onProgress?.call('packet loss', 0);
    final loss = await measurePacketLoss(count: 40);
    onProgress?.call('packet loss', loss);

    final loadedDown = <double>[];
    final down = await _runLoaded(() => _download(onProgress), loadedDown);
    final loadedUp = <double>[];
    final up = await _runLoaded(() => _upload(onProgress), loadedUp);

    return SpeedTestResult(
      downloadMbps: down,
      uploadMbps: up,
      idle: idle,
      loadedDown: LatencyStats(loadedDown),
      loadedUp: LatencyStats(loadedUp),
      packetLossPct: loss,
    );
  }

  /// Runs a throughput phase while sampling latency every 250 ms.
  Future<double> _runLoaded(Future<double> Function() phase, List<double> sink) async {
    var running = true;
    final sampler = () async {
      await Future<void>.delayed(const Duration(milliseconds: 800)); // let TCP ramp up
      while (running) {
        final ms = await _httpPing();
        if (ms != null) sink.add(ms);
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }();
    final mbps = await phase();
    running = false;
    await sampler;
    return mbps;
  }

  Future<LatencyStats> measureLatency(int count) async {
    final samples = <double>[];
    await _httpPing(); // warm-up: DNS + TCP + TLS
    for (var i = 0; i < count; i++) {
      final ms = await _httpPing();
      if (ms != null) samples.add(ms);
    }
    return LatencyStats(samples);
  }

  /// HTTP round trip on a kept-alive connection ≈ one TCP RTT plus server time.
  Future<double?> _httpPing() async {
    try {
      final sw = Stopwatch()..start();
      final req = await _client.getUrl(Uri.https(host, '/__down', {'bytes': '0'}));
      final resp = await req.close().timeout(const Duration(seconds: 3));
      await resp.drain<void>();
      return sw.elapsedMicroseconds / 1000.0;
    } catch (_) {
      return null;
    }
  }

  Future<double> _download(SpeedProgress? onProgress) async {
    var bytes = 0;
    final sw = Stopwatch()..start();
    final deadline = DateTime.now().add(phaseDuration);
    Future<void> worker() async {
      while (DateTime.now().isBefore(deadline)) {
        try {
          final req = await _client.getUrl(Uri.https(host, '/__down', {'bytes': '25000000'}));
          final resp = await req.close();
          await for (final chunk in resp) {
            bytes += chunk.length;
            if (DateTime.now().isAfter(deadline)) break;
          }
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        onProgress?.call('download', _mbps(bytes, sw.elapsed));
      }
    }

    await Future.wait(List.generate(streams, (_) => worker()));
    return _mbps(bytes, sw.elapsed);
  }

  Future<double> _upload(SpeedProgress? onProgress) async {
    var bytes = 0;
    final sw = Stopwatch()..start();
    final deadline = DateTime.now().add(phaseDuration);
    final chunk = Uint8List(1 << 20); // 1 MiB of zeros per write
    Future<void> worker() async {
      while (DateTime.now().isBefore(deadline)) {
        try {
          final req = await _client.postUrl(Uri.https(host, '/__up'));
          req.headers.contentType = ContentType.binary;
          req.contentLength = chunk.length * 8;
          for (var i = 0; i < 8; i++) {
            req.add(chunk);
            await req.flush();
            bytes += chunk.length;
            onProgress?.call('upload', _mbps(bytes, sw.elapsed));
            if (DateTime.now().isAfter(deadline)) break;
          }
          final resp = await req.close();
          await resp.drain<void>();
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
    }

    await Future.wait(List.generate(streams, (_) => worker()));
    return _mbps(bytes, sw.elapsed);
  }

  /// Sends [count] DNS queries to 1.1.1.1 at 50 ms spacing and counts losses.
  Future<double> measurePacketLoss({int count = 40, String server = '1.1.1.1'}) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final pending = <int>{};
    var received = 0;
    socket.listen((e) {
      if (e != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      final h = parseDnsHeader(dg.data);
      if (h != null && pending.remove(h.id)) received++;
    });
    final addr = InternetAddress(server);
    for (var i = 0; i < count; i++) {
      final q = buildDnsQuery('cloudflare.com');
      pending.add(q.id);
      socket.send(q.bytes, addr, 53);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    socket.close();
    return 100.0 * (count - received) / count;
  }

  static double _mbps(int bytes, Duration d) =>
      d.inMicroseconds == 0 ? 0 : bytes * 8 / d.inMicroseconds; // bits/µs == Mbit/s

  void close() => _client.close(force: true);
}
