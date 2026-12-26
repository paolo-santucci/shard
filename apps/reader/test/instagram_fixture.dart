import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shard_reader/instagram_controller.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart';

const fixtureToken = 'synthetic-token-0123456789';
final fixtureNow = DateTime.utc(2026, 12, 26, 12);

class MemoryStore implements SessionStore {
  MemoryStore([this.value]);
  String? value;
  bool locked = false;

  @override
  Future<String?> read() async => locked ? throw StateError('locked') : value;
  @override
  Future<void> write(String next) async {
    if (locked) throw StateError('locked');
    value = next;
  }

  @override
  Future<void> delete() async {
    if (locked) throw StateError('locked');
    value = null;
  }
}

/// Synthetic provider. No request leaves the test process.
class FakeInstagram implements HttpClientAdapter {
  final paths = <String>[];
  bool expired = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.pathSegments.last;
    paths.add(path);
    if (expired) {
      return ResponseBody.fromString('{"error":{"code":190}}', 400);
    }
    return ResponseBody.fromString(
      jsonEncode(switch (path) {
        'me' => {'user_id': '17', 'username': 'own.profile'},
        'media' => {
          'data': [
            {
              'id': '1',
              'media_type': 'CAROUSEL_ALBUM',
              'caption': 'Synthetic carousel\nSecond line',
              'permalink': 'https://www.instagram.com/p/AbCdEf1/',
              'timestamp': '2026-12-26T10:00:00+0000',
              'children': {
                'data': [
                  {'id': '11', 'media_type': 'IMAGE'},
                  {
                    'id': '12',
                    'media_type': 'VIDEO',
                    'media_url': 'https://cdn.test/v.mp4',
                  },
                ],
              },
            },
          ],
        },
        'stories' => {
          'data': [
            for (final (id, hour) in [('s1', '09'), ('s2', '11')])
              {
                'id': id,
                'media_type': 'IMAGE',
                'caption': 'Story $id',
                'timestamp': '2026-12-26T$hour:00:00+0000',
              },
          ],
        },
        _ => {
          'error': {'code': 1},
        },
      }),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

InstagramController fixtureController(
  FakeInstagram provider,
  MemoryStore store, {
  DateTime Function()? clock,
}) => InstagramController(
  api: InstagramApiClient(
    dio: Dio()..httpClientAdapter = provider,
    clock: clock ?? () => fixtureNow,
  ),
  store: store,
  clock: clock ?? () => fixtureNow,
);

const fixtureSession = InstagramSession(
  access: InstagramAccess.instagram,
  token: fixtureToken,
  accountId: '17',
  username: 'own.profile',
);
