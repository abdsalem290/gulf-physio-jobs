import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_controller.dart';
import '../core/dns/dns_benchmark.dart';
import '../core/rollback/snapshot_manager.dart';
import '../core/router/credential_vault.dart';
import '../core/router/router_guides.dart';
import '../core/wifi/channel_analyzer.dart';

// ---------------------------------------------------------------- helpers

class PageScaffold extends StatelessWidget {
  const PageScaffold({super.key, required this.title, required this.children, this.actions = const []});
  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Row(children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
          ...actions,
        ]),
        const SizedBox(height: 12),
        ...children,
      ],
    );
  }
}

class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.title, required this.children, this.icon, this.trailing});
  final String title;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          ?trailing,
        ]),
        const SizedBox(height: 8),
        ...children,
      ]),
    ),
  );
}

class KV extends StatelessWidget {
  const KV(this.k, this.v, {super.key});
  final String k;
  final String? v;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 150, child: Text(k, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
      Expanded(child: SelectableText(v ?? '—')),
    ]),
  );
}

class LimitNote extends StatelessWidget {
  const LimitNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.info_outline, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ]),
    ),
  );
}

Widget busyButton({required bool busy, required String label, required VoidCallback? onPressed, IconData icon = Icons.play_arrow}) =>
    FilledButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(icon),
      label: Text(label),
    );

String ms(double v) => v.isFinite ? '${v.toStringAsFixed(v < 10 ? 1 : 0)} ms' : '—';

/// "Keep these changes?" countdown dialog used by the rollback manager.
Future<bool> Function(Duration) confirmKeep(BuildContext context) => (window) async {
  if (!context.mounted) return false;
  final r = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _KeepDialog(window: window),
  );
  return r ?? false;
};

class _KeepDialog extends StatefulWidget {
  const _KeepDialog({required this.window});
  final Duration window;
  @override
  State<_KeepDialog> createState() => _KeepDialogState();
}

class _KeepDialogState extends State<_KeepDialog> {
  late int left = widget.window.inSeconds - 1;
  Timer? t;
  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (left <= 1) {
        t?.cancel();
        Navigator.of(context).pop(false);
      } else {
        setState(() => left--);
      }
    });
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Keep these changes?'),
    content: Text('Connectivity check passed. If you do nothing, NetPulse restores the previous settings in $left s.'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Restore now')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Keep changes')),
    ],
  );
}

void showOutcome(BuildContext context, ApplyOutcome? o) {
  final text = switch (o) {
    ApplyOutcome.kept => 'Changes applied and kept. A backup snapshot is saved under Optimize.',
    ApplyOutcome.rolledBackNoConnectivity => 'Connection dropped after the change, so the previous settings were restored automatically.',
    ApplyOutcome.rolledBackNotConfirmed => 'Changes were not confirmed and have been restored.',
    ApplyOutcome.rolledBackError => 'The change failed and the previous settings were restored.',
    null => 'Could not apply the change. See the activity log under Optimize.',
  };
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

// ---------------------------------------------------------------- Overview

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key, required this.c, required this.goTo});
  final AppController c;
  final void Function(int) goTo;

  @override
  Widget build(BuildContext context) {
    final l = c.link;
    final n = c.net;
    final p = c.publicInfo;
    final score = c.healthScore;
    final running = c.busy.values.any((b) => b);
    return PageScaffold(
      title: 'NetPulse Optimizer',
      actions: [IconButton(onPressed: c.refreshBasics, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
      children: [
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(children: [
              SizedBox(
                width: 84,
                height: 84,
                child: Stack(alignment: Alignment.center, children: [
                  CircularProgressIndicator(value: score == null ? 0 : score / 100, strokeWidth: 8),
                  Text(score?.toString() ?? '—', style: Theme.of(context).textTheme.headlineMedium),
                ]),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Network health', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(score == null ? 'Run a full diagnosis to score your connection.' : 'Based on signal, latency, bufferbloat and loss.'),
                  const SizedBox(height: 12),
                  busyButton(busy: running, label: 'Run full diagnosis', icon: Icons.health_and_safety, onPressed: c.runFullDiagnosis),
                ]),
              ),
            ]),
          ),
        ),
        if (c.findings.isNotEmpty)
          InfoCard(title: 'Recommendations', icon: Icons.lightbulb_outline, children: [
            for (final f in c.findings) ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.arrow_right), title: Text(f)),
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => goTo(5), child: const Text('Optimize now'))),
          ]),
        InfoCard(title: 'Wi-Fi link', icon: Icons.wifi, children: [
          KV('Network', l?.ssid),
          KV('Signal', l?.signalLabel),
          KV('Band / channel', l?.band == null ? null : '${l!.band!.label}, channel ${l.channel}${l.channelWidthMhz != null ? ', ${l.channelWidthMhz} MHz' : ''}'),
          KV('PHY rate', l?.linkSpeedMbps == null ? null : '${l!.linkSpeedMbps} Mbps (tx ${l.txMbps ?? '—'} / rx ${l.rxMbps ?? '—'})'),
          KV('Standard', l?.standard),
          if (Platform.isIOS) const LimitNote('iOS does not let apps read RSSI, PHY rate or channel. NetPulse uses latency, loss and gateway tests instead.'),
        ]),
        InfoCard(title: 'Network', icon: Icons.lan, children: [
          KV('Local IP', n?.localIp),
          KV('Gateway', n?.gatewayIp),
          KV('DNS servers', n?.dnsServers.join(', ')),
          KV('Public IP', p?.ip),
          KV('ISP', p?.isp == null ? null : '${p!.isp} (AS${p.asn})'),
          KV('Location', p?.city == null ? p?.country : '${p!.city}, ${p.country}'),
          KV('NAT type', c.nat?.label),
          KV('Active DNS fix', c.activeDns),
        ]),
      ],
    );
  }
}

// ---------------------------------------------------------------- Speed

class SpeedPage extends StatelessWidget {
  const SpeedPage({super.key, required this.c});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final s = c.speed;
    final t = Theme.of(context).textTheme;
    return PageScaffold(title: 'Speed & latency', children: [
      InfoCard(title: 'Speed test', icon: Icons.network_check, children: [
        if (c.speedPhase != null) ...[
          Text('${c.speedPhase}: ${c.speedPhase == 'download' || c.speedPhase == 'upload' ? '${c.speedLive.toStringAsFixed(1)} Mbps' : c.speedLive.toStringAsFixed(1)}', style: t.titleLarge),
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
        ],
        busyButton(busy: c.isBusy('speed'), label: 'Start test', onPressed: c.runSpeedTest),
      ]),
      if (s != null)
        InfoCard(title: 'Results', icon: Icons.analytics_outlined, children: [
          Wrap(spacing: 24, runSpacing: 12, children: [
            _Metric('Download', '${s.downloadMbps.toStringAsFixed(1)} Mbps'),
            _Metric('Upload', '${s.uploadMbps.toStringAsFixed(1)} Mbps'),
            _Metric('Ping', ms(s.idle.median)),
            _Metric('Jitter', ms(s.idle.jitter)),
            _Metric('Packet loss', '${s.packetLossPct.toStringAsFixed(1)} %'),
            _Metric('Bufferbloat', '${s.bufferbloatGrade} (+${ms(s.bufferbloatMs)})'),
          ]),
          const SizedBox(height: 12),
          KV('Loaded ping (down)', ms(s.loadedDown.median)),
          KV('Loaded ping (up)', ms(s.loadedUp.median)),
          const SizedBox(height: 8),
          Text('Server: Cloudflare (speed.cloudflare.com). Bufferbloat is the extra latency while the line is saturated; '
              'grade C or worse means calls and games lag whenever someone downloads. Fix it with router QoS/SQM.', style: t.bodySmall),
        ]),
    ]);
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 140,
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      Text(value, style: Theme.of(context).textTheme.titleLarge),
    ]),
  );
}

// ---------------------------------------------------------------- Wi-Fi

class WifiPage extends StatelessWidget {
  const WifiPage({super.key, required this.c});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final can = c.platform.capabilities.wifiScan;
    final sorted = [...c.aps]..sort((a, b) => b.rssi.compareTo(a.rssi));
    return PageScaffold(title: 'Wi-Fi channel analyzer', children: [
      if (!can)
        const LimitNote('Apple does not allow apps to scan nearby Wi-Fi networks (that needs the restricted NEHotspotHelper '
            'entitlement). Run the analyzer from NetPulse on Android or Windows on the same network, or use the guided steps under Router.'),
      if (can) ...[
        busyButton(busy: c.isBusy('scan'), label: 'Scan networks', icon: Icons.radar, onPressed: c.scanWifi),
        const SizedBox(height: 8),
        if (Platform.isAndroid)
          Text('Android limits apps to 4 scans every 2 minutes. Location must be on for scan results.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
      ],
      for (final r in c.channelRecs)
        InfoCard(
          title: '${r.band.label}: use channel ${r.channel} at ${r.widthMhz} MHz',
          icon: r.changeAdvised ? Icons.swap_horiz : Icons.check_circle_outline,
          children: [
            if (r.currentChannel != null) KV('Your channel now', '${r.currentChannel}'),
            Text(r.reason),
            const SizedBox(height: 8),
            for (final s in r.scores.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  SizedBox(width: 64, child: Text('Ch ${s.channel}${s.dfs ? '*' : ''}')),
                  Expanded(child: LinearProgressIndicator(value: s.quality / 100, minHeight: 8)),
                  SizedBox(width: 90, child: Text('  ${s.apCount} nets', textAlign: TextAlign.right)),
                ]),
              ),
          ],
        ),
      if (sorted.isNotEmpty)
        InfoCard(title: 'Nearby networks (${sorted.length})', icon: Icons.wifi_find, children: [
          for (final a in sorted.take(40))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(a.isConnected ? Icons.wifi : Icons.wifi_outlined, color: a.isConnected ? Theme.of(context).colorScheme.primary : null),
              title: Text(a.ssid.isEmpty ? '(hidden)' : a.ssid),
              subtitle: Text('${a.band.label} · ch ${a.channel} · ${a.channelWidthMhz} MHz · ${a.bssid}'),
              trailing: Text('${a.rssi} dBm'),
            ),
        ]),
    ]);
  }
}

// ---------------------------------------------------------------- DNS & MTU

class DnsPage extends StatelessWidget {
  const DnsPage({super.key, required this.c});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final fast = c.fastestPublicDns;
    return PageScaffold(title: 'DNS & MTU', children: [
      InfoCard(title: 'DNS benchmark', icon: Icons.dns, children: [
        Text('Queries 8 popular domains x 3 rounds against your current DNS and 5 public resolvers, over UDP and DNS-over-HTTPS.'),
        const SizedBox(height: 12),
        busyButton(busy: c.isBusy('dns'), label: c.dnsProgress ?? 'Run benchmark', onPressed: c.benchmarkDns),
        if (c.dnsResults.isNotEmpty) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(columns: const [
              DataColumn(label: Text('Resolver')),
              DataColumn(label: Text('Via')),
              DataColumn(label: Text('Median'), numeric: true),
              DataColumn(label: Text('p90'), numeric: true),
              DataColumn(label: Text('Success'), numeric: true),
            ], rows: [
              for (final r in c.dnsResults)
                DataRow(cells: [
                  DataCell(Text('${r.resolver.name}${r.resolver.isSystem ? '' : ' (${r.resolver.ipv4})'}')),
                  DataCell(Text(r.transport == DnsTransport.udp ? 'UDP' : 'DoH')),
                  DataCell(Text(ms(r.medianMs))),
                  DataCell(Text(ms(r.p90Ms))),
                  DataCell(Text('${(r.successRate * 100).round()}%')),
                ]),
            ]),
          ),
        ],
        if (fast != null) ...[
          const SizedBox(height: 12),
          busyButton(
            busy: c.isBusy('applyDns'),
            label: 'Use ${fast.name} on this device',
            icon: Icons.check,
            onPressed: () async {
              final o = await c.applyDeviceDns(fast, confirm: confirmKeep(context));
              if (context.mounted) showOutcome(context, o);
            },
          ),
          const SizedBox(height: 8),
          Text(c.platform.capabilities.dnsMethod, style: Theme.of(context).textTheme.bodySmall),
          if (Platform.isAndroid && fast.dotHost != null)
            TextButton.icon(
              onPressed: () => c.platform.openSettings('privateDns'),
              icon: const Icon(Icons.open_in_new),
              label: Text('Or set Private DNS to "${fast.dotHost}" (Settings > Network > Private DNS)'),
            ),
          if (Platform.isIOS)
            const LimitNote('After tapping, open Settings > General > VPN & Device Management > DNS and select NetPulse.'),
        ],
      ]),
      InfoCard(title: 'Path MTU discovery', icon: Icons.straighten, children: [
        if (!c.platform.capabilities.pmtud)
          const LimitNote('iOS does not allow "do not fragment" pings. Most home connections use 1500 (cable/fibre) or 1492 (PPPoE).')
        else ...[
          busyButton(busy: c.isBusy('mtu'), label: 'Find optimal MTU', onPressed: c.probeMtu),
          if (c.mtu != null) ...[
            const SizedBox(height: 12),
            KV('Path MTU', c.mtu!.pathMtu?.toString()),
            KV('Probes sent', '${c.mtu!.probes}'),
            Text(c.mtu!.verdict),
          ],
        ],
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- Router

class RouterPage extends StatelessWidget {
  const RouterPage({super.key, required this.c});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final r = c.router;
    return PageScaffold(title: 'Router', children: [
      busyButton(busy: c.isBusy('router'), label: 'Discover router', icon: Icons.travel_explore, onPressed: c.discoverRouter),
      const SizedBox(height: 12),
      if (r != null) ...[
        InfoCard(title: r.displayName, icon: Icons.router, children: [
          KV('Gateway', r.gatewayIp),
          KV('Vendor', r.vendor),
          KV('Model', r.model),
          KV('MAC', r.macAddress),
          KV('Web server', r.httpServer),
          KV('Page title', r.httpTitle),
          KV('UPnP IGD', r.hasUpnpIgd ? 'Yes' : 'No'),
          KV('TR-064', r.hasTr064 ? 'Yes (${r.tr064Services.length} services)' : 'No'),
          KV('WAN IP', c.routerWanIp),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri.parse(r.adminUrl ?? 'http://${r.gatewayIp}'), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_browser),
            label: const Text('Open router admin page'),
          ),
        ]),
        if (r.hasTr064)
          InfoCard(title: 'Automated mode', icon: Icons.auto_fix_high, children: [
            const Text('Your router supports TR-064. NetPulse can set the recommended Wi-Fi channels and DNS directly, '
                'after saving a backup of the current values. Your admin password is sent only to the router.'),
            const SizedBox(height: 12),
            busyButton(
              busy: c.isBusy('routerOptimize'),
              label: 'Apply recommended settings',
              icon: Icons.bolt,
              onPressed: () => _automate(context),
            ),
          ]),
        _GuideCard(guide: RouterGuides.forRouter(r, c.recommendation)),
      ],
    ]);
  }

  Future<void> _automate(BuildContext context) async {
    final r = c.router!;
    final existing = await CredentialVault.instance.get(r.gatewayIp);
    if (!context.mounted) return;
    final creds = existing ?? await _askCredentials(context, r.gatewayIp);
    if (creds == null || !context.mounted) return;
    final o = await c.optimizeRouter(creds: creds, channel: c.channelRecs.isNotEmpty, dns: c.fastestPublicDns != null, confirm: confirmKeep(context));
    if (context.mounted) showOutcome(context, o);
  }

  Future<RouterCredentials?> _askCredentials(BuildContext context, String id) async {
    final user = TextEditingController();
    final pass = TextEditingController();
    var remember = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Router admin sign-in'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: user, decoration: const InputDecoration(labelText: 'Username (often blank or admin)')),
            TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
            CheckboxListTile(
              value: remember,
              onChanged: (v) => set(() => remember = v ?? false),
              title: const Text('Remember on this device (encrypted)'),
              contentPadding: EdgeInsets.zero,
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
          ],
        ),
      ),
    );
    if (ok != true) return null;
    final creds = RouterCredentials(user.text, pass.text);
    await CredentialVault.instance.put(id, creds, remember: remember);
    return creds;
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.guide});
  final RouterGuide guide;
  @override
  Widget build(BuildContext context) => InfoCard(title: 'Guided assistant: ${guide.vendor}', icon: Icons.checklist, children: [
    Text(guide.loginHint),
    const SizedBox(height: 8),
    for (final (i, s) in guide.steps.indexed)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
        title: Text(s.title),
        subtitle: Text(s.detail),
      ),
  ]);
}

// ---------------------------------------------------------------- Optimize

class OptimizePage extends StatefulWidget {
  const OptimizePage({super.key, required this.c});
  final AppController c;
  @override
  State<OptimizePage> createState() => _OptimizePageState();
}

class _OptimizePageState extends State<OptimizePage> {
  bool dns = true, tcp = true, power = true, mtu = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final snaps = c.snapshots.snapshots;
    return PageScaffold(title: 'Optimize & restore', children: [
      if (Platform.isWindows)
        InfoCard(title: 'This PC (${c.winAdapter?.name ?? 'no adapter'})', icon: Icons.computer, children: [
          CheckboxListTile(
            value: dns,
            onChanged: (v) => setState(() => dns = v!),
            title: Text('Fastest DNS${c.fastestPublicDns != null ? ' (${c.fastestPublicDns!.name})' : ' (run DNS benchmark first)'}'),
            subtitle: const Text('Windows 11 also turns on DNS-over-HTTPS for it'),
          ),
          CheckboxListTile(value: tcp, onChanged: (v) => setState(() => tcp = v!), title: const Text('TCP receive window auto-tuning + RSS'), subtitle: const Text('netsh int tcp autotuninglevel=normal')),
          CheckboxListTile(value: power, onChanged: (v) => setState(() => power = v!), title: const Text('Disable Wi-Fi power saving'), subtitle: const Text('Adapter power management + power plan Maximum Performance')),
          CheckboxListTile(
            value: mtu,
            onChanged: c.recommendation.mtu == null ? null : (v) => setState(() => mtu = v!),
            title: Text('Set MTU${c.recommendation.mtu != null ? ' to ${c.recommendation.mtu}' : ' (only if below 1500)'}'),
          ),
          const SizedBox(height: 8),
          busyButton(
            busy: c.isBusy('winOptimize'),
            label: 'Optimize (asks for administrator)',
            icon: Icons.admin_panel_settings,
            onPressed: () async {
              final o = await c.optimizeWindows(dns: dns, tcp: tcp, power: power, applyMtu: mtu, confirm: confirmKeep(context));
              if (context.mounted) showOutcome(context, o);
            },
          ),
        ])
      else
        InfoCard(title: 'This device', icon: Icons.phone_android, children: [
          Text(Platform.isIOS
              ? 'iOS lets apps change only DNS (as an encrypted DNS profile). Wi-Fi radio settings must be changed on the router.'
              : 'Android lets apps change DNS through a local VPN tunnel without root. TCP and radio settings need the router.'),
          const SizedBox(height: 8),
          KV('Active DNS fix', c.activeDns ?? 'None'),
          if (c.fastestPublicDns != null)
            busyButton(
              busy: c.isBusy('applyDns'),
              label: 'Apply ${c.fastestPublicDns!.name} DNS',
              icon: Icons.check,
              onPressed: () async {
                final o = await c.applyDeviceDns(c.fastestPublicDns!, confirm: confirmKeep(context));
                if (context.mounted) showOutcome(context, o);
              },
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => c.platform.openSettings('wifi'), icon: const Icon(Icons.settings), label: const Text('Open Wi-Fi settings')),
        ]),
      InfoCard(
        title: 'Backups & rollback',
        icon: Icons.restore,
        trailing: FilledButton.tonalIcon(
          onPressed: snaps.isEmpty || c.isBusy('restore')
              ? null
              : () async {
                  final errors = await c.restoreAllDefaults();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(errors.isEmpty ? 'Original settings restored.' : errors.join('\n')),
                    ));
                  }
                },
          icon: const Icon(Icons.settings_backup_restore),
          label: const Text('Restore defaults'),
        ),
        children: [
          if (snaps.isEmpty) const Text('No changes made yet. Every change saves a snapshot here first.'),
          for (final s in snaps)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(switch (s.status) {
                SnapshotStatus.kept => Icons.check_circle,
                SnapshotStatus.pending => Icons.hourglass_top,
                SnapshotStatus.failed => Icons.error,
                _ => Icons.undo,
              }),
              title: Text(s.changeSummary.isEmpty ? s.description : s.changeSummary),
              subtitle: Text('${s.description} · ${s.createdAt.toLocal().toString().substring(0, 16)} · ${s.status.name}'),
            ),
        ],
      ),
      if (c.log.isNotEmpty)
        InfoCard(title: 'Activity log', icon: Icons.receipt_long, children: [
          for (final l in c.log.take(30)) Text(l, style: Theme.of(context).textTheme.bodySmall),
        ]),
    ]);
  }
}
