import 'package:drift/native.dart';
import 'package:shard_core/shard_core.dart' show FeedPage,FeedItem,SourceType,ContentKind,stableArticleId;
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_persistence/public_sync_domain.dart';
import 'package:shard_persistence/sync_exchange.dart';
import 'package:test/test.dart';

import 'sync_exchange_test.dart' show MemoryStorage;

void main() {
  test('public domain syncs subscriptions and state; deletion is terminal', () async {
    final a = ReaderDatabase(NativeDatabase.memory());
    final b = ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    final url = Uri.parse('https://public.test/rss');
    final itemUrl = Uri.parse('https://public.test/item');
    final id = stableArticleId(url,'1',itemUrl);
    final date = DateTime.utc(2026,12,8);
    final page = FeedPage(title:'Public fixture',sourceType:SourceType.rss,
      items:[FeedItem(id:id,externalId:'1',title:'Fixture',kind:ContentKind.article,
        fetchedAt:date,url:itemUrl,feedContent:'<p>Public fixture body</p>')]);
    await a.storePage(url,page);
    final da = await PublicSyncDomain.attach(a,'fixture',
      joining:false,approvedSourceIds:{url.toString()});
    final db = await PublicSyncDomain.attach(b,'fixture',
      joining:true,approvedSourceIds:{});
    final storage = MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d) => SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    await a.setRead(id,true);
    await a.storeArticle(id,'# Authorized body','Authorized body',null);
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.getSubscriptions()).single.url,url.toString());
    expect((await b.watchEntries().first).single.feedContent,contains('Public fixture body'));
    expect((await b.getArticle(id))?.plainText,'Authorized body');
    // Independently fetching the same article preserves the synced state.
    await b.storePage(url,page);
    expect((await b.watchStates().first).single.isRead,isTrue);
    await b.setSaved(id,true);
    await exchange(db).run();
    await exchange(da).run();
    expect((await a.watchStates().first).single.saved,isTrue);
    await a.renameSubscription(url.toString(),'Renamed');
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.getSubscriptions()).single.name,'Renamed');
    await a.removeSubscription(url.toString(),keepItems:true);
    await exchange(da).run();
    await exchange(db).run();
    expect(await b.getSubscriptions(),isEmpty);
    expect((await b.watchStates().first).single.saved,isTrue);
  });

  test('query URLs and unapproved sources never enter the outbox', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final url = Uri.parse('https://public.test/rss?token=fixture');
    final id = stableArticleId(url,'1',null);
    await db.storePage(url,FeedPage(title:'Fixture',sourceType:SourceType.rss,
      items:[FeedItem(id:id,externalId:'1',title:'Fixture',kind:ContentKind.article,
        fetchedAt:DateTime.utc(2026,12,8))]));
    final domain = await PublicSyncDomain.attach(db,'fixture',
      joining:false,approvedSourceIds:{});
    await expectLater(domain.authorizeSource(url.toString()),throwsStateError);
    await db.setRead(id,true);
    expect(await domain.journal.stage(),isNull);
  });
}
