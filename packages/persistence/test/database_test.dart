import 'dart:io';
import 'package:drift/native.dart';
import 'package:shard_core/shard_core.dart' show FeedPage, FeedItem, SourceType, ContentKind, stableArticleId;
import 'package:shard_persistence/shard_persistence.dart';
import 'package:test/test.dart';

void main() {
  test('successful exports remember a local destination until its root changes',
      () async {
    final directory = await Directory.systemTemp.createTemp('shard-destination-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/reader.sqlite');
    final first = ReaderDatabase.open(file);
    String? original;
    try {
      await first.recordExport('article:1', 'RSS/Note.md', 'hash');
      expect(await first.getSetting('local_export_destination_id'), isNull);
      await first.recordExport('article:1', 'RSS/Note.md', 'hash',
          canonicalVaultRoot: '/vault/one');
      original = await first.getSetting('local_export_destination_id');
      expect(original, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(await first.getSetting('local_export_destination_root'), '/vault/one');
    } finally {
      await first.close();
    }
    final reopened = ReaderDatabase.open(file);
    addTearDown(reopened.close);
    await reopened.recordExport('article:2', 'RSS/Other.md', 'hash',
        canonicalVaultRoot: '/vault/one');
    expect(await reopened.getSetting('local_export_destination_id'), original);
    await reopened.recordExport('article:2', 'RSS/Other.md', 'hash',
        canonicalVaultRoot: '/vault/two');
    final changed = await reopened.getSetting('local_export_destination_id');
    expect(changed, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(changed, isNot(original));
    expect(await reopened.getSetting('local_export_destination_root'), '/vault/two');
    await reopened.recordExport('article:2', 'RSS/Other.md', 'hash',
        canonicalVaultRoot: '/vault/one');
    expect(await reopened.getSetting('local_export_destination_id'), isNot(original));
  });

  test('scoped exports retain independent same-path records', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.recordExport('article:1', 'RSS/Note.md', 'legacy');
    expect((await db.currentDestinationExports('article:1', '/vault/one')).records, isEmpty);
    await db.recordExport('article:1', 'RSS/Note.md', 'first',
        canonicalVaultRoot: '/vault/one');
    final firstId = await db.getSetting('local_export_destination_id');
    await db.recordExport('article:1', 'RSS/Note.md', 'updated',
        canonicalVaultRoot: '/vault/one');
    await db.recordExport('article:2', 'RSS/Note.md', 'other-item',
        canonicalVaultRoot: '/vault/one');
    expect((await db.currentDestinationExports('article:1', '/vault/one'))
        .records.single.contentHash, 'updated');
    expect((await db.currentDestinationExports('article:1', '/vault/two')).records, isEmpty);
    await db.recordExport('article:1', 'RSS/Note.md', 'second',
        canonicalVaultRoot: '/vault/two');
    expect((await db.currentDestinationExports('article:1', '/vault/one')).records, isEmpty);
    expect((await db.currentDestinationExports('article:1', '/vault/two'))
        .records.single.contentHash, 'second');
    final records = await db.select(db.destinationExportRecords).get();
    expect(records.where((row) => row.destinationId == firstId &&
        row.itemId == 'article:1').single.contentHash, 'updated');
    expect(records.length, 3);
    await db.setSetting('local_export_destination_id', '', emitSync: false);
    expect((await db.currentDestinationExports('article:1', '/vault/two')).records, isEmpty);
  });

  test('destination history pages preserve scope, ordering and cursor identity',
      () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const root = '/vault/one';
    const item = 'article:1';
    const scope = '0123456789abcdef0123456789abcdef';
    await db.setSetting('local_export_destination_root', root, emitSync: false);
    await db.setSetting('local_export_destination_id', scope, emitSync: false);
    for (var index = 0; index < 23; index++) {
      await db.into(db.destinationExportRecords).insert(
        DestinationExportRecordsCompanion.insert(
          destinationId: scope,
          itemId: item,
          relativePath: 'RSS/Note ${index.toString().padLeft(2, '0')}.md',
          contentHash: 'hash-$index',
          exportedAt: DateTime.utc(2026, 12, 2),
        ),
      );
    }
    await db.into(db.destinationExportRecords).insert(
      DestinationExportRecordsCompanion.insert(
        destinationId: scope,
        itemId: item,
        relativePath: 'RSS/Older.md',
        contentHash: 'older',
        exportedAt: DateTime.utc(2026, 12, 1),
      ),
    );
    await db.recordExport('article:2', 'RSS/Other.md', 'other',
        canonicalVaultRoot: root);
    final first = await db.currentDestinationExports(item, root);
    expect(first.records.map((r) => r.contentHash),
        List.generate(20, (index) => 'hash-$index'));
    expect(first.hasOlder, isTrue);
    final second = await db.currentDestinationExports(item, root,
        after: first.records.last);
    expect(second.records.map((r) => r.contentHash),
        ['hash-20', 'hash-21', 'hash-22', 'older']);
    expect(second.hasOlder, isFalse);
    final exhausted = await db.currentDestinationExports(item, root,
        after: second.records.last);
    expect(exhausted.records, isEmpty);
    expect(exhausted.hasOlder, isFalse);
    final other = await db.currentDestinationExports('article:2', root);
    expect(other.records.single.contentHash, 'other');
    expect((await db.currentDestinationExports(item, root,
        after: other.records.single)).records, isEmpty);
    expect((await db.currentDestinationExports(item, '/vault/two',
        after: first.records.last)).records, isEmpty);
    // Rotating the registration, even back to the same root, invalidates a
    // previously displayed cursor. New history is independently reachable.
    await db.recordExport(item, 'RSS/Other vault.md', 'different',
        canonicalVaultRoot: '/vault/two');
    await db.recordExport(item, 'RSS/New.md', 'new', canonicalVaultRoot: root);
    final stale = await db.currentDestinationExports(item, root,
        after: first.records.last);
    expect(stale.records, isEmpty);
    expect(stale.hasOlder, isFalse);
    expect((await db.currentDestinationExports(item, root))
        .records.single.contentHash, 'new');
  });

  test('v4 migration leaves legacy export records unbound', () async {
    final directory = await Directory.systemTemp.createTemp('shard-export-v4-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/reader.sqlite');
    final original = ReaderDatabase.open(file);
    try {
      await original.recordExport('article:1', 'RSS/Note.md', 'legacy',
          canonicalVaultRoot: '/vault/one');
      await original.customStatement('DROP TABLE destination_export_records');
      await original.customStatement('PRAGMA user_version=4');
    } finally {
      await original.close();
    }
    final reopened = ReaderDatabase.open(file);
    addTearDown(reopened.close);
    expect((await reopened.latestLocalExport('article:1'))?.contentHash, 'legacy');
    expect((await reopened.currentDestinationExports('article:1', '/vault/one')).records,
        isEmpty);
    expect(await reopened.select(reopened.destinationExportRecords).get(), isEmpty);
  });

  test('missing destination identity is regenerated conservatively', () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.setSetting('local_export_destination_root', '/vault/one',
        emitSync: false);
    await db.recordExport('article:1', 'RSS/Note.md', 'hash',
        canonicalVaultRoot: '/vault/one');
    expect(await db.getSetting('local_export_destination_id'),
        matches(RegExp(r'^[0-9a-f]{32}$')));
  });
  test('latest local export is item-scoped and deterministically ordered',
      () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.latestLocalExport('article:1'), isNull);
    for (final (id, path, date) in [
      ('article:1', 'RSS/Old.md', DateTime.utc(2026, 12, 1)),
      ('article:1', 'RSS/Z.md', DateTime.utc(2026, 12, 2)),
      ('article:1', 'RSS/A.md', DateTime.utc(2026, 12, 2)),
      ('article:2', 'RSS/Other.md', DateTime.utc(2026, 12, 3)),
    ]) {
      await db.into(db.exportRecords).insert(
        ExportRecordsCompanion.insert(
          itemId: id,
          relativePath: path,
          contentHash: 'hash',
          exportedAt: date,
        ),
      );
    }
    final latest = await db.latestLocalExport('article:1');
    expect(latest?.relativePath, 'RSS/A.md');
    expect(latest?.contentHash, 'hash');
    expect((await db.latestLocalExport('article:2'))?.relativePath,
        'RSS/Other.md');
  });
  test('recent local export history is bounded, ordered and item-scoped',
      () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final empty = await db.recentLocalExports('article:1');
    expect(empty.records, isEmpty);
    expect(empty.hasOlder, isFalse);
    for (var index = 0; index < 23; index++) {
      await db.into(db.exportRecords).insert(
        ExportRecordsCompanion.insert(
          itemId: 'article:1',
          relativePath: 'RSS/Note ${index.toString().padLeft(2, '0')}.md',
          contentHash: 'hash-$index',
          exportedAt: DateTime.utc(2026, 12, 2),
        ),
      );
    }
    await db.into(db.exportRecords).insert(
      ExportRecordsCompanion.insert(
        itemId: 'article:2',
        relativePath: 'RSS/Other.md',
        contentHash: 'other',
        exportedAt: DateTime.utc(2026, 12, 3),
      ),
    );
    final recent = await db.recentLocalExports('article:1');
    expect(recent.records.length, 20);
    expect(recent.hasOlder, isTrue);
    expect(recent.records.map((record) => record.contentHash),
        List.generate(20, (index) => 'hash-$index'));
    expect((await db.latestLocalExport('article:1'))?.relativePath,
        recent.records.first.relativePath);
    final older = await db.recentLocalExports(
      'article:1', after: recent.records.last,
    );
    expect(older.records.map((record) => record.contentHash),
        ['hash-20', 'hash-21', 'hash-22']);
    expect(older.hasOlder, isFalse);
    final exhausted = await db.recentLocalExports(
      'article:1', after: older.records.last,
    );
    expect(exhausted.records, isEmpty);
    expect(exhausted.hasOlder, isFalse);
    final other = await db.recentLocalExports('article:2');
    expect(other.records.single.contentHash, 'other');
    expect(other.hasOlder, isFalse);
  });
  test('local history cursor crosses timestamp boundaries without duplicates',
      () async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    for (var index = 0; index < 40; index++) {
      await db.into(db.exportRecords).insert(
        ExportRecordsCompanion.insert(
          itemId: 'article:1',
          relativePath: 'RSS/Note ${index.toString().padLeft(2, '0')}.md',
          contentHash: 'hash-$index',
          exportedAt: DateTime.utc(2026, 12, index < 19 ? 2 : 1),
        ),
      );
    }
    final first = await db.recentLocalExports('article:1');
    final second = await db.recentLocalExports(
      'article:1', after: first.records.last,
    );
    expect(first.hasOlder, isTrue);
    expect(second.hasOlder, isFalse);
    expect(second.records.length, 20);
    expect([...first.records, ...second.records].map((r) => r.contentHash),
        List.generate(40, (index) => 'hash-$index'));
  });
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

  test(
    'hidden short videos cover Reels of that profile only, saved ones stay',
    () async {
      final db = ReaderDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      FeedPage page(String name) => FeedPage(
        title: name,
        sourceType: SourceType.instagram,
        items: [
          for (final kind in [ContentKind.reel, ContentKind.carousel])
            FeedItem(
              id: 'instagram:' + name + kind.name,
              externalId: name + kind.name,
              title: name,
              kind: kind,
              fetchedAt: DateTime.utc(2026, 12, 26),
            ),
        ],
      );
      final a = Uri.parse('https://www.instagram.com/a/');
      await db.storePage(a, page('a'));
      await db.storePage(Uri.parse('https://www.instagram.com/b/'), page('b'));
      Future<List<String>> visible(String filter) async =>
          (await db.watchFeedWindow((
            sourceId: null,
            folderId: null,
            sourceType: 'instagram',
            filter: filter,
            search: '',
            hiddenShorts: '["' + a.toString() + '"]',
            limit: 10,
            after: null,
          )).first).rows.map((r) => r.entry.id).toList();
      expect(await visible('all'), [
        'instagram:acarousel',
        'instagram:bcarousel',
        'instagram:breel',
      ]);
      await db.setSaved('instagram:areel', true);
      expect(await visible('saved'), ['instagram:areel']);
    },
  );

  test(
    'verified canonical groups are reversible and preserve wire IDs, source links and state',
    () async {
      final db = ReaderDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final source = Uri.parse('https://example.test/a.rss');
      final other = Uri.parse('https://example.test/b.rss');
      final canonical = Uri.parse('https://example.test/article');
      final alias = Uri.parse('https://example.test/alternate?edition=1');
      String id(Uri uri) => stableArticleId(source, '', uri);
      final a = id(alias);
      final c = id(canonical);
      final date = DateTime.utc(2026, 1, 1);
      FeedPage page(Uri url, String title) => FeedPage(
        title: title,
        sourceType: SourceType.rss,
        items: [
          FeedItem(
            id: id(url),
            externalId: title,
            title: title,
            kind: ContentKind.article,
            fetchedAt: date,
            publishedAt: date,
            url: url,
            feedContent: title,
          ),
        ],
      );
      await db.storePage(source, page(alias, 'Alias quasar'));
      await db.storePage(other, page(canonical, 'Canonical'));
      await db.setSaved(a, true);
      await db.setRead(c, true);
      await db.recordExport(a, 'RSS/Alias.md', 'hash');
      final text = 'Independent identical extract. ' * 20;
      FeedWindowQuery query({
        String? sourceId,
        String filter = 'all',
        String search = '',
      }) => (
        sourceId: sourceId,
        folderId: null,
        sourceType: null,
        filter: filter,
        search: search,
        hiddenShorts: '[]',
        limit: 100,
        after: null,
      );
      await db.storeArticle(a, text, text, canonical);
      expect((await db.watchFeedWindow(query()).first).rows.length, 2);
      await db.storeArticle(c, text, text, canonical);
      final grouped = (await db.watchFeedWindow(query()).first).rows.single;
      expect(grouped.entry.id, c);
      expect(grouped.state.saved, isTrue);
      expect(grouped.state.isRead, isFalse);
      expect(grouped.state.exported, isTrue);
      expect((await db.watchEntryView(a).first)?.entry.id, c);
      expect(await db.watchItemMemberships(c).first, hasLength(2));
      expect(
        (await db
                .watchFeedWindow(
                  query(sourceId: source.toString(), search: 'quasar'),
                )
                .first)
            .rows
            .single
            .entry
            .id,
        c,
      );
      expect(await db.watchEntries().first, hasLength(2));
      expect(await db.applyRetention(DateTime.utc(2026, 12, 8)), 0);
      await db.markSubscriptionRead(source.toString());
      expect((await db.watchEntryView(c).first)?.state.isRead, isTrue);
      await db.setSaved(c, false);
      // Persisted enrollment disables the projection without deleting records.
      await db.setSetting('sync_domain', 'fixture', emitSync: false);
      expect((await db.watchFeedWindow(query()).first).rows.length, 2);
      expect(
        (await db.watchStates().first).every((s) => s.isRead && !s.saved),
        isTrue,
      );
      expect((await db.select(db.exportRecords).get()).single.itemId, a);
    },
  );

  test('canonical evidence rejects unequal extracts and foreign origins, rechecks updated content', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final feed=Uri.parse('https://example.test/rss');
    final canonical=Uri.parse('https://example.test/c');
    final alias=Uri.parse('https://example.test/a');
    final foreign=Uri.parse('https://other.test/x');
    String id(Uri uri)=>stableArticleId(feed,'',uri);
    final date=DateTime.utc(2026,1,1);
    await db.storePage(feed,FeedPage(title:'Fixture',sourceType:SourceType.rss,
      items:[for(final url in [canonical,alias,foreign])
        FeedItem(id:id(url),externalId:id(url),title:url.path,kind:ContentKind.article,
          fetchedAt:date,publishedAt:date,url:url)]));
    final text='Same article. '*20;
    await db.storeArticle(id(canonical),text,text,canonical);
    await db.storeArticle(id(alias),text+' different',text+' different',canonical);
    await db.storeArticle(id(foreign),text,text,canonical);
    expect(await db.select(db.articleAliases).get(),isEmpty);
    await db.storeArticle(id(alias),text,text,canonical);
    expect((await db.select(db.articleAliases).get()).single.aliasId,id(alias));
    await db.storeArticle(id(canonical),text+' revised',text+' revised',canonical);
    expect(await db.select(db.articleAliases).get(),isEmpty);
    // Re-verification supports the opposite acquisition order.
    await db.storeArticle(id(alias),text+' revised',text+' revised',canonical);
    expect(await db.select(db.articleAliases).get(),hasLength(1));
    await db.setRead(id(canonical),true);
    await db.setRetentionOverride(feed.toString(),90);
    expect(await db.applyConfiguredRetention(DateTime.utc(2026,12,8),90),2);
    expect(await db.select(db.articleAliases).get(),isEmpty);
    expect((await db.watchEntries().first).single.id,id(foreign));
  });

  test('derived reader indexes are installed on existing v4 databases', () async {
    final directory=await Directory.systemTemp.createTemp('reader-indexes-');
    addTearDown(()=>directory.delete(recursive:true));
    final file=File(directory.path+'/reader.sqlite');
    final original=ReaderDatabase(NativeDatabase(file));
    expect(await original.probeFts5(),isTrue);
    await original.customStatement('DROP INDEX reader_feed_chronology');
    await original.customStatement('DROP INDEX reader_alias_root');
    await original.close();
    final db=ReaderDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(await db.probeFts5(),isTrue);
    final plan=await db.customSelect('EXPLAIN QUERY PLAN SELECT f.id FROM feed_entries f '
      'ORDER BY COALESCE(f.published_at,f.fetched_at) DESC,f.id ASC LIMIT 101').get();
    final details=plan.map((r)=>r.read<String>('detail')).join('\n');
    expect(details,contains('reader_feed_chronology'));
    expect(details,isNot(contains('TEMP B-TREE')));
    final indexes=await db.customSelect("SELECT name FROM sqlite_schema WHERE type='index' AND name LIKE 'reader_%'").get();
    expect(indexes.map((r)=>r.read<String>('name')),containsAll([
      'reader_feed_chronology','reader_alias_root','reader_article_canonical',
      'reader_source_membership','reader_folder_membership',
    ]));
  });

  test('refresh preserves first acquisition and known publication date across sources', () async {
    final db=ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final first=DateTime.utc(2026,1,1);
    final latest=DateTime.utc(2026,12,8);
    final published=DateTime.utc(2025,12,30);
    final a=Uri.parse('https://example.test/a.rss');
    final b=Uri.parse('https://example.test/b.rss');
    FeedPage page(DateTime fetched,DateTime? date,String title)=>FeedPage(
      title:'Fixture',sourceType:SourceType.rss,
      items:[for(final id in ['undated','dated'])
        FeedItem(id:id,externalId:id,title:title,kind:ContentKind.article,
          fetchedAt:fetched,publishedAt:id=='dated'?date:null)]);
    await db.storePage(a,page(first,published,'Original'));
    await db.setRead('undated',true);
    await db.setRead('dated',true);
    await db.storePage(a,page(latest,null,'Updated'));
    await db.storePage(b,page(latest,null,'Updated again'));
    final rows={for(final row in await db.watchEntries().first) row.id:row};
    expect(rows['undated']?.fetchedAt.toUtc(),first);
    expect(rows['undated']?.publishedAt,isNull);
    expect(rows['dated']?.fetchedAt.toUtc(),first);
    expect(rows['dated']?.publishedAt?.toUtc(),published);
    expect(rows['dated']?.title,'Updated again');
    expect(await db.watchMemberships().first,hasLength(4));
    expect(await db.applyConfiguredRetention(latest,90),2);
    // A subsequent refresh must not resurrect locally evicted items.
    await db.storePage(a,page(latest,null,'Refreshed'));
    expect(await db.watchEntries().first,isEmpty);
  });
}
