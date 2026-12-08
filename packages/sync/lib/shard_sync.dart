// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const maxEvents = 200;
const maxBatchBytes = 1024 * 1024;
final _identifier = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
const _entities = {
  'subscription', 'folder', 'folderSubscription', 'feedItem',
  'feedItemSource', 'feedItemState', 'exportRecord', 'setting', 'template',
  'content', 'transcript', 'articleCanonical',
};
const _operations = {
  'create', 'patch', 'delete', 'link', 'unlink', 'exportSucceeded', 'alias',
};

Object? _canonical(Object? value) {
  if (value == null || value is String || value is bool || value is int) {
    return value;
  }
  if (value is List) return value.map(_canonical).toList();
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  throw const FormatException('Unsupported wire value');
}

String canonicalJson(Object? value) => jsonEncode(_canonical(value));

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected JSON object');
  }
  return value;
}

String _string(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty || value.length > 4096) {
    throw FormatException('Invalid ' + key);
  }
  return value;
}

int _integer(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int || value < 1 || value > 9007199254740991) {
    throw FormatException('Invalid ' + key);
  }
  return value;
}

class VersionStamp implements Comparable<VersionStamp> {
  const VersionStamp(this.logicalClock, this.writerId, this.sequence);
  final int logicalClock;
  final String writerId;
  final int sequence;

  @override
  int compareTo(VersionStamp other) {
    final clock = logicalClock.compareTo(other.logicalClock);
    if (clock != 0) return clock;
    final writer = writerId.compareTo(other.writerId);
    return writer == 0 ? sequence.compareTo(other.sequence) : writer;
  }
}

class SyncEvent {
  SyncEvent({
    required this.writerId,
    required this.sequence,
    required this.logicalClock,
    required this.timestamp,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required Map<String, Object?> payload,
  }) : payload = Map.unmodifiable(_object(_canonical(payload))) {
    if (!_identifier.hasMatch(writerId) || sequence < 1 || logicalClock < 1 ||
        sequence > 9007199254740991 || logicalClock > 9007199254740991 ||
        !_entities.contains(entityType) || !_operations.contains(operation) ||
        entityId.isEmpty || entityId.length > 4096) {
      throw const FormatException('Invalid event');
    }
    if (entityType == 'feedItemState' && operation == 'patch' &&
        this.payload.entries.any((e) =>
          !{'read', 'saved'}.contains(e.key) || e.value is! bool)) {
      throw const FormatException('Invalid item state payload');
    }
    if (operation == 'exportSucceeded' &&
        (this.payload['exportId'] is! String || this.payload.length != 1)) {
      throw const FormatException('Invalid export success payload');
    }
  }

  final String writerId;
  final int sequence;
  final int logicalClock;
  final DateTime timestamp;
  final String entityType;
  final String entityId;
  final String operation;
  final Map<String, Object?> payload;

  String get eventId => writerId + ':' + sequence.toString();
  VersionStamp get version => VersionStamp(logicalClock, writerId, sequence);

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'eventId': eventId,
    'deviceId': writerId,
    'sequence': sequence,
    'logicalClock': logicalClock,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'entityType': entityType,
    'entityId': entityId,
    'operation': operation,
    'payload': payload,
  };

  factory SyncEvent.fromJson(Map<String, Object?> json) {
    if (json['schemaVersion'] != 1) {
      throw const FormatException('Unsupported event version');
    }
    final timestamp = DateTime.tryParse(_string(json, 'timestamp'));
    if (timestamp == null || !timestamp.isUtc) {
      throw const FormatException('Timestamp must be UTC');
    }
    final event = SyncEvent(
      writerId: _string(json, 'deviceId'),
      sequence: _integer(json, 'sequence'),
      logicalClock: _integer(json, 'logicalClock'),
      timestamp: timestamp,
      entityType: _string(json, 'entityType'),
      entityId: _string(json, 'entityId'),
      operation: _string(json, 'operation'),
      payload: _object(json['payload']),
    );
    if (json['eventId'] != event.eventId) {
      throw const FormatException('Event identity mismatch');
    }
    return event;
  }
}

class EventBatch {
  EventBatch(this.workspaceId, this.writerId, Iterable<SyncEvent> entries)
      : events = List.unmodifiable(entries) {
    if (!_identifier.hasMatch(workspaceId) || !_identifier.hasMatch(writerId) ||
        events.isEmpty || events.length > maxEvents) {
      throw const FormatException('Invalid batch');
    }
    for (var i = 0; i < events.length; i++) {
      if (events[i].writerId != writerId ||
          events[i].sequence != events.first.sequence + i) {
        throw const FormatException('Non-contiguous batch');
      }
    }
  }

  final String workspaceId;
  final String writerId;
  final List<SyncEvent> events;

  int get firstSequence => events.first.sequence;
  int get lastSequence => events.last.sequence;

  String get path => 'events/' + writerId + '/' +
      firstSequence.toString().padLeft(16, '0') + '-' +
      lastSequence.toString().padLeft(16, '0') + '.json.gz';

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'workspaceId': workspaceId,
    'writerId': writerId,
    'firstSequence': firstSequence,
    'lastSequence': lastSequence,
    'events': events.map((e) => e.toJson()).toList(),
  };

  Uint8List encode() {
    final bytes = utf8.encode(canonicalJson(toJson()));
    if (bytes.length > maxBatchBytes) {
      throw const FormatException('Batch too large');
    }
    final compressed = gzip.encode(bytes);
    if (compressed.length > maxBatchBytes) {
      throw const FormatException('Compressed batch too large');
    }
    return Uint8List.fromList(compressed);
  }

  static Future<EventBatch> decode(Uint8List bytes, {
    required String expectedWorkspace,
    required String expectedPath,
  }) async {
    if (bytes.length > maxBatchBytes) {
      throw const FormatException('Compressed batch too large');
    }
    // Bound the uncompressed stream; do not use unbounded gzip.decode.
    final result = BytesBuilder(copy: false);
    final input = Stream<List<int>>.fromIterable([
      for (var offset = 0; offset < bytes.length; offset += 4096)
        bytes.sublist(offset, offset + 4096 > bytes.length ? bytes.length : offset + 4096),
    ]);
    await for (final part in gzip.decoder.bind(input)) {
      if (result.length + part.length > maxBatchBytes) {
        throw const FormatException('Expanded batch too large');
      }
      result.add(part);
    }
    final json = _object(jsonDecode(utf8.decode(result.takeBytes())));
    if (json['schemaVersion'] != 1 || json['workspaceId'] != expectedWorkspace ||
        json['events'] is! List) {
      throw const FormatException('Invalid batch envelope');
    }
    final events = (json['events'] as List).map((e) => SyncEvent.fromJson(_object(e)));
    final batch = EventBatch(expectedWorkspace, _string(json, 'writerId'), events);
    if (batch.firstSequence != json['firstSequence'] ||
        batch.lastSequence != json['lastSequence'] || batch.path != expectedPath) {
      throw const FormatException('Batch namespace/range mismatch');
    }
    return batch;
  }
}

/// Reference projection for deterministic merge tests, not the durable
/// application database. A production adapter must transact with its outbox,
/// privacy classification, aliases, and checkpoints.
class MergeProjection {
  final _seen = <String, String>{};
  final _fields = <String, Map<String, (VersionStamp, Object?)>>{};
  final _deleted = <String>{};
  final _exports = <String, Set<String>>{};
  int logicalClock = 0;

  String _key(SyncEvent e) => e.entityType + '\u0000' + e.entityId;

  void apply(SyncEvent event) {
    final bytes = canonicalJson(event.toJson());
    final old = _seen[event.eventId];
    if (old != null) {
      if (old != bytes) throw const FormatException('Writer identity collision');
      return;
    }
    // Reject unsupported semantic operations rather than silently losing data.
    if (!{'create', 'patch', 'delete', 'exportSucceeded'}.contains(event.operation)) {
      throw const FormatException('Operation requires domain adapter');
    }
    _seen[event.eventId] = bytes;
    if (event.logicalClock > logicalClock) logicalClock = event.logicalClock;
    final key = _key(event);
    if (event.operation == 'delete') {
      _deleted.add(key);
      _fields.remove(key);
      _exports.remove(key);
      return;
    }
    if (_deleted.contains(key)) return;
    if (event.operation == 'exportSucceeded') {
      _exports.putIfAbsent(key, () => <String>{}).add(event.payload['exportId'] as String);
      return;
    }
    final fields = _fields.putIfAbsent(key, () => {});
    for (final entry in event.payload.entries) {
      final current = fields[entry.key];
      if (current == null || event.version.compareTo(current.$1) > 0) {
        fields[entry.key] = (event.version, entry.value);
      }
    }
  }

  Map<String, Object?> snapshot() => {
    'fields': {for (final entry in _fields.entries)
      entry.key: {for (final field in entry.value.entries) field.key: field.value.$2}},
    'tombstones': _deleted.toList()..sort(),
    'exports': {for (final entry in _exports.entries)
      entry.key: entry.value.toList()..sort()},
  };
}

class RemoteObject {
  const RemoteObject(this.path, {required this.collection, this.etag});
  final String path;
  final bool collection;
  final String? etag;
}

abstract interface class SyncStorage {
  Future<void> connect();
  Future<List<RemoteObject>> list(String prefix);
  Future<Uint8List> download(String path);
  Future<void> putIfAbsent(String path, Uint8List bytes);
  Future<RemoteObject?> stat(String path);
}


/// Content-addressed UTF-8 text. The hash covers canonical, uncompressed JSON;
/// different valid GZIP encodings of the same content have the same identity.
class SyncBlob {
  SyncBlob(this.text) {
    if (canonicalBytes.length > maxExpandedBytes) {
      throw const FormatException('Blob too large');
    }
  }

  static const maxExpandedBytes = 4 * 1024 * 1024;
  final String text;
  List<int> get canonicalBytes => utf8.encode(canonicalJson({
    'schemaVersion':1,'text':text,
  }));
  String get hash => sha256.convert(canonicalBytes).toString();

  static String pathFor(String hash) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid blob hash');
    }
    return 'blobs/' + hash.substring(0,2) + '/' + hash + '.json.gz';
  }

  Uint8List encode() {
    final bytes = gzip.encode(canonicalBytes);
    if (bytes.length > maxBatchBytes) {
      throw const FormatException('Compressed blob too large');
    }
    return Uint8List.fromList(bytes);
  }

  static Future<SyncBlob> decode(Uint8List bytes,String expectedHash) async {
    pathFor(expectedHash);
    if (bytes.length > maxBatchBytes) throw const FormatException('Compressed blob too large');
    final result = BytesBuilder(copy:false);
    final input = Stream<List<int>>.fromIterable([
      for (var offset=0;offset<bytes.length;offset+=4096)
        bytes.sublist(offset,offset+4096>bytes.length?bytes.length:offset+4096),
    ]);
    await for (final part in gzip.decoder.bind(input)) {
      if (result.length+part.length>maxExpandedBytes) {
        throw const FormatException('Expanded blob too large');
      }
      result.add(part);
    }
    final raw = result.takeBytes();
    if (sha256.convert(raw).toString()!=expectedHash) {
      throw const FormatException('Blob hash mismatch');
    }
    final value = _object(jsonDecode(utf8.decode(raw)));
    if (value.length!=2 || value['schemaVersion']!=1 || value['text'] is! String) {
      throw const FormatException('Unsupported blob');
    }
    final blob = SyncBlob(value['text'] as String);
    if (blob.hash!=expectedHash) throw const FormatException('Noncanonical blob');
    return blob;
  }
}
