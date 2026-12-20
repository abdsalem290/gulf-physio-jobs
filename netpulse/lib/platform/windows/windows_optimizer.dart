// Windows 10/11 Wi-Fi & DNS Optimizer.
//
// Changes it can make (each one captured first by [WindowsAdapterTarget] so
// "Restore defaults" can undo it with one click):
//   * DNS servers on the active adapter (Set-DnsClientServerAddress), and on
//     Windows 11 the DNS-over-HTTPS auto-upgrade flag for those servers.
//   * TCP Receive Window Auto-Tuning -> normal (netsh int tcp set global).
//   * Receive Side Scaling -> enabled (Set-NetOffloadGlobalSetting).
//   * Wi-Fi power saving off: adapter "allow the computer to turn off this
//     device" (Set-NetAdapterPowerManagement) and the power plan's Wireless
//     Adapter Settings -> Maximum Performance (powercfg).
//   * Optional IPv4 MTU from Path MTU Discovery (Set-NetIPInterface).
//
// UAC: reads run unelevated. Writes run in ONE elevated PowerShell process
// (Start-Process -Verb RunAs) so the user sees a single UAC prompt. If the
// app itself already runs elevated, the script runs directly.

import 'dart:convert';
import 'dart:io';

import '../../core/rollback/snapshot_manager.dart';

String psQuote(String s) => "'${s.replaceAll("'", "''")}'";

String psArray(List<String> items) => '@(${items.map(psQuote).join(',')})';

class PsResult {
  PsResult(this.ok, this.data, this.error);
  final bool ok;
  final dynamic data;
  final String? error;
}

class PowerShell {
  static Future<PsResult> run(String script) async {
    try {
      final r = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', _wrapUtf8(script)],
        stdoutEncoding: utf8,
      );
      final out = (r.stdout as String).trim();
      if (r.exitCode != 0) return PsResult(false, null, (r.stderr as String).trim());
      if (out.isEmpty) return PsResult(true, null, null);
      try {
        return PsResult(true, jsonDecode(out), null);
      } catch (_) {
        return PsResult(true, out, null);
      }
    } catch (e) {
      return PsResult(false, null, e.toString());
    }
  }

  static String _wrapUtf8(String s) => '[Console]::OutputEncoding=[Text.Encoding]::UTF8; $s';

  static Future<bool> isElevated() async {
    final r = await run(
      '([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent())'
      '.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) | ConvertTo-Json',
    );
    return r.data == true;
  }

  /// Runs [body] elevated (one UAC prompt). [body] must assign `$result`.
  static Future<PsResult> runElevated(String body) async {
    final dir = await Directory.systemTemp.createTemp('netpulse_');
    final script = File('${dir.path}\\apply.ps1');
    final out = File('${dir.path}\\result.json');
    await script.writeAsString(
      '\uFEFF' // BOM: Windows PowerShell 5.1 then reads the file as UTF-8
      '\$ErrorActionPreference = "Stop"\n'
      '\$log = New-Object System.Collections.ArrayList\n'
      'try {\n$body\n'
      '  @{ ok = \$true; log = \$log; result = \$result } | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -Path ${psQuote(out.path)}\n'
      '} catch {\n'
      '  @{ ok = \$false; log = \$log; error = \$_.Exception.Message } | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -Path ${psQuote(out.path)}\n'
      '}\n',
    );
    try {
      if (await isElevated()) {
        await Process.run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script.path]);
      } else {
        final launch = await run(
          '\$p = ${psQuote(script.path)}; '
          "Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden "
          "-ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File \"' + \$p + '\"')",
        );
        if (!launch.ok) {
          return PsResult(false, null, 'Administrator permission was not granted (UAC cancelled).');
        }
      }
      if (!await out.exists()) return PsResult(false, null, 'The elevated script produced no result.');
      var text = await out.readAsString();
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final j = jsonDecode(text) as Map<String, dynamic>;
      return PsResult(j['ok'] == true, j, j['error'] as String?);
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }
}

class WindowsAdapter {
  WindowsAdapter({
    required this.index,
    required this.name,
    required this.description,
    required this.guid,
    required this.isWifi,
    this.mac,
    this.linkSpeed,
    this.ipv4,
    this.gateway,
    this.gatewayMac,
    this.dnsServers = const [],
  });

  final int index;
  final String name;
  final String description;
  final String guid; // "{...}"
  final bool isWifi;
  final String? mac;
  final String? linkSpeed;
  final String? ipv4;
  final String? gateway;
  final String? gatewayMac;
  final List<String> dnsServers;
}

class WindowsOptimizer {
  static const _wirelessSub = '19cad22d-b6c5-4ea6-b6e7-1d4e4c8bd2e3';
  static const _wirelessPowerSaving = '12bc94fc-c7fd-4c2f-a14b-ae9a6c4b0cbf';

  static Future<bool> isWindows11() async {
    final r = await PowerShell.run('[Environment]::OSVersion.Version.Build');
    return (int.tryParse('${r.data}') ?? 0) >= 22000;
  }

  /// The adapter that carries the default route with the lowest metric.
  static Future<WindowsAdapter?> activeAdapter() async {
    final r = await PowerShell.run(r'''
$ErrorActionPreference = 'SilentlyContinue'
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
if (-not $route) { 'null'; return }
$i = $route.InterfaceIndex
$a = Get-NetAdapter -InterfaceIndex $i
$ip = (Get-NetIPAddress -InterfaceIndex $i -AddressFamily IPv4 | Select-Object -First 1).IPAddress
$gw = $route.NextHop
$gwMac = (Get-NetNeighbor -IPAddress $gw -ErrorAction SilentlyContinue | Select-Object -First 1).LinkLayerAddress
$dns = @((Get-DnsClientServerAddress -InterfaceIndex $i -AddressFamily IPv4).ServerAddresses)
[pscustomobject]@{
  index = $i; name = $a.Name; description = $a.InterfaceDescription; guid = "$($a.InterfaceGuid)"
  isWifi = ($a.NdisPhysicalMedium -eq 9 -or $a.PhysicalMediaType -match '802\.11')
  mac = $a.MacAddress; linkSpeed = $a.LinkSpeed; ipv4 = $ip; gateway = $gw; gatewayMac = $gwMac; dns = $dns
} | ConvertTo-Json -Compress
''');
    final d = r.data;
    if (d is! Map) return null;
    return WindowsAdapter(
      index: (d['index'] as num).toInt(),
      name: d['name'] as String,
      description: d['description'] as String? ?? '',
      guid: d['guid'] as String,
      isWifi: d['isWifi'] as bool? ?? false,
      mac: d['mac'] as String?,
      linkSpeed: d['linkSpeed'] as String?,
      ipv4: d['ipv4'] as String?,
      gateway: d['gateway'] as String?,
      gatewayMac: d['gatewayMac'] as String?,
      dnsServers: ((d['dns'] as List?) ?? const []).map((e) => '$e').toList(),
    );
  }
}

/// Everything the optimizer may change on one adapter, as one rollback unit.
class WindowsAdapterTarget implements RollbackTarget {
  WindowsAdapterTarget(this.adapter);
  final WindowsAdapter adapter;

  @override
  String get id => 'windows.adapter.${adapter.guid}';

  @override
  String get description => 'Windows adapter "${adapter.name}"';

  String get _dohKey =>
      'HKLM:\\SYSTEM\\CurrentControlSet\\Services\\Dnscache\\InterfaceSpecificParameters\\${adapter.guid}\\DohInterfaceSettings\\Doh';

  @override
  Future<Map<String, dynamic>> capture() async {
    final r = await PowerShell.run('''
\$ErrorActionPreference = 'SilentlyContinue'
\$i = ${adapter.index}
\$a = Get-NetAdapter -InterfaceIndex \$i
\$ns = (Get-ItemProperty "HKLM:\\SYSTEM\\CurrentControlSet\\Services\\Tcpip\\Parameters\\Interfaces\\${adapter.guid}").NameServer
\$dns = @((Get-DnsClientServerAddress -InterfaceIndex \$i -AddressFamily IPv4).ServerAddresses)
\$tcp = Get-NetTCPSetting -SettingName Internet
\$rss = "\$((Get-NetOffloadGlobalSetting).ReceiveSideScaling)"
\$pm = Get-NetAdapterPowerManagement -Name \$a.Name
\$mtu = (Get-NetIPInterface -InterfaceIndex \$i -AddressFamily IPv4).NlMtu
\$pc = (powercfg /q SCHEME_CURRENT ${WindowsOptimizer._wirelessSub} ${WindowsOptimizer._wirelessPowerSaving}) | Out-String
\$hex = [regex]::Matches(\$pc, '0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt32(\$_.Groups[1].Value, 16) }
\$doh = @()
if (Test-Path ${psQuote(_dohKey)}) { \$doh = @(Get-ChildItem ${psQuote(_dohKey)} | ForEach-Object { \$_.PSChildName }) }
[pscustomobject]@{
  dnsStatic = -not [string]::IsNullOrWhiteSpace(\$ns)
  dns = \$dns
  autoTuning = "\$(\$tcp.AutoTuningLevelLocal)"
  rss = \$rss
  allowTurnOff = "\$(\$pm.AllowComputerToTurnOffDevice)"
  mtu = \$mtu
  wifiPowerAc = if (\$hex.Count -ge 2) { \$hex[-2] } else { \$null }
  wifiPowerDc = if (\$hex.Count -ge 2) { \$hex[-1] } else { \$null }
  dohServers = \$doh
} | ConvertTo-Json -Compress
''');
    if (r.data is! Map) throw StateError('Could not read adapter settings: ${r.error}');
    return (r.data as Map).cast<String, dynamic>();
  }

  /// Applies the optimization plan in a single elevated script.
  Future<PsResult> optimize({
    List<String>? dns,
    bool enableDoh = false,
    bool tcpAutoTuning = true,
    bool rss = true,
    bool disableWifiPowerSaving = true,
    int? mtu,
  }) async {
    final b = StringBuffer('\$i = ${adapter.index}\n\$name = ${psQuote(adapter.name)}\n');
    if (dns != null && dns.isNotEmpty) {
      b.writeln('Set-DnsClientServerAddress -InterfaceIndex \$i -ServerAddresses ${psArray(dns)}; [void]\$log.Add("DNS set to ${dns.join(', ')}")');
      if (enableDoh) {
        // Windows 11 only: mark each server for automatic DoH upgrade, the
        // same registry values the Settings app writes ("Encrypted only").
        b.writeln('if ([Environment]::OSVersion.Version.Build -ge 22000) {');
        for (final ip in dns) {
          b.writeln('  if (Get-DnsClientDohServerAddress -ServerAddress ${psQuote(ip)} -ErrorAction SilentlyContinue) {');
          b.writeln('    \$k = ${psQuote('$_dohKey\\$ip')}; New-Item -Path \$k -Force | Out-Null');
          b.writeln('    New-ItemProperty -Path \$k -Name DohFlags -PropertyType QWord -Value 1 -Force | Out-Null; [void]\$log.Add("DoH enabled for $ip") }');
        }
        b.writeln('}');
      }
    }
    if (tcpAutoTuning) {
      b.writeln('netsh int tcp set global autotuninglevel=normal | Out-Null; [void]\$log.Add("TCP auto-tuning: normal")');
    }
    if (rss) {
      b.writeln('try { Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled; [void]\$log.Add("RSS enabled") } catch { [void]\$log.Add("RSS unchanged: \$(\$_.Exception.Message)") }');
    }
    if (disableWifiPowerSaving && adapter.isWifi) {
      b.writeln('try { Set-NetAdapterPowerManagement -Name \$name -AllowComputerToTurnOffDevice Disabled; [void]\$log.Add("Adapter power-off disabled") } catch { [void]\$log.Add("Adapter power setting unsupported") }');
      b.writeln('powercfg /setacvalueindex SCHEME_CURRENT ${WindowsOptimizer._wirelessSub} ${WindowsOptimizer._wirelessPowerSaving} 0');
      b.writeln('powercfg /setdcvalueindex SCHEME_CURRENT ${WindowsOptimizer._wirelessSub} ${WindowsOptimizer._wirelessPowerSaving} 0');
      b.writeln('powercfg /setactive SCHEME_CURRENT; [void]\$log.Add("Wireless power plan: Maximum Performance")');
    }
    if (mtu != null && mtu >= 1280 && mtu <= 1500) {
      b.writeln('Set-NetIPInterface -InterfaceIndex \$i -AddressFamily IPv4 -NlMtuBytes $mtu; [void]\$log.Add("IPv4 MTU: $mtu")');
    }
    b.writeln('ipconfig /flushdns | Out-Null; \$result = "applied"');
    return PowerShell.runElevated(b.toString());
  }

  @override
  Future<void> restore(Map<String, dynamic> s) async {
    final b = StringBuffer('\$i = ${adapter.index}\n\$name = ${psQuote(adapter.name)}\n\$ErrorActionPreference = "Continue"\n');
    final dns = ((s['dns'] as List?) ?? const []).map((e) => '$e').toList();
    if (s['dnsStatic'] == true && dns.isNotEmpty) {
      b.writeln('Set-DnsClientServerAddress -InterfaceIndex \$i -ServerAddresses ${psArray(dns)}');
    } else {
      b.writeln('Set-DnsClientServerAddress -InterfaceIndex \$i -ResetServerAddresses');
    }
    // DoH flags: remove any server key we added, keep the user's own.
    final keepDoh = ((s['dohServers'] as List?) ?? const []).map((e) => '$e').toList();
    b.writeln('if (Test-Path ${psQuote(_dohKey)}) { Get-ChildItem ${psQuote(_dohKey)} | Where-Object { ${psArray(keepDoh)} -notcontains \$_.PSChildName } | Remove-Item -Recurse -Force }');
    final level = '${s['autoTuning'] ?? 'Normal'}'.toLowerCase();
    if (const ['normal', 'disabled', 'highlyrestricted', 'restricted', 'experimental'].contains(level)) {
      b.writeln('netsh int tcp set global autotuninglevel=$level | Out-Null');
    }
    final rss = '${s['rss'] ?? ''}';
    if (rss == 'Enabled' || rss == 'Disabled') b.writeln('Set-NetOffloadGlobalSetting -ReceiveSideScaling $rss');
    final turnOff = '${s['allowTurnOff'] ?? ''}';
    if (turnOff == 'Enabled' || turnOff == 'Disabled') {
      b.writeln('Set-NetAdapterPowerManagement -Name \$name -AllowComputerToTurnOffDevice $turnOff');
    }
    if (s['wifiPowerAc'] != null) {
      b.writeln('powercfg /setacvalueindex SCHEME_CURRENT ${WindowsOptimizer._wirelessSub} ${WindowsOptimizer._wirelessPowerSaving} ${s['wifiPowerAc']}');
      b.writeln('powercfg /setdcvalueindex SCHEME_CURRENT ${WindowsOptimizer._wirelessSub} ${WindowsOptimizer._wirelessPowerSaving} ${s['wifiPowerDc'] ?? s['wifiPowerAc']}');
      b.writeln('powercfg /setactive SCHEME_CURRENT');
    }
    final mtu = (s['mtu'] as num?)?.toInt();
    if (mtu != null && mtu >= 576) b.writeln('Set-NetIPInterface -InterfaceIndex \$i -AddressFamily IPv4 -NlMtuBytes $mtu');
    b.writeln('ipconfig /flushdns | Out-Null; [void]\$log.Add("restored"); \$result = "restored"');
    final r = await PowerShell.runElevated(b.toString());
    if (!r.ok) throw StateError(r.error ?? 'Restore failed');
  }
}
