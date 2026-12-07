import 'package:drift/native.dart';
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_persistence/sync_journal.dart';
import 'package:shard_sync/shard_sync.dart';
import 'package:test/test.dart';

void main() {
  test('transaction rollback, immutable retry, replay and checkpoint', () async {
    final first = ReaderDatabase(NativeDatabase.memory());
    final second = ReaderDatabase(NativeDatabase.memory());
    addTearDown(first.close);
    addTearDown(second.close);
    final a = SyncJournal(first);
    final b = SyncJournal(second);
    await a.initialize();
    await b.initialize();
    await a.attach('workspace','linux');
    await b.attach('workspace','second');
    Future<SyncEvent> append(bool value,{bool fail=false}) => a.append(
      entityType:'feedItemState',entityId:'article:1',operation:'patch',
      payload:{'read':value},permitted:true,
      materialize:(_) async {if(fail) throw StateError('rollback');},
    );
    await expectLater(append(true,fail:true),throwsStateError);
    expect((await append(true)).sequence,1);
    final staged=(await a.stage())!;
    expect((await a.stage())!.bytes,staged.bytes);
    final batch=await EventBatch.decode(staged.bytes,
      expectedWorkspace:'workspace',expectedPath:staged.path);
    await expectLater(b.apply(batch,permitted:(_)=>true,
      materialize:(_) async {throw StateError('rollback');}),throwsStateError);
    expect(await b.checkpoint('linux'),0);
    expect(await b.values('feedItemState','article:1'),isEmpty);
    await b.apply(batch,permitted:(_)=>true,materialize:(_) async {});
    expect(await b.values('feedItemState','article:1'),{'read':true});
    expect(await b.checkpoint('linux'),1);
    await b.apply(batch,permitted:(_)=>true,materialize:(_) async {});
    await a.acknowledge(staged);
    expect(await a.stage(),isNull);
    expect((await append(false)).sequence,2);
  });
}
