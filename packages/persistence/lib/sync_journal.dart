// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:shard_sync/shard_sync.dart';

import 'shard_persistence.dart';

/// Durable v1 journal. The materialization callback is executed inside the
/// same Drift transaction as the journal and checkpoint. This is intentionally
/// not activated by the app until all domain policies and privacy gates pass.
class SyncJournal {
  SyncJournal(this.db);
  final ReaderDatabase db;

  Future<void> initialize() => db.transaction(() async {
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_identity(
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        workspace TEXT NOT NULL, writer TEXT NOT NULL,
        sequence INTEGER NOT NULL, clock INTEGER NOT NULL
      )''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_events(
        writer TEXT NOT NULL, sequence INTEGER NOT NULL,
        json TEXT NOT NULL, outgoing INTEGER NOT NULL,
        PRIMARY KEY(writer,sequence)
      )''');
    await db.customStatement(r'''
      CREATE INDEX IF NOT EXISTS sync_create_instance
      ON sync_events(json_extract(json,'$.entityId'))
      WHERE json_extract(json,'$.entityType')='subscription'
        AND json_extract(json,'$.operation')='create' ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_checkpoints(
        writer TEXT PRIMARY KEY, sequence INTEGER NOT NULL
      )''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_staged_batches(
        path TEXT PRIMARY KEY, first_sequence INTEGER NOT NULL,
        last_sequence INTEGER NOT NULL, bytes BLOB NOT NULL
      )''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_field_versions(
        entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, field TEXT NOT NULL,
        json TEXT NOT NULL, clock INTEGER NOT NULL, writer TEXT NOT NULL,
        sequence INTEGER NOT NULL,
        PRIMARY KEY(entity_type, entity_id, field)
      )''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_blobs(
        hash TEXT PRIMARY KEY, bytes BLOB NOT NULL
      )''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_tombstones(
        entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
        PRIMARY KEY(entity_type, entity_id)
      )''');
  });

  Future<void> attach(String workspace, String writer) => db.transaction(() async {
    final valid = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
    if (!valid.hasMatch(workspace) || !valid.hasMatch(writer)) {
      throw const FormatException('Invalid sync identity');
    }
    final existing = await _identity();
    if (existing != null) {
      if (existing.read<String>('workspace') != workspace ||
          existing.read<String>('writer') != writer) {
        throw StateError('Cannot change journal identity');
      }
      return;
    }
    await db.customStatement(
      'INSERT INTO sync_identity VALUES(1,?,?,0,0)', [workspace, writer],
    );
  });

  Future<void> cacheBlob(String hash, Uint8List bytes) async {
    await SyncBlob.decode(bytes,hash);
    await db.customStatement('INSERT OR IGNORE INTO sync_blobs VALUES(?,?)',[hash,bytes]);
  }

  Future<Uint8List?> blobBytes(String hash) async {
    SyncBlob.pathFor(hash);
    final row = await db.customSelect('SELECT bytes FROM sync_blobs WHERE hash=?',
      variables:[Variable<String>(hash)]).getSingleOrNull();
    return row?.read<Uint8List>('bytes');
  }

  Future<SyncBlob?> readBlob(String hash) async {
    final bytes = await blobBytes(hash);
    return bytes == null ? null : SyncBlob.decode(bytes,hash);
  }

  Future<(String,String)?> identity() async {
    final row = await _identity();
    return row == null ? null : (row.read<String>('workspace'),row.read<String>('writer'));
  }

  Future<QueryRow?> _identity() =>
      db.customSelect('SELECT * FROM sync_identity WHERE singleton=1').getSingleOrNull();

  Future<SyncEvent> append({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, Object?> payload,
    required bool permitted,
    required Future<void> Function(SyncEvent event) materialize,
  }) => db.transaction(() async {
    if (!permitted) throw StateError('Entity is not authorized for synchronization');
    final identity = await _identity();
    if (identity == null) throw StateError('Journal not attached');
    final event = SyncEvent(
      writerId: identity.read<String>('writer'),
      sequence: identity.read<int>('sequence') + 1,
      logicalClock: identity.read<int>('clock') + 1,
      timestamp: DateTime.now().toUtc(),
      entityType: entityType, entityId: entityId,
      operation: operation, payload: payload,
    );
    await _record(event, outgoing: true);
    await _project(event);
    await materialize(event);
    await db.customStatement('UPDATE sync_identity SET sequence=?,clock=? WHERE singleton=1',
      [event.sequence,event.logicalClock]);
    return event;
  });

  Future<void> _record(SyncEvent event, {required bool outgoing}) async {
    await db.customStatement(
      'INSERT INTO sync_events(writer,sequence,json,outgoing) VALUES(?,?,?,?)',
      [event.writerId,event.sequence,canonicalJson(event.toJson()),outgoing ? 1 : 0],
    );
  }

  /// Persist a deterministic per-property projection. Terminal tombstones
  /// prevent delayed updates from resurrecting an instance.
  Future<void> _project(SyncEvent event) async {
    if (!{'create','patch','delete','exportSucceeded'}.contains(event.operation)) {
      throw const FormatException('Operation requires domain-specific merge');
    }
    final keys = [event.entityType,event.entityId];
    final deleted = await db.customSelect(
      'SELECT 1 FROM sync_tombstones WHERE entity_type=? AND entity_id=?',
      variables: keys.map((s) => Variable<String>(s)).toList(),
    ).getSingleOrNull();
    if (event.operation == 'delete') {
      await db.customStatement(
        'INSERT OR IGNORE INTO sync_tombstones VALUES(?,?)',keys,
      );
      await db.customStatement(
        'DELETE FROM sync_field_versions WHERE entity_type=? AND entity_id=?',keys,
      );
      return;
    }
    if (deleted != null) return;
    final values = event.operation == 'exportSucceeded'
        ? <String,Object?>{'export:' + (event.payload['exportId'] as String):true}
        : event.payload;
    for (final entry in values.entries) {
      await db.customStatement('''
        INSERT INTO sync_field_versions(entity_type,entity_id,field,json,clock,writer,sequence)
        VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(entity_type,entity_id,field) DO UPDATE SET
          json=excluded.json,clock=excluded.clock,writer=excluded.writer,
          sequence=excluded.sequence
        WHERE (excluded.clock,excluded.writer,excluded.sequence) >
              (sync_field_versions.clock,sync_field_versions.writer,sync_field_versions.sequence)
        ''',[...keys,entry.key,canonicalJson(entry.value),
             event.logicalClock,event.writerId,event.sequence]);
    }
  }

  Future<Map<String,Object?>?> values(String type,String id) async {
    final variables = [Variable<String>(type),Variable<String>(id)];
    if (await db.customSelect(
      'SELECT 1 FROM sync_tombstones WHERE entity_type=? AND entity_id=?',
      variables:variables,
    ).getSingleOrNull() != null) return null;
    final rows = await db.customSelect(
      'SELECT field,json FROM sync_field_versions WHERE entity_type=? AND entity_id=? ORDER BY field',
      variables:variables,
    ).get();
    return {for (final row in rows) row.read<String>('field'):jsonDecode(row.read<String>('json'))};
  }

  Future<int> checkpoint(String writer) async {
    final row = await db.customSelect(
      'SELECT sequence FROM sync_checkpoints WHERE writer=?',
      variables:[Variable<String>(writer)],
    ).getSingleOrNull();
    return row?.read<int>('sequence') ?? 0;
  }

  /// Validated batch application is all-or-nothing. The callback reads the
  /// durable projection, not the incoming event payload, when materializing.
  Future<void> apply(EventBatch batch, {
    required bool Function(SyncEvent) permitted,
    required Future<void> Function(SyncEvent) materialize,
  }) => db.transaction(() async {
    final identity = await _identity();
    if (identity == null ||
        batch.workspaceId != identity.read<String>('workspace')) {
      throw const FormatException('Workspace mismatch');
    }
    if (batch.writerId == identity.read<String>('writer')) {
      throw const FormatException('Cannot import own writer namespace');
    }
    var cursor = await checkpoint(batch.writerId);
    var clock = identity.read<int>('clock');
    for (final event in batch.events) {
      if (!permitted(event)) throw StateError('Incoming event not authorized');
      if (event.sequence <= cursor) {
        final row = await db.customSelect(
          'SELECT json FROM sync_events WHERE writer=? AND sequence=?',
          variables:[Variable<String>(event.writerId),Variable<int>(event.sequence)],
        ).getSingleOrNull();
        if (row?.read<String>('json') != canonicalJson(event.toJson())) {
          throw const FormatException('Replay differs from stored event');
        }
        continue;
      }
      if (event.sequence != cursor + 1) {
        throw const FormatException('Missing writer sequence');
      }
      await _record(event,outgoing:false);
      await _project(event);
      await materialize(event);
      cursor = event.sequence;
      if (event.logicalClock > clock) clock = event.logicalClock;
    }
    await db.customStatement('''
      INSERT INTO sync_checkpoints(writer,sequence) VALUES(?,?)
      ON CONFLICT(writer) DO UPDATE SET sequence=excluded.sequence
      ''',[batch.writerId,cursor]);
    await db.customStatement('UPDATE sync_identity SET clock=? WHERE singleton=1',[clock]);
  });

  /// Persist exact immutable bytes before uploading. A failed transfer must
  /// retry the same range and bytes. Never reuse sequence numbers.
  Future<StagedBatch?> stage() => db.transaction(() async {
    final identity = await _identity();
    if (identity == null) throw StateError('Journal not attached');
    final existing = await db.customSelect(
      'SELECT * FROM sync_staged_batches ORDER BY first_sequence LIMIT 1',
    ).getSingleOrNull();
    if (existing != null) {
      return StagedBatch(existing.read<String>('path'),
        existing.read<Uint8List>('bytes'),existing.read<int>('last_sequence'));
    }
    final writer = identity.read<String>('writer');
    final rows = await db.customSelect(
      'SELECT json FROM sync_events WHERE writer=? AND outgoing=1 ORDER BY sequence LIMIT ?',
      variables:[Variable<String>(writer),const Variable<int>(maxEvents)],
    ).get();
    if (rows.isEmpty) return null;
    final events = rows.map((row) => SyncEvent.fromJson(
      (jsonDecode(row.read<String>('json')) as Map).cast<String,Object?>(),
    )).toList();
    // Reduce size, but do not drop a single oversized event or skip its sequence.
    EventBatch batch;
    Uint8List bytes;
    while (true) {
      batch = EventBatch(identity.read<String>('workspace'),writer,events);
      try {
        bytes = batch.encode();
        break;
      } on FormatException {
        if (events.length == 1) rethrow;
        events.removeLast();
      }
    }
    await db.customStatement('INSERT INTO sync_staged_batches VALUES(?,?,?,?)',
      [batch.path,batch.firstSequence,batch.lastSequence,bytes]);
    return StagedBatch(batch.path,bytes,batch.lastSequence);
  });

  /// The transport must already have verified exact remote bytes.
  Future<void> acknowledge(StagedBatch batch) => db.transaction(() async {
    final identity = await _identity();
    if (identity == null) throw StateError('Journal not attached');
    final row = await db.customSelect(
      'SELECT first_sequence,last_sequence,bytes FROM sync_staged_batches WHERE path=?',
      variables:[Variable<String>(batch.path)],
    ).getSingleOrNull();
    if (row == null) throw StateError('Unknown staged batch');
    final bytes = row.read<Uint8List>('bytes');
    if (batch.lastSequence != row.read<int>('last_sequence') ||
        bytes.length != batch.bytes.length ||
        List.generate(bytes.length,(i)=>bytes[i] == batch.bytes[i]).contains(false)) {
      throw StateError('Staged batch mismatch');
    }
    await db.customStatement(
      'UPDATE sync_events SET outgoing=0 WHERE writer=? AND sequence BETWEEN ? AND ?',
      [identity.read<String>('writer'),row.read<int>('first_sequence'),batch.lastSequence],
    );
    await db.customStatement('DELETE FROM sync_staged_batches WHERE path=?',[batch.path]);
  });
}

class StagedBatch {
  StagedBatch(this.path,Uint8List bytes,this.lastSequence) : bytes=Uint8List.fromList(bytes);
  final String path;
  final Uint8List bytes;
  final int lastSequence;
}
