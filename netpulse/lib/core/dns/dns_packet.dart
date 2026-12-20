// Minimal RFC 1035 DNS wire-format helpers used by the benchmarker and the
// Android DNS tunnel tests. Only what we need: build an A/AAAA query and read
// the header of a response.

import 'dart:math';
import 'dart:typed_data';

class DnsQuery {
  DnsQuery(this.id, this.bytes);
  final int id;
  final Uint8List bytes;
}

class DnsResponseHeader {
  DnsResponseHeader({
    required this.id,
    required this.isResponse,
    required this.rcode,
    required this.answerCount,
  });
  final int id;
  final bool isResponse;
  final int rcode; // 0 = NOERROR, 2 = SERVFAIL, 3 = NXDOMAIN
  final int answerCount;

  bool get ok => isResponse && (rcode == 0 || rcode == 3);
}

final _rng = Random.secure();

/// Builds a recursive query for [domain]. Type 1 = A, 28 = AAAA.
DnsQuery buildDnsQuery(String domain, {int type = 1}) {
  final id = _rng.nextInt(0xFFFF);
  final b = BytesBuilder();
  b.add([id >> 8, id & 0xFF]); // ID
  b.add([0x01, 0x00]); // flags: RD=1
  b.add([0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]); // QD=1 AN=0 NS=0 AR=0
  for (final label in domain.split('.')) {
    if (label.isEmpty) continue;
    final bytes = label.codeUnits;
    if (bytes.length > 63) throw ArgumentError('Label too long: $label');
    b.addByte(bytes.length);
    b.add(bytes);
  }
  b.addByte(0);
  b.add([type >> 8, type & 0xFF, 0x00, 0x01]); // QTYPE, QCLASS=IN
  return DnsQuery(id, b.toBytes());
}

DnsResponseHeader? parseDnsHeader(List<int> data) {
  if (data.length < 12) return null;
  return DnsResponseHeader(
    id: (data[0] << 8) | data[1],
    isResponse: (data[2] & 0x80) != 0,
    rcode: data[3] & 0x0F,
    answerCount: (data[6] << 8) | data[7],
  );
}
