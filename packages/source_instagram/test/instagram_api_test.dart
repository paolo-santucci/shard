import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart';
import 'package:test/test.dart';

const token = 'synthetic-token-0123456789';
final now = DateTime.utc(2026, 12, 26, 12);
final other = Uri.parse('https://www.instagram.com/other.profile/');

const own = InstagramSession(
  access: InstagramAccess.instagram,
  token: token,
  accountId: '17800000000000001',
  username: 'own.profile',
);
const business = InstagramSession(
  access: InstagramAccess.facebook,
  token: token,
  accountId: '17800000000000001',
  username: 'own.profile',
);

/// Answers requests in order and records them.
class ScriptedAdapter implements HttpClientAdapter {
  ScriptedAdapter(this.replies);
  final List<(int, Object)> replies;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final (status, body) = replies[requests.length];
    requests.add(options);
    return ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      status,
    );
  }

  @override
  void close({bool force = false}) {}
}

(InstagramApiClient, ScriptedAdapter) client(List<(int, Object)> replies) {
  final adapter = ScriptedAdapter(replies);
  return (
    InstagramApiClient(
      dio: Dio()..httpClientAdapter = adapter,
      clock: () => now,
    ),
    adapter,
  );
}

Map<String, Object?> post(
  String type, {
  String id = '1',
  String? caption = 'Caption',
  String permalink = 'https://www.instagram.com/p/AbCdEf1/?x=1',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'media_type': type,
  'caption': ?caption,
  'permalink': permalink,
  'timestamp': '2026-12-25T10:00:00+0000',
  'media_url': 'https://cdn.test/$id.bin?sig=1',
  ...extra,
};

Matcher fails(FailureType type) =>
    throwsA(isA<SourceFailure>().having((f) => f.type, 'type', type));

void main() {
  test('own token connects once, with the token only in the header', () async {
    for (final body in [
      {'user_id': '17800000000000001', 'username': 'Own.Profile', 'id': '9'},
      {
        'data': [
          {'user_id': '17800000000000001', 'username': 'own.profile'},
        ],
      },
    ]) {
      final (api, adapter) = client([(200, body)]);
      final sessions = await api.connect(
        InstagramAccess.instagram,
        token,
        CancelToken(),
      );
      expect(sessions.single.accountId, '17800000000000001');
      expect(sessions.single.username, 'own.profile');
      final request = adapter.requests.single;
      expect(request.uri.host, 'graph.instagram.com');
      expect(request.uri.toString(), isNot(contains(token)));
      expect(request.headers['Authorization'], 'Bearer $token');
      expect(request.followRedirects, isFalse);
    }
  });

  test('Facebook token lists only Pages with a linked account', () async {
    final (api, adapter) = client([
      (
        200,
        {
          'data': [
            {'id': '1'},
            {
              'id': '2',
              'instagram_business_account': {'id': '17', 'username': 'a.b'},
            },
          ],
        },
      ),
    ]);
    final sessions = await api.connect(
      InstagramAccess.facebook,
      token,
      CancelToken(),
    );
    expect(sessions.single.username, 'a.b');
    expect(adapter.requests.single.uri.host, 'graph.facebook.com');
  });

  test('no linked account and malformed tokens fail before use', () async {
    final (api, adapter) = client([
      (200, {'data': <Object>[]}),
    ]);
    await expectLater(
      api.connect(InstagramAccess.facebook, token, CancelToken()),
      fails(FailureType.resourceNotFound),
    );
    await expectLater(
      api.connect(InstagramAccess.facebook, 'bad token\n', CancelToken()),
      fails(FailureType.sessionExpired),
    );
    expect(adapter.requests.length, 1);
  });

  test('posts keep stable identity, kinds and carousel order', () async {
    final (api, adapter) = client([
      (
        200,
        {
          'data': [
            post('IMAGE', caption: 'Title line\nMore text'),
            post(
              'VIDEO',
              id: '2',
              caption: null,
              permalink: 'https://www.instagram.com/own.profile/reel/ReelCode/',
              extra: {'thumbnail_url': 'https://cdn.test/poster.jpg'},
            ),
            post(
              'CAROUSEL_ALBUM',
              id: '3',
              permalink: 'https://evil.test/p/AbCdEf3/',
              extra: {
                'children': {
                  'data': [
                    {'id': '31', 'media_type': 'VIDEO'},
                    {
                      'id': '32',
                      'media_type': 'IMAGE',
                      'media_url': 'https://cdn.test/32.jpg',
                    },
                  ],
                },
              },
            ),
            {'media_type': 'IMAGE'},
          ],
        },
      ),
    ]);
    final page = await api.fetchPosts(own, own.profile, CancelToken());
    expect(
      adapter.requests.single.uri.path,
      endsWith('/${own.accountId}/media'),
    );
    expect(page.sourceType, SourceType.instagram);
    final [image, reel, carousel] = page.items;
    expect(image.id, 'instagram:AbCdEf1');
    expect(image.title, 'Title line');
    expect(image.url.toString(), 'https://www.instagram.com/p/AbCdEf1/');
    expect(image.publishedAt, DateTime.utc(2026, 12, 25, 10));
    expect(reel.id, 'instagram:ReelCode');
    expect(reel.kind, ContentKind.reel);
    expect(reel.title, '@own.profile');
    expect(
      decodeSocialContent(reel.feedContent).media.single.poster.toString(),
      'https://cdn.test/poster.jpg',
    );
    expect(carousel.id, 'instagram:media:3');
    expect(carousel.url, isNull);
    final slides = decodeSocialContent(carousel.feedContent).media;
    expect(slides.first.kind, SocialMediaKind.video);
    expect(slides.first.url, isNull);
    expect(slides.last.url.toString(), 'https://cdn.test/32.jpg');
  });

  test('other profiles need Business Discovery', () async {
    final (api, adapter) = client([
      (
        200,
        {
          'business_discovery': {
            'media': {
              'data': [post('IMAGE')],
            },
          },
        },
      ),
      (
        200,
        {
          'business_discovery': {'username': 'other.profile'},
        },
      ),
    ]);
    await expectLater(
      api.fetchPosts(own, other, CancelToken()),
      fails(FailureType.unsupportedContent),
    );
    expect(adapter.requests, isEmpty);
    final page = await api.fetchPosts(business, other, CancelToken());
    expect(page.items.single.author, '@other.profile');
    expect(
      adapter.requests.single.uri.queryParameters['fields'],
      startsWith('business_discovery.username(other.profile){'),
    );
    final empty = await api.fetchPosts(business, other, CancelToken());
    expect(empty.items, isEmpty);
  });

  test('an unsupported discovery field falls back to basics once', () async {
    final unknownField = (
      400,
      {
        'error': {'code': 100, 'message': token},
      },
    );
    final (api, adapter) = client([unknownField, unknownField]);
    await expectLater(
      api.fetchPosts(business, other, CancelToken()),
      fails(FailureType.unsupportedContent),
    );
    expect(adapter.requests.length, 2);
    expect(
      adapter.requests.last.uri.queryParameters['fields'],
      isNot(contains('thumbnail_url')),
    );
  });

  test('provider errors map to typed failures without provider text', () async {
    for (final (status, error, type) in [
      (400, {'code': 190}, FailureType.sessionExpired),
      (400, {'code': 4}, FailureType.rateLimited),
      (400, {'code': 80002}, FailureType.rateLimited),
      (400, {'code': 10}, FailureType.accessDenied),
      (400, {'code': 200}, FailureType.accessDenied),
      (400, {'code': 110}, FailureType.resourceNotFound),
      (
        400,
        {'code': 100, 'error_subcode': 2207013},
        FailureType.resourceNotFound,
      ),
      (400, {'code': 2}, FailureType.transientServerError),
    ]) {
      final (api, _) = client([
        (status, {'error': error}),
      ]);
      await expectLater(
        api.fetchPosts(business, other, CancelToken()),
        fails(type),
      );
    }
    for (final (status, body, type) in [
      (503, 'down', FailureType.transientServerError),
      (200, 'not json', FailureType.malformedResponse),
      (302, '{}', FailureType.unsupportedContent),
      (200, '{"data":{}}', FailureType.malformedResponse),
    ]) {
      final (api, _) = client([(status, body)]);
      await expectLater(
        api.fetchPosts(own, own.profile, CancelToken()),
        fails(type),
      );
    }
  });

  test('rate limits persist a cooldown', () async {
    final (api, _) = client([
      (
        400,
        {
          'error': {'code': 4},
        },
      ),
    ]);
    await expectLater(
      api.fetchPosts(own, own.profile, CancelToken()),
      throwsA(
        isA<SourceFailure>().having(
          (f) => f.retryAfter,
          'retryAfter',
          now.add(const Duration(hours: 1)),
        ),
      ),
    );
  });

  test('stories are oldest first and expire after 24 hours', () async {
    Map<String, Object?> story(String id, String time) => {
      'id': id,
      'media_type': 'IMAGE',
      'media_url': 'https://cdn.test/$id.jpg',
      'timestamp': time,
    };
    final (api, adapter) = client([
      (
        200,
        {
          'data': [
            story('3', '2026-12-26T11:00:00+0000'),
            story('2', '2026-12-26T09:00:00+0000'),
            story('1', '2026-12-25T11:59:00+0000'),
          ],
        },
      ),
    ]);
    final stories = await api.fetchStories(own, CancelToken());
    expect(stories.map((s) => s.id), ['2', '3']);
    expect(adapter.requests.single.uri.path, endsWith('/stories'));
  });

  test('sessions round-trip, reject foreign data and hide the token', () {
    final restored = InstagramSession.fromJson(
      jsonDecode(jsonEncode(business.toJson())),
    )!;
    expect(restored.toJson(), business.toJson());
    expect(restored.covers(other), isTrue);
    expect(own.covers(other), isFalse);
    expect(own.covers(own.profile), isTrue);
    expect(business.toString(), isNot(contains(token)));
    for (final value in [
      null,
      <String, String>{},
      {...own.toJson(), 'access': 'x'},
      {...own.toJson(), 'accountId': '../me'},
      {...own.toJson(), 'username': 'a/b'},
    ]) {
      expect(InstagramSession.fromJson(value), isNull);
    }
  });
}
