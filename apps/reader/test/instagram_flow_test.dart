import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_reader/instagram_controller.dart';
import 'package:shard_reader/main.dart';

import 'instagram_fixture.dart';

void main() {
  /// Runs real database and HTTP-adapter work between frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('connecting turns a bookmark into posts and shows stories', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = FakeInstagram();
    final store = MemoryStore();
    final db = ReaderDatabase(NativeDatabase.memory());
    await tester.runAsync(
      () => db.storePage(
        fixtureSession.profile,
        FeedPage(
          title: '@own.profile',
          sourceType: SourceType.instagram,
          items: [],
        ),
      ),
    );
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            instagramProvider.overrideWith(
              (ref) => fixtureController(provider, store),
            ),
          ],
          child: const ShardApp(),
        ),
      );
      await settle(tester);
      expect(provider.paths, isEmpty);
      expect(find.textContaining('Bookmark only'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.settings));
      await settle(tester);
      await tester.tap(find.text('Instagram (experimental)'));
      await settle(tester);
      final connect = find.widgetWithText(FilledButton, 'Connect');
      expect(tester.widget<FilledButton>(connect).onPressed, isNull);
      await tester.enterText(
        find.widgetWithText(TextField, 'Access token'),
        fixtureToken,
      );
      await tester.tap(find.textContaining('I use my own account'));
      await settle(tester);
      await tester.tap(connect);
      await settle(tester);
      expect(find.textContaining('Connected as @own.profile'), findsOneWidget);
      expect(store.value, contains(fixtureToken));
      await tester.tap(find.text('Close'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(provider.paths, containsAll(['me', 'media', 'stories']));

      await tester.tap(find.text('Synthetic carousel'));
      await settle(tester);
      expect(find.text('Synthetic carousel\nSecond line'), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
      expect(find.textContaining('does not provide this file'), findsOneWidget);
      await tester.tap(find.byTooltip('Next slide'));
      await settle(tester);
      expect(find.text('Play video'), findsOneWidget);

      await tester.tap(find.text('Stories'));
      await settle(tester);
      expect(find.text('Story s1'), findsOneWidget);
      await tester.tap(find.text('Next story'));
      await settle(tester);
      expect(find.text('Story s2'), findsOneWidget);
      final rows = await tester.runAsync(() => db.watchEntries().first);
      expect(rows!.map((e) => e.id), ['instagram:AbCdEf1']);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(db.close);
    }
  });

  testWidgets('an unknown token explains the problem without storing it', (
    tester,
  ) async {
    final provider = FakeInstagram()..expired = true;
    final store = MemoryStore();
    final controller = fixtureController(provider, store);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWith((ref) {
            final db = ReaderDatabase(NativeDatabase.memory());
            ref.onDispose(db.close);
            return db;
          }),
          instagramProvider.overrideWith((ref) => controller),
        ],
        child: const ShardApp(),
      ),
    );
    await settle(tester);
    await tester.tap(find.byIcon(Icons.settings));
    await settle(tester);
    await tester.tap(find.text('Instagram (experimental)'));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Access token'),
      fixtureToken,
    );
    await tester.ensureVisible(find.textContaining('I use my own account'));
    await tester.tap(find.textContaining('I use my own account'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await settle(tester);
    expect(find.text('Token not valid or expired.'), findsOneWidget);
    expect(store.value, isNull);
    expect(controller.status, InstagramStatus.disconnected);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });
}
