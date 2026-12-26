// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shard_core/shard_core.dart';

import 'social_content.dart';

export 'social_content.dart';

/// Released on 2026-07-29. Meta keeps each version for about two years.
const instagramApiVersion = 'v26.0';

/// The two official ways to authorize a personal reader.
///
/// [instagram] ("Instagram API with Instagram Login") reads only the account
/// that generated the token. [facebook] ("Instagram API with Facebook Login")
/// also reads other public professional profiles through Business Discovery.
/// Personal and private profiles of other people have no official API.
enum InstagramAccess {
  instagram('graph.instagram.com'),
  facebook('graph.facebook.com');

  const InstagramAccess(this.host);
  final String host;
}

/// Credentials of the single connected account. Keep only in secure storage.
final class InstagramSession {
  const InstagramSession({
    required this.access,
    required this.token,
    required this.accountId,
    required this.username,
  });

  final InstagramAccess access;
  final String token;
  final String accountId;
  final String username;

  Uri get profile => Uri.https('www.instagram.com', '/$username/');

  /// Whether the provider lets this session read posts of [profile].
  bool covers(Uri profile) =>
      access == InstagramAccess.facebook || profile == this.profile;

  Map<String, String> toJson() => {
    'access': access.name,
    'token': token,
    'accountId': accountId,
    'username': username,
  };

  /// Null for anything that was not written by [toJson].
  static InstagramSession? fromJson(Object? value) {
    if (value case {
      'access': final String access,
      'token': final String token,
      'accountId': final String accountId,
      'username': final String username,
    }) {
      final mode = InstagramAccess.values.asNameMap()[access];
      if (mode != null &&
          _token.hasMatch(token) &&
          _identifier.hasMatch(accountId) &&
          _username.hasMatch(username)) {
        return InstagramSession(
          access: mode,
          token: token,
          accountId: accountId,
          username: username,
        );
      }
    }
    return null;
  }

  @override
  String toString() => 'InstagramSession(${access.name})';
}

/// Stories live only in memory: no database row, export, backup or sync.
final class InstagramStory {
  const InstagramStory({
    required this.id,
    required this.username,
    required this.publishedAt,
    required this.media,
    this.caption = '',
    this.permalink,
  });

  final String id;
  final String username;
  final DateTime publishedAt;
  final SocialMedia media;
  final String caption;
  final Uri? permalink;

  DateTime get expiresAt => publishedAt.add(const Duration(hours: 24));
}

final _token = RegExp(r'^[A-Za-z0-9_\-.|]{20,1024}$');
final _identifier = RegExp(r'^[0-9]{1,32}$');
final _username = RegExp(r'^[a-z0-9._]{1,30}$');
final _shortcode = RegExp(r'^[A-Za-z0-9_-]{5,64}$');

const _maxResponseBytes = 2 * 1024 * 1024;
const _pageSize = 25;
const _rateLimitCooldown = Duration(hours: 1);

const _basicFields = 'id,caption,media_type,media_url,permalink,timestamp';
const _basicChildren = 'children{id,media_type,media_url}';
const _fullFields = '$_basicFields,media_product_type,thumbnail_url';
const _fullChildren = 'children{id,media_type,media_url,thumbnail_url}';

/// Read-only client of the official Instagram Platform. The token travels only
/// in the Authorization header, never in a URL. Redirects are refused, so it
/// cannot leave the two fixed provider hosts.
final class InstagramApiClient {
  InstagramApiClient({Dio? dio, DateTime Function()? clock})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 15),
            ),
          ),
      _clock = clock ?? DateTime.now;

  final Dio _dio;
  final DateTime Function() _clock;

  /// Exchange a user-generated token for the accounts it can read as. One
  /// result with [InstagramAccess.instagram]; one per linked Page otherwise.
  Future<List<InstagramSession>> connect(
    InstagramAccess access,
    String token,
    CancelToken cancel,
  ) async {
    if (!_token.hasMatch(token)) {
      throw const SourceFailure(FailureType.sessionExpired);
    }
    final Iterable<Object?> accounts;
    switch (access) {
      case InstagramAccess.instagram:
        final body = await _get(access, token, '/me', {
          'fields': 'user_id,username',
        }, cancel);
        // The reference documents a data array; live versions answer flat.
        accounts = _list(body['data']) ?? [body];
      case InstagramAccess.facebook:
        final body = await _get(access, token, '/me/accounts', {
          'fields': 'instagram_business_account{id,username}',
          'limit': '100',
        }, cancel);
        accounts = (_list(body['data']) ?? const []).map(
          (page) => page is Map ? page['instagram_business_account'] : null,
        );
    }
    final sessions = <InstagramSession>[];
    for (final account in accounts.whereType<Map<String, Object?>>()) {
      final session = InstagramSession.fromJson({
        'access': access.name,
        'token': token,
        'accountId': '${account['user_id'] ?? account['id']}',
        'username': '${account['username']}'.toLowerCase(),
      });
      if (session != null) sessions.add(session);
    }
    if (sessions.isEmpty) {
      throw const SourceFailure(FailureType.resourceNotFound);
    }
    return List.unmodifiable(sessions);
  }

  /// Latest posts of one profile, as returned by the provider without
  /// historical pagination.
  Future<FeedPage> fetchPosts(
    InstagramSession session,
    Uri profile,
    CancelToken cancel,
  ) async {
    if (instagramProfile(profile.toString()) != profile ||
        !session.covers(profile)) {
      throw const SourceFailure(FailureType.unsupportedContent);
    }
    final username = profile.pathSegments.first;
    final items = profile == session.profile
        ? await _ownMedia(session, 'media', cancel)
        : await _discover(session, username, cancel);
    final now = _clock().toUtc();
    return FeedPage(
      title: '@$username',
      sourceType: SourceType.instagram,
      items: items
          .map((item) => _post(item, username, now))
          .whereType<FeedItem>(),
    );
  }

  /// Active stories of the connected account, oldest first. The provider has
  /// no official access to the stories of other profiles.
  Future<List<InstagramStory>> fetchStories(
    InstagramSession session,
    CancelToken cancel,
  ) async {
    final now = _clock().toUtc();
    final stories = <InstagramStory>[];
    for (final item in await _ownMedia(session, 'stories', cancel)) {
      final id = item['id'];
      final publishedAt = _date(item['timestamp']);
      if (id is! String || publishedAt == null) continue;
      final story = InstagramStory(
        id: id,
        username: session.username,
        publishedAt: publishedAt,
        media: _media(item),
        caption: _string(item['caption']),
        permalink: webUri(_string(item['permalink'])),
      );
      if (story.expiresAt.isAfter(now)) stories.add(story);
    }
    stories.sort((a, b) => a.publishedAt.compareTo(b.publishedAt));
    return List.unmodifiable(stories);
  }

  Future<List<Map<String, Object?>>> _ownMedia(
    InstagramSession session,
    String edge,
    CancelToken cancel,
  ) async {
    final body = await _get(
      session.access,
      session.token,
      '/${session.accountId}/$edge',
      {
        'fields': edge == 'stories'
            ? _fullFields
            : '$_fullFields,$_fullChildren',
        'limit': '$_pageSize',
      },
      cancel,
    );
    return _mediaList(body);
  }

  Future<List<Map<String, Object?>>> _discover(
    InstagramSession session,
    String username,
    CancelToken cancel,
  ) async {
    Future<Map<String, Object?>> request(String fields) =>
        _get(session.access, session.token, '/${session.accountId}', {
          'fields':
              'business_discovery.username($username)'
              '{username,media.limit($_pageSize){$fields}}',
        }, cancel);

    Map<String, Object?> body;
    try {
      body = await request('$_fullFields,$_fullChildren');
    } on SourceFailure catch (failure) {
      // Business Discovery exposes fewer fields than an owned account and
      // rejects the whole query when one is unknown. Ask once for the basics.
      if (failure.type != FailureType.unsupportedContent) rethrow;
      body = await request('$_basicFields,$_basicChildren');
    }
    final discovered = body['business_discovery'];
    if (discovered is! Map<String, Object?>) {
      throw const SourceFailure(FailureType.resourceNotFound);
    }
    final media = discovered['media'];
    // A profile without posts omits the whole edge.
    return media == null ? const [] : _mediaList(media);
  }

  Future<Map<String, Object?>> _get(
    InstagramAccess access,
    String token,
    String path,
    Map<String, String> query,
    CancelToken cancel,
  ) async {
    final uri = Uri.https(access.host, '/$instagramApiVersion$path', query);
    try {
      return await _request(uri, token, cancel).timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          cancel.cancel();
          throw const SourceFailure(FailureType.timeout);
        },
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const SourceFailure(FailureType.cancelled);
      }
      throw SourceFailure(switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout => FailureType.timeout,
        _ => FailureType.networkUnavailable,
      });
    } on FormatException {
      throw const SourceFailure(FailureType.malformedResponse);
    }
  }

  Future<Map<String, Object?>> _request(
    Uri uri,
    String token,
    CancelToken cancel,
  ) async {
    final response = await _dio.getUri<ResponseBody>(
      uri,
      cancelToken: cancel,
      options: Options(
        headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
        followRedirects: false,
        maxRedirects: 0,
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
      ),
    );
    final status = response.statusCode ?? 0;
    final stream = response.data;
    if (stream == null) {
      throw const SourceFailure(FailureType.malformedResponse);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream.stream) {
      if (bytes.length + chunk.length > _maxResponseBytes) {
        cancel.cancel();
        throw const SourceFailure(FailureType.malformedResponse);
      }
      bytes.add(chunk);
    }
    if (status >= 500) {
      throw const SourceFailure(FailureType.transientServerError);
    }
    final body = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (body is! Map<String, Object?>) {
      throw const SourceFailure(FailureType.malformedResponse);
    }
    final error = body['error'];
    if (error is Map<String, Object?> || status != 200) {
      throw _failure(status, error);
    }
    return body;
  }

  /// Only numeric codes are inspected. Provider messages may quote the query
  /// or the token, so they are never kept, shown or logged.
  SourceFailure _failure(int status, Object? error) {
    final code = error is Map ? error['code'] : null;
    final subcode = error is Map ? error['error_subcode'] : null;
    if (status == 429 ||
        const {4, 17, 32, 613}.contains(code) ||
        (code is int && code >= 80000 && code < 80100)) {
      return SourceFailure(
        FailureType.rateLimited,
        retryAfter: _clock().toUtc().add(_rateLimitCooldown),
      );
    }
    return SourceFailure(switch (code) {
      190 || 102 => FailureType.sessionExpired,
      1 || 2 => FailureType.transientServerError,
      // Unknown username, or a personal account Business Discovery refuses.
      110 => FailureType.resourceNotFound,
      100 when subcode == 2207013 => FailureType.resourceNotFound,
      10 || 3 => FailureType.accessDenied,
      final int value when value >= 200 && value < 300 =>
        FailureType.accessDenied,
      _ =>
        status == 401 || status == 403
            ? FailureType.accessDenied
            : FailureType.unsupportedContent,
    });
  }

  void close() => _dio.close(force: true);
}

List<Object?>? _list(Object? value) => value is List ? value : null;

String _string(Object? value) => value is String ? value : '';

DateTime? _date(Object? value) => DateTime.tryParse(_string(value))?.toUtc();

/// HTTPS only: the provider never serves media over plain HTTP.
Uri? _file(Object? value) {
  final uri = webUri(_string(value));
  return uri?.scheme == 'https' ? uri : null;
}

List<Map<String, Object?>> _mediaList(Object? edge) {
  final data = edge is Map ? _list(edge['data']) : null;
  if (data == null) throw const SourceFailure(FailureType.malformedResponse);
  return data.whereType<Map<String, Object?>>().toList();
}

SocialMedia _media(Map<String, Object?> item) => item['media_type'] == 'VIDEO'
    ? SocialMedia(
        SocialMediaKind.video,
        url: _file(item['media_url']),
        poster: _file(item['thumbnail_url']),
      )
    : SocialMedia(SocialMediaKind.image, url: _file(item['media_url']));

/// Canonical post address without tracking parameters or the owner's name,
/// which can change. Null for anything that is not a post on Instagram.
Uri? _permalink(Object? value) {
  final uri = webUri(_string(value));
  if (uri == null ||
      !{'instagram.com', 'www.instagram.com'}.contains(uri.host)) {
    return null;
  }
  final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  if (parts.length < 2) return null;
  final [section, code] = parts.sublist(parts.length - 2);
  if (!{'p', 'reel', 'tv'}.contains(section) || !_shortcode.hasMatch(code)) {
    return null;
  }
  return Uri.https('www.instagram.com', '/$section/$code/');
}

FeedItem? _post(Map<String, Object?> item, String username, DateTime now) {
  final id = item['id'];
  if (id is! String || !_identifier.hasMatch(id)) return null;
  final permalink = _permalink(item['permalink']);
  final caption = _string(item['caption']).trim();
  final children = item['children'];
  final slides = item['media_type'] == 'CAROUSEL_ALBUM' && children != null
      ? _mediaList(children).map(_media)
      : [_media(item)];
  return FeedItem(
    // The public shortcode is shared by both access modes; media IDs are not
    // guaranteed to be. File addresses expire and never identify a post.
    id: permalink == null
        ? 'instagram:media:$id'
        : 'instagram:${permalink.pathSegments[1]}',
    externalId: id,
    title: _title(caption, username),
    kind: switch (item['media_type']) {
      'CAROUSEL_ALBUM' => ContentKind.carousel,
      'VIDEO' => ContentKind.reel,
      _ => ContentKind.image,
    },
    url: permalink,
    publishedAt: _date(item['timestamp']),
    fetchedAt: now,
    author: '@$username',
    feedContent: encodeSocialContent(
      SocialContent(caption: caption, media: slides),
      permalink: permalink,
    ),
  );
}

/// Posts have no title: use the first caption line, else the profile name.
String _title(String caption, String username) {
  final line = caption.split('\n').first.trim();
  if (line.isEmpty) return '@$username';
  final characters = line.runes;
  return characters.length <= 100
      ? line
      : '${String.fromCharCodes(characters.take(99)).trimRight()}…';
}
