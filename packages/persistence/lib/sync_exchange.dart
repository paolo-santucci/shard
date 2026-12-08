// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:typed_data';

import 'package:shard_sync/shard_sync.dart';
import 'sync_journal.dart';

class SyncExchangeResult {
  const SyncExchangeResult(this.downloaded, this.uploaded, this.deferredWriters);
  final int downloaded;
  final int uploaded;
  final Set<String> deferredWriters;
}

/// Foreground batch exchange for an already enrolled journal and workspace.
/// Domain authorization and materialization are mandatory at the call site.
/// A storage implementation must verify exact bytes on immutable PUT.
class SyncExchange {
  SyncExchange({
    required this.journal,
    required this.storage,
    required this.workspace,
    required this.writer,
    required this.permitted,
    required this.materialize,
    required this.active,
    this.requiredDomain,
  });
  final SyncJournal journal;
  final SyncStorage storage;
  final String workspace;
  final String writer;
  final bool Function(SyncEvent) permitted;
  final Future<void> Function(SyncEvent) materialize;
  final bool Function() active;
  final String? requiredDomain;
  bool _running = false;

  void _requireActive() {
    if (!active()) throw StateError('Exchange stopped');
  }

  Set<String> _blobs(EventBatch batch) {
    final result = <String>{};
    for (final event in batch.events) {
      if (event.entityType != 'content' || event.operation != 'patch') continue;
      final hash = event.payload['blobHash'];
      if (hash is! String) throw const FormatException('Missing content hash');
      SyncBlob.pathFor(hash);
      result.add(hash);
    }
    return result;
  }

  Future<void> _pullBlobs(EventBatch batch) async {
    if (!batch.events.every(permitted)) throw StateError('Ineligible incoming event');
    for (final hash in _blobs(batch)) {
      _requireActive();
      if (await journal.readBlob(hash) != null) continue;
      final bytes = await storage.download(SyncBlob.pathFor(hash));
      _requireActive();
      await journal.cacheBlob(hash,bytes);
    }
  }

  Future<void> _pushBlobs(EventBatch batch) async {
    for (final hash in _blobs(batch)) {
      _requireActive();
      final bytes = await journal.blobBytes(hash);
      if (bytes == null) throw StateError('Missing staged blob');
      await SyncBlob.decode(bytes,hash);
      final path = SyncBlob.pathFor(hash);
      if (await storage.stat(path) != null) {
        await SyncBlob.decode(await storage.download(path),hash);
        continue;
      }
      try {
        await storage.putIfAbsent(path,bytes);
      } catch (_) {
        // Another writer may have published a different valid GZIP encoding,
        // or an upload may have succeeded before its response was lost.
        _requireActive();
        await SyncBlob.decode(await storage.download(path),hash);
      }
    }
  }

  Future<SyncExchangeResult> run({int limit = 100}) async {
    if (_running) throw StateError('Exchange already running');
    if (limit < 1 || limit > 1000) throw ArgumentError.value(limit);
    _running = true;
    try {
      _requireActive();
      await storage.connect();
      _requireActive();
      final manifest = await storage.download('workspace.json');
      if (manifest.length > 65536) throw const FormatException('Manifest too large');
      final decoded = jsonDecode(utf8.decode(manifest));
      if (decoded is! Map ||
          decoded['workspaceId'] != workspace ||
          decoded['protocolVersion'] != 1 ||
          decoded['codecVersion'] != 1 ||
          decoded['encryptionMode'] != 'none' ||
          (requiredDomain != null && decoded['domain'] != requiredDomain)) {
        throw const FormatException('Incompatible workspace');
      }

      final writerPattern = RegExp(r'^events/([A-Za-z0-9_-]{1,128})$');
      final rangePattern = RegExp(r'^([0-9]{16})-([0-9]{16})\.json\.gz$');
      final deferred = <String>{};
      var downloaded = 0;
      var uploaded = 0;
      _requireActive();
      final dirs = await storage.list('events');
      for (final dir in dirs.where((d) => d.collection)) {
        final match = writerPattern.firstMatch(dir.path);
        if (match == null) throw const FormatException('Invalid writer namespace');
        final remoteWriter = match[1]!;
        if (remoteWriter == writer) continue;
        _requireActive();
        final ranges = <(int, int, String)>[];
        for (final object in await storage.list(dir.path)) {
          if (object.collection || !object.path.startsWith(dir.path + '/')) {
            throw const FormatException('Unexpected event object');
          }
          final range = rangePattern.firstMatch(object.path.substring(dir.path.length + 1));
          if (range == null) throw const FormatException('Invalid event range');
          final first = int.parse(range[1]!);
          final last = int.parse(range[2]!);
          if (first < 1 || last < first || last - first >= maxEvents) {
            throw const FormatException('Invalid event bounds');
          }
          ranges.add((first, last, object.path));
        }
        ranges.sort((a,b) => a.$1.compareTo(b.$1));
        var cursor = await journal.checkpoint(remoteWriter);
        for (final range in ranges) {
          if (range.$2 <= cursor) continue;
          if (range.$1 > cursor + 1 || downloaded >= limit) {
            deferred.add(remoteWriter);
            break;
          }
          _requireActive();
          final bytes = await storage.download(range.$3);
          final batch = await EventBatch.decode(bytes,
            expectedWorkspace: workspace, expectedPath: range.$3);
          _requireActive();
          await _pullBlobs(batch);
          _requireActive();
          await journal.apply(batch, permitted: permitted, materialize: materialize);
          cursor = await journal.checkpoint(remoteWriter);
          downloaded++;
        }
      }

      while (uploaded < limit) {
        _requireActive();
        final staged = await journal.stage();
        if (staged == null) break;
        final batch = await EventBatch.decode(staged.bytes,
          expectedWorkspace: workspace, expectedPath: staged.path);
        if (batch.writerId != writer || !batch.events.every(permitted)) {
          throw StateError('Outgoing batch is no longer authorized');
        }
        _requireActive();
        await _pushBlobs(batch);
        _requireActive();
        if (!batch.events.every(permitted)) throw StateError('Outgoing batch revoked');
        await storage.putIfAbsent(staged.path, Uint8List.fromList(staged.bytes));
        await journal.acknowledge(staged);
        uploaded++;
      }
      return SyncExchangeResult(downloaded, uploaded, Set.unmodifiable(deferred));
    } finally {
      _running = false;
    }
  }
}
