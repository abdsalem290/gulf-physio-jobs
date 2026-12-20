// Public IP, ISP and NAT type detection.
//
// * ISP / public IP: Cloudflare's speed-test metadata endpoint.
// * NAT type: RFC 5389 STUN Binding requests from ONE local socket to two
//   different STUN servers. If both see the same public port the NAT uses
//   endpoint-independent mapping ("cone", good for games/calls); different
//   ports mean symmetric NAT. A public IP that differs from the router's WAN
//   IP (from UPnP) means double NAT or carrier-grade NAT (CGNAT).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class PublicInfo {
  PublicInfo({this.ip, this.isp, this.asn, this.country, this.city, this.colo});
  final String? ip;
  final String? isp;
  final int? asn;
  final String? country;
  final String? city;
  final String? colo; // nearest Cloudflare data centre

  static Future<PublicInfo> fetch({http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final r = await c.get(Uri.https('speed.cloudflare.com', '/meta')).timeout(const Duration(seconds: 6));
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      return PublicInfo(
        ip: j['clientIp'] as String?,
        isp: j['asOrganization'] as String?,
        asn: j['asn'] as int?,
        country: j['country'] as String?,
        city: j['city'] as String?,
        colo: j['colo'] as String?,
      );
    } catch (_) {
      return PublicInfo();
    } finally {
      if (client == null) c.close();
    }
  }
}

enum NatType { open, cone, symmetric, blocked, unknown }

class NatResult {
  NatResult(this.type, this.mappedAddresses, {this.note});
  final NatType type;
  final List<String> mappedAddresses; // "ip:port" as seen by each server
  final String? note;

  String get label => switch (type) {
    NatType.open => 'Open (no NAT)',
    NatType.cone => 'Moderate / cone NAT (endpoint-independent)',
    NatType.symmetric => 'Strict / symmetric NAT',
    NatType.blocked => 'UDP blocked',
    NatType.unknown => 'Unknown',
  };
}

class NatDetector {
  static const servers = [('stun.l.google.com', 19302), ('stun.cloudflare.com', 3478)];

  static Future<NatResult> detect({List<String> localAddresses = const [], String? routerWanIp}) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final events = socket.asBroadcastStream();
    final mapped = <String>[];
    try {
      for (final (host, port) in servers) {
        final m = await _binding(socket, events, host, port);
        if (m != null) mapped.add(m);
      }
    } finally {
      socket.close();
    }
    if (mapped.isEmpty) return NatResult(NatType.blocked, mapped);
    final ips = mapped.map((m) => m.split(':').first).toSet();
    final ports = mapped.map((m) => m.split(':').last).toSet();
    String? note;
    if (routerWanIp != null && !ips.contains(routerWanIp)) {
      note = 'Your router WAN IP ($routerWanIp) differs from your public IP: double NAT or ISP carrier-grade NAT. '
          'Port forwarding on this router will not work from the internet.';
    } else if (routerWanIp != null && _isCgnat(routerWanIp)) {
      note = 'Router WAN IP is in 100.64.0.0/10: your ISP uses carrier-grade NAT.';
    }
    if (localAddresses.any(ips.contains)) return NatResult(NatType.open, mapped, note: note);
    if (mapped.length < 2) return NatResult(NatType.unknown, mapped, note: note);
    return NatResult(ports.length == 1 ? NatType.cone : NatType.symmetric, mapped, note: note);
  }

  static bool _isCgnat(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    return p.length == 4 && p[0] == 100 && (p[1] ?? 0) >= 64 && (p[1] ?? 0) <= 127;
  }

  /// Sends one STUN Binding Request and returns "ip:port" from the
  /// XOR-MAPPED-ADDRESS (or MAPPED-ADDRESS) attribute.
  static Future<String?> _binding(
    RawDatagramSocket socket,
    Stream<RawSocketEvent> events,
    String host,
    int port,
  ) async {
    try {
      final addr = (await InternetAddress.lookup(host, type: InternetAddressType.IPv4)).first;
      final rnd = Random.secure();
      final txId = Uint8List.fromList(List.generate(12, (_) => rnd.nextInt(256)));
      final req = BytesBuilder()
        ..add([0x00, 0x01, 0x00, 0x00]) // Binding Request, length 0
        ..add([0x21, 0x12, 0xA4, 0x42]) // magic cookie
        ..add(txId);
      final completer = Completer<String?>();
      late StreamSubscription<RawSocketEvent> sub;
      sub = events.listen((e) {
        if (e != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null || dg.data.length < 20) return;
        final d = dg.data;
        for (var i = 0; i < 12; i++) {
          if (d[8 + i] != txId[i]) return;
        }
        if (!completer.isCompleted) completer.complete(_parseMapped(d));
      });
      socket.send(req.toBytes(), addr, port);
      final res = await completer.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
      await sub.cancel();
      return res;
    } catch (_) {
      return null;
    }
  }

  static String? _parseMapped(Uint8List d) {
    var i = 20;
    final bd = ByteData.sublistView(d);
    while (i + 4 <= d.length) {
      final type = bd.getUint16(i);
      final len = bd.getUint16(i + 2);
      final v = i + 4;
      if ((type == 0x0020 || type == 0x0001) && d[v + 1] == 0x01) {
        var p = bd.getUint16(v + 2);
        var ip = [d[v + 4], d[v + 5], d[v + 6], d[v + 7]];
        if (type == 0x0020) {
          p ^= 0x2112;
          ip = [ip[0] ^ 0x21, ip[1] ^ 0x12, ip[2] ^ 0xA4, ip[3] ^ 0x42];
        }
        return '${ip.join('.')}:$p';
      }
      i = v + ((len + 3) & ~3);
    }
    return null;
  }
}
