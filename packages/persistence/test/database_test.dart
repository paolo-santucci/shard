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
}
