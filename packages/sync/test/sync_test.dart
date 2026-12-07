import 'dart:math';

import 'package:shard_sync/shard_sync.dart';
import 'package:test/test.dart';

SyncEvent event(String writer, int seq, int clock, Map<String, Object?> payload, {
  String type = 'feedItemState',
  String operation = 'patch',
  String id = 'article:1',
}) => SyncEvent(writerId: writer, sequence: seq, logicalClock: clock,
  timestamp: DateTime.utc(2026, 12, 3), entityType: type, entityId: id,
  operation: operation, payload: payload);

void main() {
  test('batch verifies writer namespace and contiguous sequence', () async {
    final batch = EventBatch('workspace', 'linux', [
      event('linux', 1, 1, {'read': true}),
      event('linux', 2, 2, {'saved': true}),
    ]);
    final decoded = await EventBatch.decode(batch.encode(),
      expectedWorkspace: 'workspace', expectedPath: batch.path);
    expect(canonicalJson(decoded.toJson()), canonicalJson(batch.toJson()));
    await expectLater(EventBatch.decode(batch.encode(),
      expectedWorkspace: 'workspace', expectedPath: 'events/other/1.json.gz'),
      throwsFormatException);
    expect(() => EventBatch('workspace', 'linux', [
      event('linux', 1, 1, {'read': true}),
      event('linux', 3, 3, {'saved': true}),
    ]), throwsFormatException);
  });

  test('merge converges under replay, reordering and tombstone', () {
    final events = [
      event('linux', 1, 3, {'read': true}),
      event('android', 1, 3, {'saved': true}),
      event('android', 2, 4, {'read': false}),
      event('linux', 2, 5, {'name': 'Blog'}, type: 'subscription', id: 's'),
      event('android', 3, 6, {}, type: 'subscription', id: 's', operation: 'delete'),
      event('linux', 3, 7, {'name': 'Late update'}, type: 'subscription', id: 's'),
    ];
    final expected = MergeProjection();
    for (final e in events) {
      expected.apply(e);
    }
    for (var seed = 0; seed < 100; seed++) {
      final projection = MergeProjection();
      final shuffled = [...events, ...events]..shuffle(Random(seed));
      for (final e in shuffled) {
        projection.apply(e);
      }
      expect(canonicalJson(projection.snapshot()), canonicalJson(expected.snapshot()));
    }
  });

  test('conflicting bytes under same event ID are rejected', () {
    final projection = MergeProjection();
    projection.apply(event('linux', 1, 1, {'read': true}));
    expect(() => projection.apply(event('linux', 1, 1, {'read': false})),
        throwsFormatException);
  });
}
