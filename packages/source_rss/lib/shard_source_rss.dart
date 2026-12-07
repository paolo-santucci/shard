// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;
import 'package:shard_core/shard_core.dart';
import 'package:xml/xml.dart';

const maxFeedBytes = 4 * 1024 * 1024;

/// Plain-text preview only. Never render remote markup in a privileged WebView.
String plainFeedText(String input) {
  final fragment = html.parseFragment(input);
  for (final element in fragment.querySelectorAll('script, style, iframe')) {
    element.remove();
  }
  return (fragment.text ?? '').trim();
}

XmlElement? _child(XmlElement node, String name) {
  for (final child in node.childElements) {
    if (child.name.local == name) return child;
  }
  return null;
}

String? _text(XmlElement node, String name) {
  final value = _child(node, name)?.innerText.trim();
  return value == null || value.isEmpty ? null : value;
}

DateTime? _date(String? value) {
  if (value == null) return null;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toUtc();
  final match = RegExp(
    r'^(?:[A-Za-z]{3},\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2})(?::(\d{2}))?\s+(GMT|UTC|[+-]\d{4})$',
    caseSensitive: false,
  ).firstMatch(value.trim());
  if (match == null) return null;
  const months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun',
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];
  final month = months.indexOf(match[2]!.toLowerCase()) + 1;
  if (month == 0) return null;
  final time = DateTime.utc(
    int.parse(match[3]!),
    month,
    int.parse(match[1]!),
    int.parse(match[4]!),
    int.parse(match[5]!),
    int.parse(match[6] ?? '0'),
  );
  final offset = match[7]!;
  if (offset.length != 5) return time;
  final minutes =
      int.parse(offset.substring(1, 3)) * 60 +
      int.parse(offset.substring(3, 5));
  return time.subtract(
    Duration(minutes: offset.startsWith('-') ? -minutes : minutes),
  );
}

Uri? _link(XmlElement item, Uri base) {
  for (final node in item.childElements.where((e) => e.name.local == 'link')) {
    final rel = node.getAttribute('rel');
    if (rel != null && rel != 'alternate') continue;
    final value = webUri(node.getAttribute('href') ?? node.innerText, base: base);
    if (value != null) return value;
  }
  return null;
}

/// RSS 0.9x/2.0, RDF and Atom structural parser. No article prefetch.
FeedPage parseFeed(String xml, Uri feedUrl, DateTime now) {
  if (utf8.encode(xml).length > maxFeedBytes ||
      RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(xml)) {
    throw const SourceFailure(FailureType.malformedResponse);
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xml);
  } on XmlParserException {
    throw const SourceFailure(FailureType.malformedResponse);
  }
  final root = document.rootElement;
  final atom = root.name.local == 'feed';
  final rdf = root.name.local == 'RDF';
  if (!atom && !rdf && root.name.local != 'rss') {
    throw const SourceFailure(FailureType.unsupportedContent);
  }
  final channel = atom ? root : _child(root, 'channel');
  if (channel == null) {
    throw const SourceFailure(FailureType.malformedResponse);
  }
  final container = rdf ? root : channel;
  final youtube = feedUrl.host == 'www.youtube.com' &&
      feedUrl.path == '/xml/feeds/videos.xml';
  final type = youtube
      ? SourceType.youtube
      : atom
      ? SourceType.atom
      : SourceType.rss;
  final items = <String, FeedItem>{};
  for (final node in container.childElements) {
    if (node.name.local != (atom ? 'entry' : 'item')) continue;
    final link = _link(node, feedUrl);
    final external = _text(node, atom ? 'id' : 'guid') ?? link?.toString();
    if (external == null) continue;
    final videoId = youtube ? _text(node, 'videoId') : null;
    if (youtube &&
        (videoId == null || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId))) {
      continue;
    }
    final id = videoId == null
        ? stableArticleId(feedUrl, external, link)
        : 'youtube:$videoId';
    final content = _text(node, 'encoded') ??
        _text(node, 'content') ??
        _text(node, 'description') ??
        _text(node, 'summary') ??
        '';
    final authorNode = _child(node, 'author');
    items[id] = FeedItem(
      id: id,
      externalId: external,
      title: plainFeedText(_text(node, 'title') ?? external),
      kind: youtube ? ContentKind.video : ContentKind.article,
      url: videoId == null
          ? link
          : Uri.https('www.youtube.com', '/watch', {'v': videoId}),
      publishedAt: _date(
        _text(node, 'published') ??
            _text(node, 'pubDate') ??
            _text(node, 'date') ??
            _text(node, 'updated'),
      ),
      fetchedAt: now.toUtc(),
      feedContent: content,
      author: authorNode == null
          ? _text(node, 'creator')
          : _text(authorNode, 'name') ?? authorNode.innerText.trim(),
    );
  }
  return FeedPage(
    title: plainFeedText(_text(channel, 'title') ?? feedUrl.host),
    sourceType: type,
    items: items.values,
  );
}

Uri? youtubeChannelFeed(String input) {
  final uri = webUri(input);
  final id = uri != null &&
          (uri.host == 'youtube.com' || uri.host == 'www.youtube.com') &&
          uri.pathSegments.length == 2 &&
          uri.pathSegments.first == 'channel'
      ? uri.pathSegments.last
      : input.trim();
  if (!RegExp(r'^UC[A-Za-z0-9_-]{22}$').hasMatch(id)) return null;
  return Uri.https('www.youtube.com', '/xml/feeds/videos.xml', {'channel_id': id});
}

/// Explicit foreground spike only. No cookie store, credentials, automatic
/// redirects, retry, polling or article prefetch.
final class PublicFeedClient {
  PublicFeedClient({Dio? dio})
    : _dio = dio ??
          Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: false,
            responseType: ResponseType.stream,
            validateStatus: (status) => status == 200,
          ));

  final Dio _dio;

  Future<FeedPage> fetch(Uri uri, CancelToken token) async {
    if (webUri(uri.toString()) == null) {
      throw const SourceFailure(FailureType.unsupportedContent);
    }
    try {
      return await _fetch(uri, token).timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          token.cancel();
          throw const SourceFailure(FailureType.timeout);
        },
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const SourceFailure(FailureType.cancelled);
      }
      if (error.response?.statusCode == 429) {
        throw const SourceFailure(FailureType.rateLimited);
      }
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        throw const SourceFailure(FailureType.accessDenied);
      }
      throw const SourceFailure(FailureType.networkUnavailable);
    } on FormatException {
      throw const SourceFailure(FailureType.malformedResponse);
    }
  }

  Future<FeedPage> _fetch(Uri uri, CancelToken token) async {
    final result = await _dio.getUri<ResponseBody>(
      uri,
      cancelToken: token,
      options: Options(followRedirects: false, responseType: ResponseType.stream),
    );
    final body = result.data;
    if (body == null) throw const SourceFailure(FailureType.malformedResponse);
    final bytes = <int>[];
    await for (final chunk in body.stream.timeout(const Duration(seconds: 15))) {
      if (token.isCancelled) {
        throw const SourceFailure(FailureType.cancelled);
      }
      if (bytes.length + chunk.length > maxFeedBytes) {
        token.cancel();
        throw const SourceFailure(FailureType.malformedResponse);
      }
      bytes.addAll(chunk);
    }
    return parseFeed(utf8.decode(bytes), uri, DateTime.now().toUtc());
  }

  void close() => _dio.close(force: true);
}
