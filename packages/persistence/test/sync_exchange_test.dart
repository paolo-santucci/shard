import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_persistence/sync_journal.dart';
import 'package:shard_persistence/sync_exchange.dart';
import 'package:shard_sync/shard_sync.dart';
import 'package:test/test.dart';

class MemoryStorage implements SyncStorage {
  final files = <String, Uint8List>{
    'workspace.json': Uint8List.fromList(utf8.encode(jsonEncode({
      'workspaceId':'fixture', 'protocolVersion':1, 'codecVersion':1,
      'encryptionMode':'none',
    }))),
  };
  bool failAfterWrite = false;
  @override
  Future<void> connect() async {}
  @override
  Future<Uint8List> download(String path) async => Uint8List.fromList(files[path]!);
  @override
  Future<List<RemoteObject>> list(String prefix) async {
    final children = <String,bool>{};
    for (final path in files.keys.where((p) => p.startsWith(prefix + '/'))) {
      final rest = path.substring(prefix.length + 1);
      final segments = rest.split('/');
      children[prefix + '/' + segments.first] = segments.length > 1;
    }
    return children.entries.map((e) => RemoteObject(e.key, collection:e.value)).toList();
  }
  @override
  Future<void> putIfAbsent(String path, Uint8List bytes) async {
    final old = files[path];
    if (old != null && base64Encode(old) != base64Encode(bytes)) {
      throw StateError('Collision');
    }
    files.putIfAbsent(path, () => Uint8List.fromList(bytes));
    if (failAfterWrite) {
      failAfterWrite = false;
      throw StateError('Ambiguous timeout');
    }
  }
  @override
  Future<RemoteObject?> stat(String path) async =>
      files.containsKey(path) ? RemoteObject(path, collection:false) : null;
}

void main() {
  test('two durable writers exchange conflicting fields and retry immutable upload', () async {
    final db1 = ReaderDatabase(NativeDatabase.memory());
    final db2 = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db1.close);
    addTearDown(db2.close);
    final a = SyncJournal(db1);
    final b = SyncJournal(db2);
    await a.initialize();
    await b.initialize();
    await a.attach('fixture','first');
    await b.attach('fixture','second');
    final storage = MemoryStorage();
    SyncExchange exchange(SyncJournal j,String writer) => SyncExchange(
      journal:j, storage:storage, workspace:'fixture', writer:writer,
      permitted:(e)=>e.entityId=='article:fixture',
      materialize:(_) async {}, active:()=>true,
    );
    Future<void> append(SyncJournal j,Map<String,Object?> payload) async {
      await j.append(entityType:'feedItemState',entityId:'article:fixture',
        operation:'patch',payload:payload,permitted:true,materialize:(_) async {});
    }
    await append(a,{'read':true});
    await append(b,{'saved':true});
    storage.failAfterWrite=true;
    await expectLater(exchange(a,'first').run(),throwsStateError);
    expect(await a.stage(),isNotNull);
    await exchange(a,'first').run();
    await exchange(b,'second').run();
    await exchange(a,'first').run();
    expect(await a.values('feedItemState','article:fixture'),{'read':true,'saved':true});
    expect(await b.values('feedItemState','article:fixture'),{'read':true,'saved':true});
    expect(await a.stage(),isNull);
    expect(await b.stage(),isNull);
    expect((await exchange(b,'second').run()).downloaded,0);
  });
  test('referenced blob is published before batch and verified on pull', () async {
    final a = ReaderDatabase(NativeDatabase.memory());
    final b = ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    final ja=SyncJournal(a);
    final jb=SyncJournal(b);
    await ja.initialize();
    await jb.initialize();
    await ja.attach('fixture','first');
    await jb.attach('fixture','second');
    final blob=SyncBlob('Authorized fixture body');
    await ja.cacheBlob(blob.hash,blob.encode());
    await ja.append(entityType:'content',entityId:'article:fixture:feed',
      operation:'patch',payload:{'blobHash':blob.hash},permitted:true,
      materialize:(_) async {});
    final remote=MemoryStorage();
    SyncExchange exchange(SyncJournal j,String writer)=>SyncExchange(
      journal:j,storage:remote,workspace:'fixture',writer:writer,
      permitted:(_)=>true,active:()=>true,materialize:(_) async {
        expect((await j.readBlob(blob.hash))?.text,blob.text);
      });
    await exchange(ja,'first').run();
    expect(remote.files.containsKey(SyncBlob.pathFor(blob.hash)),isTrue);
    await exchange(jb,'second').run();
    expect((await jb.readBlob(blob.hash))?.text,blob.text);
  });
}
