// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';
import 'package:flutter/services.dart';

enum RecoveryStartup { none, restored, failed }

/// Fedora adapter using the same tested Python standard-library recovery
/// implementation as the offline CLI. No shell, external services or raw
/// exception output. The release asset is generated from scripts/backup.py.
class RecoveryService {
  RecoveryService(this.directory);
  final Directory directory;
  bool _busy = false;
  String get databasePath => directory.path + Platform.pathSeparator + 'shard.sqlite';
  Directory get pending => Directory(directory.path + '/.shard-restore-pending');
  Directory get processing => Directory(directory.path + '/.shard-restore-processing');

  Future<void> _run(String command,[String? path]) async {
    if (_busy) throw StateError('Recovery operation already running');
    if (path != null && !path.startsWith('/')) throw const FormatException('Absolute path required');
    _busy = true;
    Directory? temp;
    try {
      temp = await Directory.systemTemp.createTemp('shard-recovery-');
      final script = File(temp.path + '/backup.py');
      await script.writeAsString(await rootBundle.loadString('assets/recovery/backup.py'));
      final result = await Process.run('python3',[script.path,'--db',databasePath,command,
        if (path != null) path]);
      if (result.exitCode != 0) throw StateError('Recovery operation failed');
    } finally {
      try { await temp?.delete(recursive:true); } finally { _busy = false; }
    }
  }

  Future<void> backup(String path) => _run('backup-live',path);
  Future<void> subscriptions(String path) => _run('subscriptions-live',path);
  Future<void> prepareRestore(String path) => _run('prepare-restore',path);
  Future<void> cancelRestore() => _run('cancel-pending');

  Future<RecoveryStartup> restoreAtStartup() async {
    if (await processing.exists()) return RecoveryStartup.failed;
    if (!await pending.exists()) return RecoveryStartup.none;
    try {
      await _run('restore-pending');
      return RecoveryStartup.restored;
    } catch (_) {
      return RecoveryStartup.failed;
    }
  }
}
