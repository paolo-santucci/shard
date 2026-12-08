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

  test('V3 shares explicitly approved folders and safe settings, not private memberships', () async {
    final a = ReaderDatabase(NativeDatabase.memory());
    final b = ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    final public = Uri.parse('https://public.test/rss');
    final private = Uri.parse('https://private.test/rss?token=fixture');
    await a.storePage(public,FeedPage(title:'Public',sourceType:SourceType.rss,items:[]));
    await a.storePage(private,FeedPage(title:'Private',sourceType:SourceType.rss,items:[]));
    final folder = await a.createFolder('News');
    final local = await a.createFolder('Private folder');
    await a.setFolders(public.toString(),{folder});
    await a.setFolders(private.toString(),{local});
    final da = await PublicSyncDomain.attach(a,'fixture',joining:false,approvedSourceIds:{public.toString()});
    final db = await PublicSyncDomain.attach(b,'fixture',joining:true,approvedSourceIds:{});
    final storage = MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d) => SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    await expectLater(da.authorizeFolder(local),throwsStateError);
    await da.authorizeFolder(folder);
    await a.setSetting('retention_days','123');
    await a.setSetting('vault_path','/secret/local');
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.watchFolders().first).single.name,'News');
    expect((await b.watchFolderMemberships().first).single.subscriptionId,public.toString());
    expect(await b.getSetting('retention_days'),'123');
    expect(await b.getSetting('vault_path'),isNull);
    await b.renameFolder(folder,'Updated');
    await b.setFolders(public.toString(),{});
    await exchange(db).run();
    await exchange(da).run();
    expect((await a.watchFolders().first).firstWhere((f)=>f.id==folder).name,'Updated');
    expect((await a.watchFolderMemberships().first).any((m)=>m.subscriptionId==public.toString()),isFalse);
    await b.removeFolder(folder);
    await exchange(db).run();
    await exchange(da).run();
    expect((await a.watchFolders().first).single.id,local);
    expect((await a.getSubscriptions()).length,2);
  });

  test('V2 workspace does not gain organization permissions', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final folder = await db.createFolder('Local');
    final domain = await PublicSyncDomain.attach(db,'fixture',joining:false,
      approvedSourceIds:{},protocolMode:PublicSyncDomain.contentMode);
    expect(domain.includesContent,isTrue);
    expect(domain.includesOrganization,isFalse);
    await expectLater(domain.authorizeFolder(folder),throwsStateError);
    await db.setSetting('retention_days','100');
    expect(await domain.journal.stage(),isNull);
  });

  test('V4 portable templates converge without publishing local overrides', () async {
    final a=ReaderDatabase(NativeDatabase.memory());
    final b=ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    const first='{{frontmatter}}\n# {{title}}\n{{content}}\n{{notes}}';
    const second='{{frontmatter}}\n## Articolo\n{{content}}\n{{notes}}';
    const custom='{{frontmatter}}\n{{content}}\nlocal private text';
    final da=await PublicSyncDomain.attach(a,'fixture',joining:false,approvedSourceIds:{});
    final db=await PublicSyncDomain.attach(b,'fixture',joining:true,approvedSourceIds:{});
    final storage=MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d)=>SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    await a.setSetting('template:rss',custom);
    expect(await da.journal.stage(),isNull);
    await expectLater(da.publishTemplate('rss',custom),throwsFormatException);
    await da.publishTemplate('rss',first);
    await exchange(da).run();
    await exchange(db).run();
    expect(await PublicSyncDomain.effectiveTemplate(b,'rss'),first);
    await b.setSetting('template:rss',custom);
    await b.setSetting('template_override:rss','true');
    await da.publishTemplate('rss',second);
    await exchange(da).run();
    await exchange(db).run();
    expect(await b.getSetting('shared_template:rss'),second);
    expect(await PublicSyncDomain.effectiveTemplate(b,'rss'),custom);
    expect(await db.journal.stage(),isNull);
    await b.setSetting('template_override:rss','false');
    expect(await PublicSyncDomain.effectiveTemplate(b,'rss'),second);
  });

  test('V3 workspaces cannot publish templates', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final domain=await PublicSyncDomain.attach(db,'fixture',joining:false,
      approvedSourceIds:{},protocolMode:PublicSyncDomain.organizationMode);
    expect(domain.includesOrganization,isTrue);
    expect(domain.includesTemplates,isFalse);
    await expectLater(domain.publishTemplate('rss','{{frontmatter}}\n{{content}}'),throwsFormatException);
    expect(await domain.journal.stage(),isNull);
  });

  test('V5 shares authorized YouTube channels and video state but not content', () async {
    final a=ReaderDatabase(NativeDatabase.memory());
    final b=ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    final source=Uri.https('www.youtube.com','/feeds/videos.xml',{'channel_id':'UC1234567890123456789012'});
    final video=Uri.https('www.youtube.com','/watch',{'v':'abcdefghijk'});
    const id='youtube:abcdefghijk';
    final date=DateTime.utc(2026,12,8);
    await a.storePage(source,FeedPage(title:'Public channel',sourceType:SourceType.youtube,items:[
      FeedItem(id:id,externalId:id,title:'Fixture video',kind:ContentKind.video,
        fetchedAt:date,url:video,feedContent:'Description must stay local'),
    ]));
    final da=await PublicSyncDomain.attach(a,'fixture',joining:false,approvedSourceIds:{source.toString()});
    final db=await PublicSyncDomain.attach(b,'fixture',joining:true,approvedSourceIds:{});
    final storage=MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d)=>SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    await a.setRead(id,true);
    await a.setSetting('playback:'+id,'42');
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.getSubscriptions()).single.sourceType,'youtube');
    final entry=(await b.watchEntries().first).single;
    expect(entry.id,id);
    expect(entry.kind,'video');
    expect(entry.url,video.toString());
    expect(entry.feedContent,isEmpty);
    expect((await b.watchStates().first).single.isRead,isTrue);
    expect(await b.getSetting('playback:'+id),isNull);
    await b.setSaved(id,true);
    await exchange(db).run();
    await exchange(da).run();
    expect((await a.watchStates().first).single.saved,isTrue);
    expect((await da.journal.values('content',id+':feed')),isEmpty);
    expect((await da.journal.values('content',id+':article')),isEmpty);
  });

  test('V5 URL allowlist and legacy V4 consent remain strict', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final source=Uri.https('www.youtube.com','/feeds/videos.xml',{'channel_id':'UC1234567890123456789012'});
    final bad=Uri.parse(source.toString()+'&token=fixture');
    for(final uri in [source,bad]) {
      await db.storePage(uri,FeedPage(title:'Fixture',sourceType:SourceType.youtube,items:[]));
    }
    final domain=await PublicSyncDomain.attach(db,'fixture',joining:false,approvedSourceIds:{},
      protocolMode:PublicSyncDomain.templateMode);
    expect(domain.includesVideo,isFalse);
    await expectLater(domain.authorizeSource(source.toString()),throwsStateError);
    final sources=await db.getSubscriptions();
    expect(PublicSyncDomain.eligibleSource(sources.firstWhere((s)=>s.url==bad.toString())),isFalse);
    expect(await domain.journal.stage(),isNull);
  });

  test('V6 canonical proof converges in both acquisition orders and revisions invalidate it', () async {
    final a=ReaderDatabase(NativeDatabase.memory());
    final b=ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    final source=Uri.parse('https://public.test/rss');
    final canonical=Uri.parse('https://public.test/article');
    final alias=Uri.parse('https://public.test/alternate');
    final c=stableArticleId(source,'',canonical);
    final x=stableArticleId(source,'',alias);
    final date=DateTime.utc(2026,12,8);
    await a.storePage(source,FeedPage(title:'Public',sourceType:SourceType.rss,items:[
      for(final url in [canonical,alias])
        FeedItem(id:stableArticleId(source,'',url),externalId:url.path,title:url.path,
          kind:ContentKind.article,fetchedAt:date,url:url),
    ]));
    final da=await PublicSyncDomain.attach(a,'fixture',joining:false,approvedSourceIds:{source.toString()});
    final db=await PublicSyncDomain.attach(b,'fixture',joining:true,approvedSourceIds:{});
    final storage=MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d)=>SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    final body='Independent public text. '*20;
    const FeedWindowQuery query=(sourceId:null,folderId:null,sourceType:null,filter:'all',
      search:'',hiddenShorts:'[]',limit:100,after:null);
    await a.storeArticle(x,body,body,canonical);
    expect((await a.watchFeedWindow(query).first).rows,hasLength(2));
    await a.storeArticle(c,body,body,canonical);
    expect((await a.watchFeedWindow(query).first).rows.single.entry.id,c);
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.watchFeedWindow(query).first).rows.single.entry.id,c);
    expect(await b.watchEntries().first,hasLength(2));
    await b.setSaved(x,true);
    await exchange(db).run();
    await exchange(da).run();
    expect((await a.watchEntryView(c).first)?.state.saved,isTrue);
    expect((await a.watchStates().first).every((state)=>state.saved),isTrue);
    // A changed root hash invalidates old alias evidence on both devices.
    await a.storeArticle(c,body+'Revised.',body+'Revised.',canonical);
    expect((await a.watchFeedWindow(query).first).rows,hasLength(2));
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.watchFeedWindow(query).first).rows,hasLength(2));
    // Reverify the alias independently against the revised root.
    await a.storeArticle(x,body+'Revised.',body+'Revised.',canonical);
    await exchange(da).run();
    await exchange(db).run();
    expect((await b.watchFeedWindow(query).first).rows.single.entry.id,c);
    // Adding an unapproved local association must hide equivalence locally.
    final private=Uri.parse('https://public.test/private?token=fixture');
    await b.storePage(private,FeedPage(title:'Local only',sourceType:SourceType.rss,
      items:[FeedItem(id:x,externalId:'x',title:'Local',kind:ContentKind.article,
        fetchedAt:date,url:alias)]));
    expect((await b.watchFeedWindow(query).first).rows,hasLength(2));
  });

  test('V6 concurrent delete and save recover saved orphan, including reversed writer delivery', () async {
    final a=ReaderDatabase(NativeDatabase.memory());
    final b=ReaderDatabase(NativeDatabase.memory());
    final c=ReaderDatabase(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    addTearDown(c.close);
    final source=Uri.parse('https://public.test/rss');
    final url=Uri.parse('https://public.test/article');
    final id=stableArticleId(source,'1',url);
    final date=DateTime.utc(2026,12,8);
    await a.storePage(source,FeedPage(title:'Public',sourceType:SourceType.rss,items:[
      FeedItem(id:id,externalId:'1',title:'Fixture',kind:ContentKind.article,
        fetchedAt:date,url:url,feedContent:'Recoverable public content'),
    ]));
    final da=await PublicSyncDomain.attach(a,'fixture',joining:false,approvedSourceIds:{source.toString()});
    final db=await PublicSyncDomain.attach(b,'fixture',joining:true,approvedSourceIds:{});
    final dc=await PublicSyncDomain.attach(c,'fixture',joining:true,approvedSourceIds:{});
    final remote=MemoryStorage();
    SyncExchange exchange(PublicSyncDomain d,MemoryStorage storage)=>SyncExchange(
      journal:d.journal,storage:storage,workspace:d.workspace,writer:d.writer,
      permitted:d.permitted,materialize:d.materialize,active:()=>true);
    await exchange(da,remote).run();
    await exchange(db,remote).run();
    await b.removeSubscription(source.toString(),keepItems:false);
    expect(await b.watchEntries().first,isEmpty);
    await a.setSaved(id,true);
    await exchange(da,remote).run();
    await exchange(db,remote).run();
    expect(await b.getSubscriptions(),isEmpty);
    expect((await b.watchEntries().first).single.id,id);
    expect((await b.watchStates().first).single.saved,isTrue);
    await exchange(da,remote).run();
    expect(await a.getSubscriptions(),isEmpty);
    expect((await a.watchStates().first).single.saved,isTrue);
    final reversed=MemoryStorage();
    reversed.files..clear()..addEntries(remote.files.entries.toList().reversed);
    // Writer B's tombstone is listed before writer A's create and save.
    await exchange(dc,reversed).run();
    expect(await c.getSubscriptions(),isEmpty);
    expect((await c.watchEntries().first).single.id,id);
    expect((await c.watchStates().first).single.saved,isTrue);
    expect((await c.watchEntries().first).single.feedContent,contains('Recoverable public content'));
    await c.setSaved(id,false);
    await exchange(dc,reversed).run();
    await exchange(da,reversed).run();
    expect((await a.watchStates().first).single.saved,isFalse);
    expect(await a.getSubscriptions(),isEmpty);
  });
}
