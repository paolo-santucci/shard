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
}
