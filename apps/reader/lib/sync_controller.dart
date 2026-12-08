// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_persistence/public_sync_domain.dart';
import 'package:shard_persistence/sync_exchange.dart';
import 'package:shard_sync_webdav/shard_sync_webdav.dart';

enum SyncStatus { disconnected, ready, running, success, failed, suspended }

/// Foreground-only coordinator. The keyring is the only persistent connection
/// store. A disconnected installation retains its transaction journal.
class SyncController {
  SyncController(this.db, this.onStatus);
  final ReaderDatabase db;
  final void Function(SyncStatus) onStatus;
  final _secrets = const FlutterSecureStorage();
  PublicSyncDomain? domain;
  CancelToken? _token;
  Timer? _debounce;
  bool active = true;
  bool running = false;
  bool _disposed = false;
  bool _again = false;

  String get _secretKey => 'shard.webdav.' + domain!.workspace;
  bool get available => domain != null;

  void _report(SyncStatus status) {
    if (!_disposed) onStatus(status);
  }

  Future<void> initialize() async {
    try {
      final restored = await PublicSyncDomain.resume(db);
      if (_disposed) return;
      domain = restored;
      domain?.onDirty = schedule;
      _report(restored == null ? SyncStatus.disconnected :
        restored.suspended ? SyncStatus.suspended : SyncStatus.ready);
    } catch (_) {
      _report(SyncStatus.failed);
    }
  }

  void schedule() {
    if (!active || _disposed || domain == null || domain!.suspended) return;
    if (running) {
      _again = true;
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds:5), () {
      unawaited(run());
    });
  }

  void setActive(bool value) {
    active = value;
    if (!value) {
      _debounce?.cancel();
      _token?.cancel();
    }
  }

  void dispose() {
    _disposed = true;
    setActive(false);
    domain?.onDirty = null;
  }

  void _checkActive() {
    if (!active || _disposed) throw StateError('Sync cancelled');
  }

  /// Explicit enrollment only. The destination collection must already exist.
  /// The isolated probe verifies that conflicting bytes cannot overwrite an
  /// existing object before real user events are published.
  Future<void> configure({
    required Uri root,
    required String username,
    required String password,
    required bool create,
    required bool consent,
    required Set<String> approvedSourceIds,
  }) async {
    if (!consent || running || !active) throw StateError('Enrollment not permitted');
    if (domain?.suspended == true) throw StateError('Workspace suspended');
    if (domain == null && !create) {
      if ((await db.getSubscriptions()).isNotEmpty ||
          await db.customSelect('SELECT 1 FROM feed_entries LIMIT 1').getSingleOrNull() != null ||
          await db.customSelect('SELECT 1 FROM folders LIMIT 1').getSingleOrNull() != null) {
        throw StateError('Joining requires an empty installation');
      }
    }
    running = true;
    _report(SyncStatus.running);
    final token = CancelToken();
    _token = token;
    WebDavStorage? storage;
    final deadline = Timer(const Duration(seconds:90), token.cancel);
    try {
      storage = WebDavStorage(root:root,username:username,password:password,
        cancellation:token);
      await storage.connect();
      _checkActive();
      String workspace;
      var protocolMode = PublicSyncDomain.mode;
      if (domain == null && create) {
        if ((await storage.list('')).isNotEmpty) {
          throw StateError('Create requires an empty collection');
        }
        workspace = PublicSyncDomain.randomId();
        await _probe(storage);
        _checkActive();
        await storage.putIfAbsent('workspace.json',Uint8List.fromList(utf8.encode(jsonEncode({
          'workspaceId':workspace,'protocolVersion':1,'codecVersion':1,
          'encryptionMode':'none','domain':PublicSyncDomain.mode,
        }))));
        await storage.ensureCollection('events');
      } else {
        final bytes = await storage.download('workspace.json');
        if (bytes.length > 65536) throw const FormatException('Manifest too large');
        final manifest = jsonDecode(utf8.decode(bytes));
        if (manifest is! Map ||
            manifest['protocolVersion'] != 1 || manifest['codecVersion'] != 1 ||
            manifest['encryptionMode'] != 'none' ||
            !PublicSyncDomain.supportsMode(manifest['domain']) ||
            manifest['workspaceId'] is! String) {
          throw const FormatException('Incompatible workspace');
        }
        workspace = manifest['workspaceId'] as String;
        protocolMode = manifest['domain'] as String;
        if (domain != null && (domain!.workspace != workspace || domain!.protocolMode != protocolMode)) {
          throw StateError('Installation belongs to another workspace');
        }
        await _probe(storage);
        await storage.ensureCollection('events');
      }
      _checkActive();
      if (domain == null) {
        domain = await PublicSyncDomain.attach(db,workspace,
          joining:!create,approvedSourceIds:create ? approvedSourceIds : {},protocolMode:protocolMode);
      }
      domain!.onDirty = schedule;
      _checkActive();
      await _secrets.write(key:_secretKey,value:jsonEncode({
        'root':root.toString(),'username':username,'password':password,
      }));
      _report(SyncStatus.ready);
    } catch (_) {
      _report(SyncStatus.failed);
      rethrow;
    } finally {
      deadline.cancel();
      storage?.close();
      _token = null;
      running = false;
    }
    await run();
  }

  Future<void> _probe(WebDavStorage storage) async {
    final path = 'probes/' + PublicSyncDomain.randomId() + '.bin';
    final first = Uint8List.fromList([83,72,65,82,68,1]);
    final second = Uint8List.fromList([83,72,65,82,68,2]);
    await storage.putIfAbsent(path,first);
    var conflict = false;
    try {
      await storage.putIfAbsent(path,second);
    } on WebDavCollision {
      conflict = true;
    }
    if (!conflict || base64Encode(await storage.download(path)) != base64Encode(first)) {
      throw StateError('Server failed immutable-write probe');
    }
  }

  Future<void> authorize(String sourceId) async {
    final current = domain;
    if (current == null || current.suspended) throw StateError('No eligible workspace');
    await current.authorizeSource(sourceId);
    schedule();
  }

  Future<void> disconnect() async {
    _debounce?.cancel();
    _token?.cancel();
    if (domain != null) await _secrets.delete(key:_secretKey);
    _report(SyncStatus.disconnected);
  }

  Future<void> suspend() async {
    _debounce?.cancel();
    _token?.cancel();
    await domain?.suspend();
    _report(SyncStatus.suspended);
  }

  Future<void> run() async {
    final current = domain;
    if (_disposed || !active || current == null) return;
    if (current.suspended) {
      _report(SyncStatus.suspended);
      return;
    }
    if (running) {
      _again = true;
      return;
    }
    _debounce?.cancel();
    running = true;
    _again = false;
    final token = CancelToken();
    _token = token;
    WebDavStorage? storage;
    final deadline = Timer(const Duration(seconds:30), token.cancel);
    try {
      final raw = await _secrets.read(key:_secretKey);
      _checkActive();
      if (raw == null) {
        _report(SyncStatus.disconnected);
        return;
      }
      final config = jsonDecode(raw) as Map<String,dynamic>;
      storage = WebDavStorage(root:Uri.parse(config['root'] as String),
        username:config['username'] as String,password:config['password'] as String,
        cancellation:token);
      _report(SyncStatus.running);
      final exchange = SyncExchange(journal:current.journal,storage:storage,
        workspace:current.workspace,writer:current.writer,permitted:current.permitted,
        materialize:current.materialize,requiredDomain:current.protocolMode,
        active:()=>active && !_disposed && !token.isCancelled && !current.suspended);
      await exchange.run();
      _report(SyncStatus.success);
    } catch (_) {
      if (active && !_disposed) _report(SyncStatus.failed);
    } finally {
      deadline.cancel();
      storage?.close();
      _token = null;
      running = false;
      if (_again) schedule();
    }
  }
}
