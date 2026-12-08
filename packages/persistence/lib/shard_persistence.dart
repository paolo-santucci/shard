// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:shard_content_processing/shard_content_processing.dart' show formatFeedContent;

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:shard_core/shard_core.dart' show FeedPage;

import 'public_sync_domain.dart';

part 'shard_persistence.g.dart';

class Subscriptions extends Table {
  TextColumn get id => text()();
  TextColumn get url => text().unique()();
  TextColumn get name => text()();
  TextColumn get sourceType => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  TextColumn get etag => text().nullable()();
  TextColumn get lastModified => text().nullable()();
  DateTimeColumn get lastRefresh => dateTime().nullable()();
  DateTimeColumn get blockedUntil => dateTime().nullable()();
  IntColumn get retentionDays => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class FeedEntries extends Table {
  TextColumn get id => text()();
  TextColumn get externalId => text()();
  TextColumn get title => text()();
  TextColumn get kind => text()();
  TextColumn get url => text().nullable()();
  DateTimeColumn get publishedAt => dateTime().nullable()();
  DateTimeColumn get fetchedAt => dateTime()();
  TextColumn get feedContent => text()();
  TextColumn get author => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class FeedEntrySources extends Table {
  TextColumn get itemId => text().references(FeedEntries, #id)();
  TextColumn get subscriptionId => text().references(Subscriptions, #id)();

  @override
  Set<Column> get primaryKey => {itemId, subscriptionId};
}

class ItemStates extends Table {
  TextColumn get itemId => text().references(FeedEntries, #id)();
  BoolColumn get isRead => boolean().withDefault(const Constant(false))();
  BoolColumn get saved => boolean().withDefault(const Constant(false))();
  BoolColumn get exported => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {itemId};
}

class ArticleContents extends Table {
  TextColumn get itemId => text().references(FeedEntries, #id)();
  TextColumn get markdown => text()();
  TextColumn get plainText => text()();
  TextColumn get canonicalUrl => text().nullable()();

  @override
  Set<Column> get primaryKey => {itemId};
}

class LocalSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

class ExportRecords extends Table {
  TextColumn get itemId => text()();
  TextColumn get relativePath => text()();
  TextColumn get contentHash => text()();
  DateTimeColumn get exportedAt => dateTime()();
  @override
  Set<Column> get primaryKey => {itemId, relativePath};
}

class EvictedEntries extends Table {
  TextColumn get itemId => text()();
  DateTimeColumn get evictedAt => dateTime()();
  @override
  Set<Column> get primaryKey => {itemId};
}

class Folders extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  @override
  Set<Column> get primaryKey => {id};
}

class FolderSubscriptions extends Table {
  TextColumn get folderId => text().references(Folders, #id)();
  TextColumn get subscriptionId => text().references(Subscriptions, #id)();
  @override
  Set<Column> get primaryKey => {folderId, subscriptionId};
}

/// A bounded, reactive reader projection. Cursor ordering is publication date
/// (first acquisition fallback), then item ID. The cursor is optional for
/// callers that want independent keyset pages.
typedef FeedWindowQuery = ({
  String? sourceId, String? folderId, String? sourceType,
  String filter, String search, String hiddenShorts, int limit,
  ({DateTime date,String id})? after,
});

class FeedRow {
  const FeedRow(this.entry,this.state);
  final FeedEntry entry;
  final ItemState state;
}

class FeedWindow {
  const FeedWindow(this.rows,this.hasMore);
  final List<FeedRow> rows;
  final bool hasMore;
  ({DateTime date,String id})? get nextCursor => rows.isEmpty ? null :
      (date:rows.last.entry.publishedAt ?? rows.last.entry.fetchedAt,id:rows.last.entry.id);
}

@DriftDatabase(tables: [
  Subscriptions,
  FeedEntries,
  FeedEntrySources,
  ItemStates,
  ArticleContents,
  LocalSettings,
  ExportRecords,
  EvictedEntries,
  Folders,
  FolderSubscriptions,
])
class ReaderDatabase extends _$ReaderDatabase {
  ReaderDatabase(super.executor);

  PublicSyncDomain? publicSync;

  factory ReaderDatabase.open(File file) =>
      ReaderDatabase(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createSearchIndex();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(subscriptions, subscriptions.etag);
        await m.addColumn(subscriptions, subscriptions.lastModified);
        await m.addColumn(subscriptions, subscriptions.lastRefresh);
        await m.addColumn(subscriptions, subscriptions.blockedUntil);
        await m.addColumn(feedEntries, feedEntries.author);
        await m.addColumn(itemStates, itemStates.exported);
        await m.createTable(articleContents);
        await m.createTable(localSettings);
        await m.createTable(exportRecords);
        await m.createTable(evictedEntries);
        await _createSearchIndex();
        for (final entry in await select(feedEntries).get()) {
          await _indexEntry(entry.id);
        }
      }
      if (from < 3) {
        await m.addColumn(subscriptions, subscriptions.retentionDays);
        await m.createTable(folders);
        await m.createTable(folderSubscriptions);
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
    },
  );

  /// This gate verifies the runtime SQLite build, not just the CLI executable.
  Future<bool> probeFts5() async {
    try {
      await customStatement(
        'CREATE VIRTUAL TABLE temp.shard_fts_probe USING fts5(body)',
      );
      await customStatement('DROP TABLE temp.shard_fts_probe');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> storePage(Uri url, FeedPage page, {
    String? etag,
    String? lastModified,
    String? expectedExistingId,
  }) => transaction(() async {
    // Bootstrap identity is exact URL only; instance UUIDs, aliases and
    // transactional outbox must be introduced before enabling synchronization.
    final id = url.removeFragment().toString();
    final previous = await (select(subscriptions)..where((t) => t.id.equals(id))).getSingleOrNull();
    if (expectedExistingId != null && previous?.id != expectedExistingId) return;
    await into(subscriptions).insertOnConflictUpdate(
      SubscriptionsCompanion.insert(
        id: id,
        url: id,
        name: previous?.name ?? page.title,
        sourceType: page.sourceType.name,
        enabled: Value(previous?.enabled ?? true),
        etag: Value(etag),
        lastModified: Value(lastModified),
        lastRefresh: Value(DateTime.now().toUtc()),
        blockedUntil: const Value(null),
        retentionDays: Value(previous?.retentionDays),
      ),
    );
    for (final item in page.items) {
      if (await (select(evictedEntries)..where((t) => t.itemId.equals(item.id))).getSingleOrNull() != null) continue;
      final old = item.kind.name == 'video' ? await (select(feedEntries)..where((t)=>t.id.equals(item.id))).getSingleOrNull() : null;
      await into(feedEntries).insertOnConflictUpdate(
        FeedEntriesCompanion.insert(
          id: item.id,
          externalId: item.externalId,
          title: item.title,
          kind: old?.kind == 'shortVideo' ? 'shortVideo' : item.kind.name,
          url: Value(old?.kind == 'shortVideo' ? old?.url : item.url?.toString()),
          publishedAt: Value(item.publishedAt),
          fetchedAt: item.fetchedAt,
          feedContent: item.feedContent,
          author: Value(item.author),
        ),
      );
      await into(feedEntrySources).insert(
        FeedEntrySourcesCompanion.insert(itemId: item.id, subscriptionId: id),
        mode: InsertMode.insertOrIgnore,
      );
      await into(itemStates).insert(
        ItemStatesCompanion.insert(itemId: item.id),
        mode: InsertMode.insertOrIgnore,
      );
      await _indexEntry(item.id);
      await publicSync?.applyItemState(item.id);
      await publicSync?.recordItem(item.id);
    }
  });

  Stream<List<Subscription>> watchSubscriptions() =>
      select(subscriptions).watch();

  Stream<List<FeedEntry>> watchEntries() {
    final query = select(feedEntries)
      ..orderBy([
        (t) => OrderingTerm.desc(t.publishedAt),
        (t) => OrderingTerm.desc(t.fetchedAt),
        (t) => OrderingTerm.asc(t.id),
      ]);
    return query.watch();
  }

  FeedRow _feedRow(QueryRow row) {
    final entry = feedEntries.map(row.data);
    return FeedRow(entry,ItemState(itemId:entry.id,
      isRead:row.read<int>('view_read')!=0,
      saved:row.read<int>('view_saved')!=0,
      exported:row.read<int>('view_exported')!=0));
  }

  static const _feedProjection = 'SELECT f.*, COALESCE(st.is_read,0) AS view_read, '
      'COALESCE(st.saved,0) AS view_saved, COALESCE(st.exported,0) AS view_exported '
      'FROM feed_entries f LEFT JOIN item_states st ON st.item_id=f.id ';

  Stream<FeedRow?> watchEntryView(String id) => customSelect(
    _feedProjection + 'WHERE f.id=?',
    variables:[Variable<String>(id)], readsFrom:{feedEntries,itemStates},
  ).watchSingleOrNull().map((row)=>row==null?null:_feedRow(row));

  Stream<List<FeedEntrySource>> watchItemMemberships(String id) =>
      (select(feedEntrySources)..where((t)=>t.itemId.equals(id))).watch();

  /// Filter before limiting, so a saved or matching item outside the newest
  /// global window is still discoverable. No loading of all states/links into
  /// the UI. The JSON array holds only local hidden-Shorts source IDs.
  Stream<FeedWindow> watchFeedWindow(FeedWindowQuery query) {
    if (query.limit<1 || query.limit>100000 ||
        !{'all','unread','saved'}.contains(query.filter)) {
      throw ArgumentError('Invalid feed window');
    }
    final hidden=jsonDecode(query.hiddenShorts);
    if(hidden is! List || hidden.any((v)=>v is! String)) {
      throw ArgumentError('Invalid hidden source IDs');
    }
    final scope=<String>[];
    final conditions=<String>[];
    final variables=<Variable>[];
    void addScope(String sql,String value) {
      scope.add(sql);
      variables.add(Variable<String>(value));
    }
    if(query.sourceId!=null) addScope('s.id=?',query.sourceId!);
    if(query.folderId!=null) addScope(
      'EXISTS (SELECT 1 FROM folder_subscriptions fs WHERE fs.subscription_id=s.id AND fs.folder_id=?)',
      query.folderId!);
    if(query.sourceType=='rss') {
      scope.add("s.source_type IN ('rss','atom')");
    } else if(query.sourceType!=null) {
      addScope('s.source_type=?',query.sourceType!);
    }
    final cte='WITH scoped_sources AS (SELECT s.id FROM subscriptions s '+
        (scope.isEmpty?'':'WHERE '+scope.join(' AND '))+') ';
    const inScope='SELECT 1 FROM feed_entry_sources r JOIN scoped_sources sc '
        'ON sc.id=r.subscription_id WHERE r.item_id=f.id';
    if(scope.isNotEmpty) conditions.add('EXISTS ('+inScope+')');
    if(query.filter=='saved') conditions.add('COALESCE(st.saved,0)=1');
    if(query.filter=='unread') conditions.add('COALESCE(st.is_read,0)=0');
    if(query.filter!='saved' && hidden.isNotEmpty) {
      conditions.add("(f.kind!='shortVideo' OR NOT EXISTS ("+inScope+
        ") OR EXISTS ("+inScope+
        ' AND r.subscription_id NOT IN (SELECT value FROM json_each(?))))');
      variables.add(Variable<String>(query.hiddenShorts));
    }
    final terms=query.search.trim().split(RegExp(r'\s+')).where((s)=>s.isNotEmpty).take(16);
    final expression=terms.map((s)=>'"'+s.replaceAll('"','""')+'"').join(' AND ');
    if(expression.isNotEmpty) {
      conditions.add('f.id IN (SELECT item_id FROM item_search WHERE item_search MATCH ?)');
      variables.add(Variable<String>(expression));
    }
    const date='COALESCE(f.published_at,f.fetched_at)';
    final cursor=query.after;
    if(cursor!=null) {
      conditions.add('('+date+' < ? OR ('+date+' = ? AND f.id > ?))');
      variables.addAll([Variable<DateTime>(cursor.date),Variable<DateTime>(cursor.date),
        Variable<String>(cursor.id)]);
    }
    variables.add(Variable<int>(query.limit+1));
    return customSelect(cte+_feedProjection+
      (conditions.isEmpty?'':'WHERE '+conditions.join(' AND ')+' ')+
      'ORDER BY '+date+' DESC, f.id ASC LIMIT ?',
      variables:variables,
      readsFrom:{feedEntries,itemStates,feedEntrySources,subscriptions,folderSubscriptions,articleContents},
    ).watch().map((rows)=>FeedWindow(
      List.unmodifiable(rows.take(query.limit).map(_feedRow)),rows.length>query.limit));
  }

  Stream<List<FeedEntrySource>> watchMemberships() =>
      select(feedEntrySources).watch();

  Stream<List<ItemState>> watchStates() => select(itemStates).watch();

  Future<void> setRead(String id, bool value) => transaction(() async {
    final count = await (update(itemStates)..where((t) => t.itemId.equals(id)))
        .write(ItemStatesCompanion(isRead: Value(value)));
    if (count > 0) await publicSync?.recordState(id,{'read':value});
  });

  Future<void> setSaved(String id, bool value) => transaction(() async {
    final count = await (update(itemStates)..where((t) => t.itemId.equals(id)))
        .write(ItemStatesCompanion(saved: Value(value)));
    if (count > 0) await publicSync?.recordState(id,{'saved':value});
  });

  Future<void> markRefreshed(String id) async {
    await (update(subscriptions)..where((t) => t.id.equals(id))).write(
      SubscriptionsCompanion(lastRefresh: Value(DateTime.now().toUtc())),
    );
  }

  Future<void> blockSource(String id, DateTime until) async {
    await (update(subscriptions)..where((t) => t.id.equals(id))).write(
      SubscriptionsCompanion(blockedUntil: Value(until.toUtc())),
    );
  }

  Future<List<Subscription>> getSubscriptions() => select(subscriptions).get();

  Future<void> setSubscriptionEnabled(String id, bool enabled) => transaction(() async {
    await (update(subscriptions)..where((t) => t.id.equals(id))).write(
      SubscriptionsCompanion(enabled: Value(enabled)),
    );
    await publicSync?.sourceChanged(id,{'enabled':enabled});
  });

  Future<void> renameSubscription(String id, String name) => transaction(() async {
    if (name.trim().isEmpty) throw const FormatException('Empty name');
    await (update(subscriptions)..where((t) => t.id.equals(id))).write(
      SubscriptionsCompanion(name: Value(name.trim())),
    );
    await publicSync?.sourceChanged(id,{'name':name.trim()});
    final items = await (select(feedEntrySources)
      ..where((t) => t.subscriptionId.equals(id))).get();
    for (final item in items) {
      await _indexEntry(item.itemId);
    }
  });

  Future<void> markSubscriptionRead(String id) => transaction(() async {
    if (publicSync != null) {
      final items = await (select(feedEntrySources)
        ..where((t) => t.subscriptionId.equals(id))).get();
      for (final item in items) {
        await setRead(item.itemId,true);
      }
      return;
    }
    await customUpdate(
      'UPDATE item_states SET is_read = 1 WHERE item_id IN '
      '(SELECT item_id FROM feed_entry_sources WHERE subscription_id = ?)',
      variables: [Variable<String>(id)],
      updates: {itemStates},
    );
  });

  Stream<ArticleContent?> watchArticle(String id) =>
      (select(articleContents)..where((t) => t.itemId.equals(id))).watchSingleOrNull();

  Future<ArticleContent?> getArticle(String id) =>
      (select(articleContents)..where((t) => t.itemId.equals(id))).getSingleOrNull();

  Future<void> storeArticle(String id, String markdown, String plainText, Uri? canonical) =>
      transaction(() async {
        await into(articleContents).insertOnConflictUpdate(
          ArticleContentsCompanion.insert(
            itemId: id,
            markdown: markdown,
            plainText: plainText,
            canonicalUrl: Value(canonical?.toString()),
          ),
        );
        await _indexEntry(id);
        await publicSync?.recordArticle(id,plainText);
      });

  Future<void> _createSearchIndex() async {
    await customStatement(
      'CREATE VIRTUAL TABLE IF NOT EXISTS item_search USING fts5('
      'item_id UNINDEXED, title, author, source, body, tokenize="unicode61")',
    );
  }

  Future<void> reindexItem(String id) => _indexEntry(id);

  Future<void> _indexEntry(String id) async {
    final entry = await (select(feedEntries)..where((t) => t.id.equals(id))).getSingleOrNull();
    if (entry == null) return;
    final article = await getArticle(id);
    final sources = await customSelect(
      'SELECT s.name FROM subscriptions s JOIN feed_entry_sources r '
      'ON r.subscription_id = s.id WHERE r.item_id = ?',
      variables: [Variable<String>(id)],
    ).get();
    final preview = formatFeedContent(entry.feedContent,
      Uri.tryParse(entry.url ?? '') ?? Uri.parse('https://invalid.invalid/')).plainText;
    await customStatement('DELETE FROM item_search WHERE item_id = ?', [id]);
    await customStatement(
      'INSERT INTO item_search(item_id,title,author,source,body) VALUES(?,?,?,?,?)',
      [id, entry.title, entry.author ?? '', sources.map((r) => r.read<String>('name')).join(' '),
       preview + ' ' + (article?.plainText ?? '')],
    );
  }

  Stream<Set<String>> searchIds(String input) {
    final terms = input.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).take(16);
    final expression = terms.map((s) => '"' + s.replaceAll('"', '""') + '"').join(' AND ');
    if (expression.isEmpty) return Stream.value(<String>{});
    return customSelect(
      'SELECT item_id FROM item_search WHERE item_search MATCH ?',
      variables: [Variable<String>(expression)],
      readsFrom: {feedEntries, articleContents, subscriptions},
    ).watch().map((rows) => rows.map((r) => r.read<String>('item_id')).toSet());
  }

  Future<String?> getSetting(String key) async =>
      (await (select(localSettings)..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setSetting(String key, String value, {bool emitSync = true}) => transaction(() async {
    await into(localSettings).insertOnConflictUpdate(
      LocalSettingsCompanion.insert(key:key,value:value));
    if (emitSync) await publicSync?.recordSetting(key,value);
  });

  Future<void> recordExport(String id, String relativePath, String hash) =>
      transaction(() async {
        await into(exportRecords).insertOnConflictUpdate(
          ExportRecordsCompanion.insert(
            itemId: id, relativePath: relativePath, contentHash: hash,
            exportedAt: DateTime.now().toUtc(),
          ),
        );
        await (update(itemStates)..where((t) => t.itemId.equals(id))).write(
          const ItemStatesCompanion(exported: Value(true)),
        );
        await publicSync?.recordExport(id);
      });

  /// Local eviction only. A durable marker prevents ordinary refresh from
  /// rehydrating evicted items. Never remove saved, unread, or vault files.
  Future<int> applyRetention(DateTime cutoff) => transaction(() async {
    final rows = await customSelect(
      'SELECT f.id FROM feed_entries f JOIN item_states s ON s.item_id = f.id '
      'WHERE s.is_read = 1 AND s.saved = 0 '
      'AND COALESCE(f.published_at, f.fetched_at) < ?',
      variables: [Variable<DateTime>(cutoff)],
    ).get();
    for (final row in rows) {
      final id = row.read<String>('id');
      await into(evictedEntries).insertOnConflictUpdate(
        EvictedEntriesCompanion.insert(itemId: id, evictedAt: DateTime.now().toUtc()),
      );
      await (delete(articleContents)..where((t) => t.itemId.equals(id))).go();
      await (delete(feedEntrySources)..where((t) => t.itemId.equals(id))).go();
      await (delete(itemStates)..where((t) => t.itemId.equals(id))).go();
      await customStatement('DELETE FROM item_search WHERE item_id = ?', [id]);
      await (delete(feedEntries)..where((t) => t.id.equals(id))).go();
    }
    return rows.length;
  });

  Stream<List<Folder>> watchFolders() => select(folders).watch();
  Stream<List<FolderSubscription>> watchFolderMemberships() =>
      select(folderSubscriptions).watch();

  Future<String> createFolder(String name) async {
    if (name.trim().isEmpty) throw const FormatException('Empty folder name');
    final random = Random.secure();
    final id = List.generate(16, (_) => random.nextInt(256)
      .toRadixString(16).padLeft(2, '0')).join();
    await into(folders).insert(FoldersCompanion.insert(id: id, name: name.trim()));
    return id;
  }

  Future<void> renameFolder(String id, String name) => transaction(() async {
    if (name.trim().isEmpty) throw const FormatException('Empty folder name');
    await (update(folders)..where((t) => t.id.equals(id))).write(
      FoldersCompanion(name: Value(name.trim())),
    );
    await publicSync?.folderChanged(id,name.trim());
  });

  Future<void> removeFolder(String id,{bool emitSync=true}) => transaction(() async {
    if (emitSync) await publicSync?.folderRemoved(id);
    await (delete(folderSubscriptions)..where((t) => t.folderId.equals(id))).go();
    await (delete(folders)..where((t) => t.id.equals(id))).go();
  });

  Future<void> setFolders(String subscriptionId, Set<String> ids) =>
      transaction(() async {
        final before = (await (select(folderSubscriptions)
          ..where((t)=>t.subscriptionId.equals(subscriptionId))).get()).map((r)=>r.folderId).toSet();
        await (delete(folderSubscriptions)
          ..where((t) => t.subscriptionId.equals(subscriptionId))).go();
        for (final id in ids) {
          await into(folderSubscriptions).insert(
            FolderSubscriptionsCompanion.insert(folderId: id, subscriptionId: subscriptionId));
        }
        await publicSync?.foldersChanged(subscriptionId,before,ids);
      });

  Future<void> setRetentionOverride(String id, int? days) => transaction(() async {
    if (days != null && (days < 0 || days > 36500)) {
      throw const FormatException('Invalid retention');
    }
    await (update(subscriptions)..where((t) => t.id.equals(id))).write(
      SubscriptionsCompanion(retentionDays: Value(days)),
    );
    await publicSync?.sourceChanged(id,{'retentionDays':days});
  });

  /// Removing a subscription must not remove shared or saved content.
  /// The keep policy leaves orphaned entries visible in the unified feed.
  Future<void> removeSubscription(String id, {required bool keepItems, bool emitSync = true}) =>
      transaction(() async {
        if (emitSync) await publicSync?.sourceRemoved(id);
        final links = await (select(feedEntrySources)
          ..where((t) => t.subscriptionId.equals(id))).get();
        await (delete(folderSubscriptions)
          ..where((t) => t.subscriptionId.equals(id))).go();
        await (delete(feedEntrySources)
          ..where((t) => t.subscriptionId.equals(id))).go();
        await (delete(subscriptions)..where((t) => t.id.equals(id))).go();
        for (final link in links) {
          final remaining = await (select(feedEntrySources)
            ..where((t) => t.itemId.equals(link.itemId))).get();
          final state = await (select(itemStates)
            ..where((t) => t.itemId.equals(link.itemId))).getSingleOrNull();
          if (!keepItems && remaining.isEmpty && state?.saved != true) {
            await _removeLocalItem(link.itemId);
          } else {
            await _indexEntry(link.itemId);
          }
        }
      });

  Future<void> _removeLocalItem(String id) async {
    await (delete(articleContents)..where((t) => t.itemId.equals(id))).go();
    await (delete(feedEntrySources)..where((t) => t.itemId.equals(id))).go();
    await (delete(itemStates)..where((t) => t.itemId.equals(id))).go();
    await customStatement('DELETE FROM item_search WHERE item_id = ?', [id]);
    await (delete(feedEntries)..where((t) => t.id.equals(id))).go();
  }

  /// Longest applicable retention wins across multiple source associations.
  /// Zero means unlimited. Saved and unread items are never evicted here.
  Future<int> applyConfiguredRetention(DateTime now, int globalDays) =>
      transaction(() async {
        if (globalDays < 0 || globalDays > 36500) {
          throw const FormatException('Invalid retention');
        }
        final rows = await customSelect(
          'SELECT f.id, COALESCE(f.published_at, f.fetched_at) AS age '
          'FROM feed_entries f JOIN item_states s ON s.item_id=f.id '
          'WHERE s.is_read=1 AND s.saved=0',
        ).get();
        var count = 0;
        for (final row in rows) {
          final id = row.read<String>('id');
          final policies = await customSelect(
            'SELECT s.retention_days FROM subscriptions s JOIN feed_entry_sources r '
            'ON r.subscription_id=s.id WHERE r.item_id=?',
            variables: [Variable<String>(id)],
          ).get();
          final days = policies.isEmpty ? [globalDays] :
              policies.map((r) => r.readNullable<int>('retention_days') ?? globalDays).toList();
          if (days.contains(0)) continue;
          final longest = days.reduce(max);
          final published = DateTime.fromMillisecondsSinceEpoch(row.read<int>('age') * 1000, isUtc: true);
          if (!published.isBefore(now.subtract(Duration(days: longest)))) continue;
          await into(evictedEntries).insertOnConflictUpdate(
            EvictedEntriesCompanion.insert(itemId: id, evictedAt: now.toUtc()),
          );
          await _removeLocalItem(id);
          count++;
        }
        return count;
      });
}
