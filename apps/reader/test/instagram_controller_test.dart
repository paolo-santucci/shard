import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_reader/instagram_controller.dart';

import 'instagram_fixture.dart';

void main() {
  test('nothing is requested before an account is connected', () async {
    final provider = FakeInstagram();
    final controller = fixtureController(provider, MemoryStore());
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.status, InstagramStatus.disconnected);
    expect(controller.canFetch(fixtureSession.profile), isFalse);
    expect(controller.storiesDue(manual: true), isFalse);
    await expectLater(
      controller.fetchPosts(fixtureSession.profile, CancelToken()),
      throwsA(isA<SourceFailure>()),
    );
    expect(provider.paths, isEmpty);
  });

  test('a locked keyring refuses the session and keeps nothing', () async {
    final store = MemoryStore()..locked = true;
    final controller = fixtureController(FakeInstagram(), store);
    addTearDown(controller.dispose);
    await expectLater(controller.connect(fixtureSession), throwsStateError);
    expect(controller.status, InstagramStatus.disconnected);
  });

  test(
    'restores the session and never fetches other profiles with it',
    () async {
      final store = MemoryStore(jsonEncode(fixtureSession.toJson()));
      final controller = fixtureController(FakeInstagram(), store);
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.status, InstagramStatus.connected);
      expect(controller.canFetch(fixtureSession.profile), isTrue);
      expect(
        controller.canFetch(Uri.parse('https://www.instagram.com/x/')),
        isFalse,
      );
    },
  );

  test('stories expire in memory and respect the minimum interval', () async {
    var now = fixtureNow;
    final controller = fixtureController(
      FakeInstagram(),
      MemoryStore(),
      clock: () => now,
    );
    addTearDown(controller.dispose);
    await controller.connect(fixtureSession);
    expect(controller.storiesDue(manual: false), isTrue);
    await controller.refreshStories(CancelToken());
    expect(controller.stories.map((s) => s.id), ['s1', 's2']);
    expect(controller.storiesDue(manual: false), isFalse);
    expect(controller.storiesDue(manual: true), isTrue);
    now = DateTime.utc(2026, 12, 27, 10);
    expect(controller.stories.map((s) => s.id), ['s2']);
  });

  test(
    'expiry stops requests until reconnection; logout forgets all',
    () async {
      final provider = FakeInstagram();
      final store = MemoryStore();
      final controller = fixtureController(provider, store);
      addTearDown(controller.dispose);
      await controller.connect(fixtureSession);
      await controller.refreshStories(CancelToken());
      provider.expired = true;
      for (var i = 0; i < 2; i++) {
        await expectLater(
          controller.fetchPosts(fixtureSession.profile, CancelToken()),
          throwsA(
            isA<SourceFailure>().having(
              (f) => f.type,
              'type',
              FailureType.sessionExpired,
            ),
          ),
        );
      }
      expect(provider.paths, ['stories', 'media']);
      expect(controller.status, InstagramStatus.expired);
      await controller.connect(fixtureSession);
      expect(controller.status, InstagramStatus.connected);
      await controller.disconnect();
      expect(controller.status, InstagramStatus.disconnected);
      expect(controller.stories, isEmpty);
      expect(store.value, isNull);
    },
  );
}
