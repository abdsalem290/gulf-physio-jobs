// Wi-Fi environment and channel analyzer (shared logic).
//
// Input: access points seen by the platform scanner (Android WifiManager,
// Windows WlanGetNetworkBssList). Output: congestion per channel and a
// recommended channel + width per band.
//
// Model: each neighbouring AP contributes interference proportional to its
// received power in mW (10^(dBm/10)) times the fraction of spectrum it shares
// with the candidate channel. Co-channel and adjacent-channel interference
// both fall out of the spectral-overlap term.

import 'dart:math';

enum WifiBand { ghz24, ghz5, ghz6 }

extension WifiBandLabel on WifiBand {
  String get label => switch (this) {
    WifiBand.ghz24 => '2.4 GHz',
    WifiBand.ghz5 => '5 GHz',
    WifiBand.ghz6 => '6 GHz',
  };
}

class AccessPoint {
  AccessPoint({
    required this.ssid,
    required this.bssid,
    required this.rssi,
    required this.frequencyMhz,
    this.channelWidthMhz = 20,
    this.centerFrequencyMhz,
    this.isConnected = false,
  });

  final String ssid;
  final String bssid;
  final int rssi; // dBm
  final int frequencyMhz; // primary channel centre
  final int channelWidthMhz;
  final int? centerFrequencyMhz; // centre of the whole (bonded) channel
  final bool isConnected;

  WifiBand get band => bandOf(frequencyMhz);
  int get channel => channelOf(frequencyMhz);

  /// Occupied spectrum [low, high] in MHz.
  (double, double) get span {
    final c = (centerFrequencyMhz ?? frequencyMhz).toDouble();
    final w = band == WifiBand.ghz24 ? max(22, channelWidthMhz).toDouble() : channelWidthMhz.toDouble();
    return (c - w / 2, c + w / 2);
  }

  factory AccessPoint.fromMap(Map<dynamic, dynamic> m) => AccessPoint(
    ssid: (m['ssid'] as String?) ?? '',
    bssid: (m['bssid'] as String?) ?? '',
    rssi: (m['rssi'] as num?)?.toInt() ?? -100,
    frequencyMhz: (m['frequency'] as num?)?.toInt() ?? 0,
    channelWidthMhz: (m['channelWidth'] as num?)?.toInt() ?? 20,
    centerFrequencyMhz: (m['centerFrequency'] as num?)?.toInt(),
    isConnected: m['connected'] as bool? ?? false,
  );
}

WifiBand bandOf(int f) => f >= 5925 ? WifiBand.ghz6 : (f >= 4900 ? WifiBand.ghz5 : WifiBand.ghz24);

int channelOf(int f) {
  if (f == 2484) return 14;
  if (f >= 2412 && f < 2484) return (f - 2407) ~/ 5;
  if (f >= 5925) return (f - 5950) ~/ 5;
  if (f >= 4900) return (f - 5000) ~/ 5;
  return 0;
}

int frequencyOf(WifiBand band, int ch) => switch (band) {
  WifiBand.ghz24 => ch == 14 ? 2484 : 2407 + 5 * ch,
  WifiBand.ghz5 => 5000 + 5 * ch,
  WifiBand.ghz6 => 5950 + 5 * ch,
};

class ChannelScore {
  ChannelScore(this.band, this.channel, this.interference, this.apCount, {this.dfs = false});
  final WifiBand band;
  final int channel;
  final double interference; // relative, mW-weighted
  final int apCount; // overlapping APs
  final bool dfs;

  /// 0 (jammed) .. 100 (clear) for the UI.
  /// Interference expressed as one equivalent neighbour, in dBm.
  double get equivalentDbm => interference <= 0 ? -100 : 10 * log(interference) / ln10;

  /// 0 (jammed) .. 100 (clear) for the UI: -90 dBm or quieter = 100, -40 dBm = 0.
  int get quality => ((-40 - equivalentDbm) * 2).clamp(0, 100).round();
}

class BandRecommendation {
  BandRecommendation({
    required this.band,
    required this.channel,
    required this.widthMhz,
    required this.scores,
    required this.reason,
    this.currentChannel,
  });
  final WifiBand band;
  final int channel;
  final int widthMhz;
  final List<ChannelScore> scores;
  final String reason;
  final int? currentChannel;

  bool get changeAdvised => currentChannel != null && currentChannel != channel;
}

class ChannelAnalyzer {
  static const nonOverlapping24 = [1, 6, 11];
  static const unii1 = [36, 40, 44, 48];
  static const dfs5 = [52, 56, 60, 64, 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144];
  static const unii3 = [149, 153, 157, 161, 165];

  /// [ownBssids] are the user's own router radios: excluded from interference.
  static List<BandRecommendation> analyze(
    List<AccessPoint> aps, {
    Set<String> ownBssids = const {},
    bool allowDfs = false,
  }) {
    final others = aps.where((a) => !ownBssids.contains(a.bssid.toLowerCase())).toList();
    final connected = aps.where((a) => a.isConnected).toList();
    final out = <BandRecommendation>[];

    // ---- 2.4 GHz: only 1/6/11 are worth recommending; always 20 MHz. ----
    final s24 = [for (final ch in nonOverlapping24) _score(WifiBand.ghz24, ch, 20, others)];
    s24.sort((a, b) => a.interference.compareTo(b.interference));
    final cur24 = connected.where((a) => a.band == WifiBand.ghz24).map((a) => a.channel).firstOrNull;
    out.add(BandRecommendation(
      band: WifiBand.ghz24,
      channel: s24.first.channel,
      widthMhz: 20,
      scores: s24,
      currentChannel: cur24,
      reason: 'Channel ${s24.first.channel} has the least overlap among the non-overlapping channels 1, 6 and 11 '
          '(${s24.first.apCount} overlapping networks). Keep 2.4 GHz at 20 MHz: 40 MHz overlaps two of the three '
          'clean channels and usually lowers real throughput in a busy area.',
    ));

    // ---- 5 GHz: score 20 MHz primaries, then pick the widest clean block. ----
    final candidates = [...unii1, if (allowDfs) ...dfs5, ...unii3];
    final s5 = [
      for (final ch in candidates) _score(WifiBand.ghz5, ch, 20, others, dfs: dfs5.contains(ch)),
    ]..sort((a, b) => a.interference.compareTo(b.interference));
    final cur5 = connected.where((a) => a.band == WifiBand.ghz5).map((a) => a.channel).firstOrNull;
    final best5 = s5.first;
    final width = _bestWidth5(best5.channel, others, allowDfs);
    out.add(BandRecommendation(
      band: WifiBand.ghz5,
      channel: best5.channel,
      widthMhz: width,
      scores: s5,
      currentChannel: cur5,
      reason: 'Channel ${best5.channel}${best5.dfs ? ' (DFS: may pause up to 60 s if radar is detected)' : ''} '
          'is the clearest; a $width MHz block around it is ${width >= 80 ? 'free enough for full speed' : 'shared, so a narrower width gives steadier throughput'}. '
          'Enable band steering ("Smart Connect") with the same SSID on both bands so capable devices stay on 5 GHz.',
    ));

    // ---- 6 GHz: only report if any 6 GHz networks are visible. ----
    if (aps.any((a) => a.band == WifiBand.ghz6)) {
      final psc = [for (var ch = 5; ch <= 229; ch += 16) ch]; // preferred scanning channels
      final s6 = [for (final ch in psc) _score(WifiBand.ghz6, ch, 20, others)]
        ..sort((a, b) => a.interference.compareTo(b.interference));
      out.add(BandRecommendation(
        band: WifiBand.ghz6,
        channel: s6.first.channel,
        widthMhz: s6.first.apCount == 0 ? 160 : 80,
        scores: s6,
        reason: '6 GHz (Wi-Fi 6E/7) is mostly empty. Use a Preferred Scanning Channel such as ${s6.first.channel} with 160 MHz if your devices support it.',
      ));
    }
    return out;
  }

  static ChannelScore _score(WifiBand band, int ch, int width, List<AccessPoint> aps, {bool dfs = false}) {
    final c = frequencyOf(band, ch).toDouble();
    final lo = c - (band == WifiBand.ghz24 ? 11 : width / 2);
    final hi = c + (band == WifiBand.ghz24 ? 11 : width / 2);
    var total = 0.0;
    var count = 0;
    for (final ap in aps.where((a) => a.band == band)) {
      final (alo, ahi) = ap.span;
      final overlap = max(0.0, min(hi, ahi) - max(lo, alo));
      if (overlap <= 0) continue;
      count++;
      final frac = overlap / (hi - lo);
      total += pow(10, ap.rssi / 10) * frac; // mW × shared fraction
    }
    return ChannelScore(band, ch, total.toDouble(), count, dfs: dfs);
  }

  /// Widest 5 GHz block (80 → 40 → 20) whose total interference stays below
  /// the threshold of a -75 dBm neighbour (good enough for full MCS rates).
  static int _bestWidth5(int primary, List<AccessPoint> aps, bool allowDfs) {
    const threshold = 3.2e-8; // 10^(-75/10) mW
    for (final w in [80, 40]) {
      final block = _blockCenter(primary, w);
      if (block == null) continue;
      if (!allowDfs && block.$2.any(dfs5.contains)) continue;
      final c = frequencyOf(WifiBand.ghz5, block.$1).toDouble();
      var total = 0.0;
      for (final ap in aps.where((a) => a.band == WifiBand.ghz5)) {
        final (alo, ahi) = ap.span;
        final overlap = max(0.0, min(c + w / 2, ahi) - max(c - w / 2, alo));
        if (overlap > 0) total += pow(10, ap.rssi / 10) * overlap / w;
      }
      if (total < threshold) return w;
    }
    return 20;
  }

  /// Returns (centre channel, member 20 MHz channels) of the bonded block.
  static (int, List<int>)? _blockCenter(int primary, int width) {
    const blocks80 = [[36, 40, 44, 48], [52, 56, 60, 64], [100, 104, 108, 112], [116, 120, 124, 128], [132, 136, 140, 144], [149, 153, 157, 161]];
    const blocks40 = [[36, 40], [44, 48], [52, 56], [60, 64], [100, 104], [108, 112], [116, 120], [124, 128], [132, 136], [140, 144], [149, 153], [157, 161]];
    for (final b in width == 80 ? blocks80 : blocks40) {
      if (b.contains(primary)) return ((b.first + b.last) ~/ 2, b);
    }
    return null;
  }
}
