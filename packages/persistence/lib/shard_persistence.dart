// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:shard_core/shard_core.dart' show FeedPage;

part 'shard_persistence.g.dart';

class Subscriptions extends Table {
  TextColumn get id => text()();
  TextColumn get url => text().unique()();
  TextColumn get name => text()();
  TextColumn get sourceType => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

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

  @override
  Set<Column> get primaryKey => {itemId};
}

@DriftDatabase(tables: [
  Subscriptions,
  FeedEntries,
  FeedEntrySources,
  ItemStates,
])
class ReaderDatabase extends _$ReaderDatabase {
  ReaderDatabase(super.executor);

  factory ReaderDatabase.open(File file) =>
      ReaderDatabase(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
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

  Future<void> storePage(Uri url, FeedPage page) => transaction(() async {
    // Bootstrap identity is exact URL only; instance UUIDs, aliases and
    // transactional outbox must be introduced before enabling synchronization.
    final id = url.removeFragment().toString();
    await into(subscriptions).insertOnConflictUpdate(
      SubscriptionsCompanion.insert(
        id: id,
        url: id,
        name: page.title,
        sourceType: page.sourceType.name,
      ),
    );
    for (final item in page.items) {
      await into(feedEntries).insertOnConflictUpdate(
        FeedEntriesCompanion.insert(
          id: item.id,
          externalId: item.externalId,
          title: item.title,
          kind: item.kind.name,
          url: Value(item.url?.toString()),
          publishedAt: Value(item.publishedAt),
          fetchedAt: item.fetchedAt,
          feedContent: item.feedContent,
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

  Stream<List<FeedEntrySource>> watchMemberships() =>
      select(feedEntrySources).watch();

  Stream<List<ItemState>> watchStates() => select(itemStates).watch();

  Future<void> setRead(String id, bool value) async {
    await (update(itemStates)..where((t) => t.itemId.equals(id)))
        .write(ItemStatesCompanion(isRead: Value(value)));
  }

  Future<void> setSaved(String id, bool value) async {
    await (update(itemStates)..where((t) => t.itemId.equals(id)))
        .write(ItemStatesCompanion(saved: Value(value)));
  }
}
