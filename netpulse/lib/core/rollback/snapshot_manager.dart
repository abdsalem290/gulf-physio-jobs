// Safe Backup / Rollback manager.
//
// Rule: no optimizer may change a setting without first calling
// [SnapshotManager.guardedApply], which
//   1. captures the current state through the target's `capture()`,
//   2. persists the snapshot to disk BEFORE anything changes,
//   3. applies the change,
//   4. runs a connectivity watchdog (gateway + internet) for a grace period,
//   5. auto-restores if connectivity is lost, or if the user does not
//      confirm "Keep changes" in time (like a display-resolution change).
//
// Snapshots survive app restarts, so "Restore defaults" works even after a
// crash in the middle of an optimization.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Anything that can be snapshotted and restored: a Windows adapter's
/// DNS/TCP/power settings, a router's Wi-Fi channel + DNS, Android DNS VPN.
abstract class RollbackTarget {
  String get id; // stable key, e.g. "windows.adapter.{GUID}" or "router.192.168.1.1"
  String get description;
  Future<Map<String, dynamic>> capture();
  Future<void> restore(Map<String, dynamic> state);
}

class Snapshot {
  Snapshot({
    required this.id,
    required this.targetId,
    required this.description,
    required this.createdAt,
    required this.state,
    this.changeSummary = '',
    this.status = SnapshotStatus.pending,
  });

  final String id;
  final String targetId;
  final String description;
  final DateTime createdAt;
  final Map<String, dynamic> state;
  final String changeSummary;
  SnapshotStatus status;

  Map<String, dynamic> toJson() => {
    'id': id,
    'targetId': targetId,
    'description': description,
    'createdAt': createdAt.toIso8601String(),
    'state': state,
    'changeSummary': changeSummary,
    'status': status.name,
  };

  static Snapshot fromJson(Map<String, dynamic> j) => Snapshot(
    id: j['id'] as String,
    targetId: j['targetId'] as String,
    description: j['description'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
    state: (j['state'] as Map).cast<String, dynamic>(),
    changeSummary: j['changeSummary'] as String? ?? '',
    status: SnapshotStatus.values.byName(j['status'] as String? ?? 'pending'),
  );
}

enum SnapshotStatus { pending, kept, restored, autoRestored, failed }

enum ApplyOutcome { kept, rolledBackNoConnectivity, rolledBackNotConfirmed, rolledBackError }

class ConnectivityProbe {
  ConnectivityProbe({this.gatewayIp});
  final String? gatewayIp;

  /// True when we can open TCP to a public anycast resolver, or (for router
  /// changes that restart Wi-Fi) at least reach the gateway's web UI.
  Future<bool> check({bool internet = true}) async {
    final targets = <(String, int)>[
      if (internet) ('1.1.1.1', 443),
      if (internet) ('8.8.8.8', 443),
      if (gatewayIp != null) (gatewayIp!, 80),
    ];
    for (final (host, port) in targets) {
      try {
        final s = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
        s.destroy();
        return true;
      } catch (_) {}
    }
    return false;
  }
}

class SnapshotManager {
  SnapshotManager._(this._file);
  final File _file;
  final List<Snapshot> _snapshots = [];

  static Future<SnapshotManager> open() async {
    final dir = await getApplicationSupportDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}rollback_snapshots.json');
    final m = SnapshotManager._(f);
    if (await f.exists()) {
      try {
        final list = jsonDecode(await f.readAsString()) as List;
        m._snapshots.addAll(list.map((e) => Snapshot.fromJson((e as Map).cast<String, dynamic>())));
      } catch (_) {
        // corrupted file: keep a copy for support, start fresh
        await f.copy('${f.path}.corrupt');
      }
    }
    return m;
  }

  List<Snapshot> get snapshots => List.unmodifiable(_snapshots.reversed);

  /// Oldest snapshot per target = the state before NetPulse touched it.
  Snapshot? originalFor(String targetId) {
    for (final s in _snapshots) {
      if (s.targetId == targetId) return s;
    }
    return null;
  }

  Future<void> _save() async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(_snapshots.map((s) => s.toJson()).toList()), flush: true);
    await tmp.rename(_file.path); // atomic replace
  }

  /// Captures, persists, applies, watches. [confirm] is shown by the UI and
  /// must complete with true within [confirmWindow] to keep the change.
  Future<ApplyOutcome> guardedApply({
    required RollbackTarget target,
    required String changeSummary,
    required Future<void> Function() apply,
    Future<bool> Function(Duration window)? confirm,
    ConnectivityProbe? probe,
    Duration settle = const Duration(seconds: 6),
    Duration confirmWindow = const Duration(seconds: 20),
    bool requireInternet = true,
  }) async {
    final snap = Snapshot(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      targetId: target.id,
      description: target.description,
      createdAt: DateTime.now(),
      state: await target.capture(),
      changeSummary: changeSummary,
    );
    _snapshots.add(snap);
    await _save(); // persisted BEFORE the change

    try {
      await apply();
    } catch (e) {
      await _restore(snap, SnapshotStatus.failed);
      return ApplyOutcome.rolledBackError;
    }

    if (probe != null) {
      await Future<void>.delayed(settle);
      var ok = false;
      for (var i = 0; i < 5 && !ok; i++) {
        ok = await probe.check(internet: requireInternet);
        if (!ok) await Future<void>.delayed(const Duration(seconds: 3));
      }
      if (!ok) {
        await _restore(snap, SnapshotStatus.autoRestored);
        return ApplyOutcome.rolledBackNoConnectivity;
      }
    }

    if (confirm != null) {
      final keep = await confirm(confirmWindow).timeout(confirmWindow, onTimeout: () => false);
      if (!keep) {
        await _restore(snap, SnapshotStatus.restored);
        return ApplyOutcome.rolledBackNotConfirmed;
      }
    }
    snap.status = SnapshotStatus.kept;
    await _save();
    return ApplyOutcome.kept;
  }

  /// 1-click restore of one snapshot (the UI calls this with the target).
  Future<void> restore(Snapshot snap, RollbackTarget target) async {
    await target.restore(snap.state);
    snap.status = SnapshotStatus.restored;
    await _save();
  }

  /// Restore every target to its ORIGINAL state (oldest snapshot).
  Future<List<String>> restoreAllDefaults(Map<String, RollbackTarget> targets) async {
    final errors = <String>[];
    for (final entry in targets.entries) {
      final original = originalFor(entry.key);
      if (original == null) continue;
      try {
        await entry.value.restore(original.state);
        original.status = SnapshotStatus.restored;
      } catch (e) {
        errors.add('${entry.value.description}: $e');
      }
    }
    await _save();
    return errors;
  }

  final Map<String, RollbackTarget> _live = {};
  void register(RollbackTarget t) => _live[t.id] = t;

  Future<void> _restore(Snapshot snap, SnapshotStatus status) async {
    final t = _live[snap.targetId];
    try {
      await t?.restore(snap.state);
      snap.status = status;
    } catch (_) {
      snap.status = SnapshotStatus.failed;
    }
    await _save();
  }

  Future<void> clearHistory() async {
    // Keep the originals so "Restore defaults" always works.
    final originals = <String, Snapshot>{};
    for (final s in _snapshots) {
      originals.putIfAbsent(s.targetId, () => s);
    }
    _snapshots
      ..clear()
      ..addAll(originals.values);
    await _save();
  }
}
