import 'package:drift/native.dart';
import 'package:shard_core/shard_core.dart' show FeedPage, FeedItem, SourceType, ContentKind;
import 'package:shard_persistence/shard_persistence.dart';
import 'package:test/test.dart';

void main() {
  test('refresh preserves read/saved state and does not duplicate entries', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final uri = Uri.parse('https://example.org/rss');
    FeedPage page(String title) => FeedPage(
      title: 'Example',
      sourceType: SourceType.rss,
      items: [
        FeedItem(
          id: 'article:1',
          externalId: '1',
          title: title,
          kind: ContentKind.article,
          fetchedAt: DateTime.utc(2026, 12, 3),
        ),
      ],
    );
    await db.storePage(uri, page('Original'));
    await db.setRead('article:1', true);
    await db.setSaved('article:1', true);
    await db.storePage(uri, page('Updated'));
    await db.storePage(Uri.parse('https://example.org/another'), page('Updated'));
    final entries = await db.watchEntries().first;
    final states = await db.watchStates().first;
    expect(entries.single.title, 'Updated');
    expect(states.single.isRead, isTrue);
    expect(states.single.saved, isTrue);
    expect(await db.watchMemberships().first, hasLength(2));
    expect(await db.probeFts5(), isTrue);
  });

  test('search indexes extracts; retention protects saved and unread', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final now = DateTime.utc(2026, 12, 3);
    final old = DateTime.utc(2026, 1, 1);
    final page = FeedPage(title: 'Science source', sourceType: SourceType.rss,
      items: [
        for (final id in ['read', 'saved', 'unread'])
          FeedItem(id: id, externalId: id, title: 'Article ' + id,
            kind: ContentKind.article, fetchedAt: old, publishedAt: old),
      ]);
    final url = Uri.parse('https://example.org/rss');
    await db.storePage(url, page);
    await db.storeArticle('read', '# Heading', 'quasar astronomy', null);
    expect(await db.searchIds('quasar').first, {'read'});
    await db.setRead('read', true);
    await db.setRead('saved', true);
    await db.setSaved('saved', true);
    expect(await db.applyRetention(now.subtract(const Duration(days: 90))), 1);
    expect(await db.searchIds('quasar').first, isEmpty);
    await db.storePage(url, page);
    expect((await db.watchEntries().first).map((e) => e.id).toSet(),
      {'saved', 'unread'});
  });

  test('folder assignment and subscription deletion preserve shared and saved items', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final date=DateTime.utc(2026,1,1);
    FeedPage page(List<String> ids) => FeedPage(title:'Blog',sourceType:SourceType.rss,
      items:[for(final id in ids) FeedItem(id:id,externalId:id,title:id,
        kind:ContentKind.article,fetchedAt:date,publishedAt:date)]);
    final a=Uri.parse('https://example.org/a');
    final b=Uri.parse('https://example.org/b');
    await db.storePage(a,page(['shared','saved','unprotected']));
    await db.storePage(b,page(['shared']));
    await db.setSaved('saved',true);
    final folder=await db.createFolder('Science');
    await db.setFolders(a.toString(),{folder});
    expect(await db.watchFolderMemberships().first,hasLength(1));
    await db.removeSubscription(a.toString(),keepItems:false);
    expect((await db.watchEntries().first).map((e)=>e.id).toSet(),{'shared','saved'});
    expect(await db.watchFolderMemberships().first,isEmpty);
  });

  test('bounded feed window filters before paging and keeps selected state independently', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final a=Uri.parse('https://example.test/a');
    final b=Uri.parse('https://example.test/b');
    final day=DateTime.utc(2026,12,8);
    FeedPage page(List<String> ids,SourceType type)=>FeedPage(title:'Fixture',sourceType:type,
      items:[for(final id in ids) FeedItem(id:id,externalId:id,title:'Article '+id,
        kind:id=='short'?ContentKind.shortVideo:ContentKind.article,
        fetchedAt:day,publishedAt:id=='older'?day.subtract(const Duration(days:1)):null,
        feedContent:id=='older'?'quasar':'ordinary')]);
    await db.storePage(a,page(['a','b','older'],SourceType.rss));
    await db.storePage(b,page(['short','a'],SourceType.youtube));
    final folder=await db.createFolder('News');
    await db.setFolders(a.toString(),{folder});
    await db.setSaved('older',true);
    await db.setRead('a',true);
    FeedWindowQuery query({String? source,String? folderId,String? type,String filter='all',
      String search='',String hidden='[]',int limit=2,({DateTime date,String id})? after}) =>
        (sourceId:source,folderId:folderId,sourceType:type,filter:filter,search:search,
          hiddenShorts:hidden,limit:limit,after:after);
    final first=await db.watchFeedWindow(query()).first;
    expect(first.rows.map((r)=>r.entry.id),['a','b']);
    expect(first.hasMore,isTrue);
    final next=await db.watchFeedWindow(query(after:first.nextCursor)).first;
    expect(next.rows.map((r)=>r.entry.id),['short','older']);
    expect(next.hasMore,isFalse);
    expect((await db.watchFeedWindow(query(filter:'saved',limit:1)).first).rows.single.entry.id,'older');
    expect((await db.watchFeedWindow(query(search:'quasar',limit:1)).first).rows.single.entry.id,'older');
    expect((await db.watchFeedWindow(query(folderId:folder,limit:10)).first).rows.length,3);
    expect((await db.watchFeedWindow(query(type:'youtube',hidden:'["https://example.test/b"]')).first).rows.single.entry.id,'a');
    expect((await db.watchFeedWindow(query(source:a.toString(),filter:'unread')).first).rows.map((r)=>r.entry.id),['b','older']);
    expect((await db.watchEntryView('a').first)?.state.isRead,isTrue);
    expect(await db.watchItemMemberships('a').first,hasLength(2));
  });
}
