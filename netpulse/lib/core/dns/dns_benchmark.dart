// DNS Latency Benchmarker (shared logic, all platforms).
//
// Sends real DNS queries over UDP/53 (and optionally DNS-over-HTTPS) to each
// resolver, several rounds over a list of popular domains, and ranks the
// resolvers by median latency, then success rate, then p90 latency.
//
// Pure Dart (dart:io RawDatagramSocket + package:http), so the same code runs
// on Android, iOS and Windows. The ISP's resolvers come from the native
// bridge (LinkProperties / Get-DnsClientServerAddress).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'dns_packet.dart';

enum DnsTransport { udp, doh }

class DnsResolver {
  const DnsResolver({
    required this.name,
    required this.ipv4,
    this.secondary,
    this.dohUrl,
    this.dotHost,
    this.isSystem = false,
  });

  final String name;
  final String ipv4;
  final String? secondary;
  final String? dohUrl; // RFC 8484 endpoint
  final String? dotHost; // Android "Private DNS" hostname
  final bool isSystem;

  static const cloudflare = DnsResolver(
    name: 'Cloudflare',
    ipv4: '1.1.1.1',
    secondary: '1.0.0.1',
    dohUrl: 'https://cloudflare-dns.com/dns-query',
    dotHost: 'one.one.one.one',
  );
  static const google = DnsResolver(
    name: 'Google',
    ipv4: '8.8.8.8',
    secondary: '8.8.4.4',
    dohUrl: 'https://dns.google/dns-query',
    dotHost: 'dns.google',
  );
  static const quad9 = DnsResolver(
    name: 'Quad9',
    ipv4: '9.9.9.9',
    secondary: '149.112.112.112',
    dohUrl: 'https://dns.quad9.net/dns-query',
    dotHost: 'dns.quad9.net',
  );
  static const openDns = DnsResolver(
    name: 'OpenDNS',
    ipv4: '208.67.222.222',
    secondary: '208.67.220.220',
    dohUrl: 'https://doh.opendns.com/dns-query',
  );
  static const adGuard = DnsResolver(
    name: 'AdGuard',
    ipv4: '94.140.14.14',
    secondary: '94.140.15.15',
    dohUrl: 'https://dns.adguard-dns.com/dns-query',
    dotHost: 'dns.adguard-dns.com',
  );

  static const publicResolvers = [cloudflare, google, quad9, openDns, adGuard];

  Map<String, dynamic> toJson() => {
    'name': name,
    'ipv4': ipv4,
    'secondary': secondary,
    'dohUrl': dohUrl,
    'dotHost': dotHost,
    'isSystem': isSystem,
  };

  static DnsResolver fromJson(Map<String, dynamic> j) => DnsResolver(
    name: j['name'] as String,
    ipv4: j['ipv4'] as String,
    secondary: j['secondary'] as String?,
    dohUrl: j['dohUrl'] as String?,
    dotHost: j['dotHost'] as String?,
    isSystem: j['isSystem'] as bool? ?? false,
  );
}

class DnsBenchmarkResult {
  DnsBenchmarkResult(this.resolver, this.transport, this.samplesMs, this.failures);

  final DnsResolver resolver;
  final DnsTransport transport;
  final List<double> samplesMs; // successful queries only
  final int failures;

  int get attempts => samplesMs.length + failures;
  double get successRate => attempts == 0 ? 0 : samplesMs.length / attempts;
  double get medianMs => _percentile(samplesMs, 0.5);
  double get p90Ms => _percentile(samplesMs, 0.9);
  double get minMs => samplesMs.isEmpty ? double.infinity : samplesMs.reduce((a, b) => a < b ? a : b);

  /// Lower is better. Failures are punished heavily: a resolver that drops
  /// 1 in 10 queries costs a ~1 s retry for the user each time.
  double get score {
    if (samplesMs.isEmpty) return double.infinity;
    return medianMs + 0.25 * p90Ms + (1 - successRate) * 1000;
  }
}

double _percentile(List<double> values, double p) {
  if (values.isEmpty) return double.infinity;
  final s = [...values]..sort();
  final idx = ((s.length - 1) * p).round();
  return s[idx];
}

typedef BenchmarkProgress = void Function(int done, int total, String label);

class DnsBenchmarker {
  DnsBenchmarker({
    this.domains = const [
      'google.com',
      'youtube.com',
      'facebook.com',
      'wikipedia.org',
      'amazon.com',
      'microsoft.com',
      'apple.com',
      'whatsapp.net',
    ],
    this.rounds = 3,
    this.timeout = const Duration(milliseconds: 1500),
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final List<String> domains;
  final int rounds;
  final Duration timeout;
  final http.Client _http;

  /// Benchmarks every resolver (UDP, plus DoH where [includeDoh] and an
  /// endpoint exists) and returns results sorted best-first.
  Future<List<DnsBenchmarkResult>> run(
    List<DnsResolver> resolvers, {
    bool includeDoh = false,
    BenchmarkProgress? onProgress,
  }) async {
    final jobs = <(DnsResolver, DnsTransport)>[
      for (final r in resolvers) (r, DnsTransport.udp),
      if (includeDoh)
        for (final r in resolvers)
          if (r.dohUrl != null) (r, DnsTransport.doh),
    ];
    final results = <DnsBenchmarkResult>[];
    var done = 0;
    for (final (resolver, transport) in jobs) {
      onProgress?.call(done, jobs.length, '${resolver.name} (${transport.name.toUpperCase()})');
      results.add(await benchmarkOne(resolver, transport));
      done++;
    }
    onProgress?.call(done, jobs.length, 'Done');
    results.sort((a, b) => a.score.compareTo(b.score));
    return results;
  }

  Future<DnsBenchmarkResult> benchmarkOne(DnsResolver r, DnsTransport t) async {
    final samples = <double>[];
    var failures = 0;
    // Warm-up query (opens NAT mapping / TLS session) is not counted.
    await (t == DnsTransport.udp ? _udpQuery(r.ipv4, domains.first) : _dohQuery(r.dohUrl!, domains.first));
    for (var round = 0; round < rounds; round++) {
      for (final d in domains) {
        final ms = t == DnsTransport.udp ? await _udpQuery(r.ipv4, d) : await _dohQuery(r.dohUrl!, d);
        if (ms == null) {
          failures++;
        } else {
          samples.add(ms);
        }
      }
    }
    return DnsBenchmarkResult(r, t, samples, failures);
  }

  /// One UDP query; returns round-trip in ms or null on timeout/error.
  Future<double?> _udpQuery(String server, String domain) async {
    RawDatagramSocket? socket;
    try {
      final addr = InternetAddress(server);
      socket = await RawDatagramSocket.bind(
        addr.type == InternetAddressType.IPv6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4,
        0,
      );
      final q = buildDnsQuery(domain);
      final completer = Completer<double?>();
      final sw = Stopwatch()..start();
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket!.receive();
        if (dg == null) return;
        final h = parseDnsHeader(dg.data);
        if (h != null && h.id == q.id && h.ok && !completer.isCompleted) {
          completer.complete(sw.elapsedMicroseconds / 1000.0);
        }
      });
      socket.send(q.bytes, addr, 53);
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  /// One DNS-over-HTTPS query (RFC 8484 POST). Connection reuse through the
  /// shared http.Client mirrors how a DoH client behaves in steady state.
  Future<double?> _dohQuery(String url, String domain) async {
    try {
      final q = buildDnsQuery(domain);
      // RFC 8484 recommends ID 0 for cache friendliness.
      final body = Uint8List.fromList(q.bytes)..[0] = 0..[1] = 0;
      final sw = Stopwatch()..start();
      final resp = await _http
          .post(
            Uri.parse(url),
            headers: {'content-type': 'application/dns-message', 'accept': 'application/dns-message'},
            body: body,
          )
          .timeout(timeout * 2);
      final ms = sw.elapsedMicroseconds / 1000.0;
      if (resp.statusCode != 200) return null;
      final h = parseDnsHeader(resp.bodyBytes);
      return (h != null && h.ok) ? ms : null;
    } catch (_) {
      return null;
    }
  }

  void close() => _http.close();
}
