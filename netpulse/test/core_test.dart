import 'package:flutter_test/flutter_test.dart';
import 'package:netpulse_optimizer/core/dns/dns_benchmark.dart';
import 'package:netpulse_optimizer/core/dns/dns_packet.dart';
import 'package:netpulse_optimizer/core/router/gateway_discovery.dart';
import 'package:netpulse_optimizer/core/router/router_guides.dart';
import 'package:netpulse_optimizer/core/speed/speed_test.dart';
import 'package:netpulse_optimizer/core/wifi/channel_analyzer.dart';

AccessPoint ap(int ch, int rssi, {int width = 20, WifiBand band = WifiBand.ghz24, String bssid = 'x', bool connected = false}) =>
    AccessPoint(ssid: 'n$ch', bssid: bssid, rssi: rssi, frequencyMhz: frequencyOf(band, ch), channelWidthMhz: width, isConnected: connected);

void main() {
  group('DNS packet', () {
    test('query encodes labels and type', () {
      final q = buildDnsQuery('example.com');
      expect(q.bytes.length, 12 + 13 + 4);
      expect(q.bytes[12], 7); // "example"
      expect(String.fromCharCodes(q.bytes.sublist(13, 20)), 'example');
      expect(q.bytes[q.bytes.length - 3], 1); // QTYPE A
    });
    test('header parse', () {
      final h = parseDnsHeader([0x12, 0x34, 0x81, 0x80, 0, 1, 0, 2, 0, 0, 0, 0])!;
      expect(h.id, 0x1234);
      expect(h.ok, isTrue);
      expect(h.answerCount, 2);
    });
  });

  group('DNS ranking', () {
    test('failures are penalised', () {
      final fastFlaky = DnsBenchmarkResult(DnsResolver.google, DnsTransport.udp, [10, 10, 10], 3);
      final steady = DnsBenchmarkResult(DnsResolver.cloudflare, DnsTransport.udp, [20, 20, 20, 20, 20, 20], 0);
      expect(steady.score < fastFlaky.score, isTrue);
    });
  });

  group('Channel analyzer', () {
    test('frequency/channel mapping', () {
      expect(channelOf(2412), 1);
      expect(channelOf(2437), 6);
      expect(channelOf(5180), 36);
      expect(channelOf(5745), 149);
      expect(bandOf(6115), WifiBand.ghz6);
    });
    test('2.4 GHz picks the empty non-overlapping channel', () {
      final recs = ChannelAnalyzer.analyze([ap(1, -40), ap(2, -50), ap(6, -45), ap(7, -60), ap(11, -85)]);
      final r24 = recs.firstWhere((r) => r.band == WifiBand.ghz24);
      expect(r24.channel, 11);
      expect(r24.widthMhz, 20);
    });
    test('5 GHz avoids a crowded block and keeps 80 MHz when clear', () {
      final aps = [
        ap(36, -45, width: 80, band: WifiBand.ghz5),
        ap(40, -50, width: 80, band: WifiBand.ghz5),
      ];
      final r5 = ChannelAnalyzer.analyze(aps).firstWhere((r) => r.band == WifiBand.ghz5);
      expect([149, 153, 157, 161, 165], contains(r5.channel));
      expect(r5.widthMhz, 80);
    });
    test('own BSSIDs are ignored and change is advised', () {
      final aps = [ap(6, -30, bssid: 'aa', connected: true), ap(6, -50), ap(1, -45)];
      final r24 = ChannelAnalyzer.analyze(aps, ownBssids: {'aa'}).firstWhere((r) => r.band == WifiBand.ghz24);
      expect(r24.channel, 11);
      expect(r24.changeAdvised, isTrue);
    });
  });

  group('Speed metrics', () {
    test('jitter and bufferbloat grade', () {
      expect(LatencyStats([10, 20, 10, 20]).jitter, 10);
      final r = SpeedTestResult(
        downloadMbps: 100, uploadMbps: 20,
        idle: LatencyStats([20, 20, 20]),
        loadedDown: LatencyStats([120, 130, 125]),
        loadedUp: LatencyStats([40, 40, 40]),
        packetLossPct: 0,
      );
      expect(r.bufferbloatMs, 105);
      expect(r.bufferbloatGrade, 'C');
    });
  });

  group('Router', () {
    test('OUI lookup', () {
      expect(GatewayDiscovery.ouiVendor('50:C7:BF:12:34:56'), 'TP-Link');
      expect(GatewayDiscovery.ouiVendor('zz'), isNull);
    });
    test('guide fills recommended values', () {
      final info = RouterInfo(gatewayIp: '192.168.0.1', vendor: 'TP-Link');
      final g = RouterGuides.forRouter(info, Recommendation(channel24: 11, channel5: 149, width5: 80, dns: ['1.1.1.1', '1.0.0.1']));
      final all = g.steps.map((s) => s.detail).join(' ');
      expect(all, contains('Channel 11'));
      expect(all, contains('149'));
      expect(all, contains('1.1.1.1 and 1.0.0.1'));
    });
  });
}
