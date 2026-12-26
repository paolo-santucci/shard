// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:math';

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

const _mediaNamespace = 'http://search.yahoo.com/mrss/';
bool _isMedia(XmlElement node) => node.namespaceUri==_mediaNamespace;

XmlElement? _child(XmlElement node, String name) {
  for (final child in node.childElements) {
    if (child.name.local == name && !_isMedia(child)) return child;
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

String _atomContent(XmlElement? element) {
  if(element==null) return '';
  final type=element.getAttribute('type')??'text';
  if(element.getAttribute('src')!=null) return '';
  if(type=='xhtml') return element.innerXml;
  if(type=='html' || type=='text/html') return element.innerText;
  if(type=='text' || type=='text/plain') return const HtmlEscape().convert(element.innerText);
  return '';
}

/// Preserve only declared image previews, not playable media enclosures.
String _withMedia(XmlElement node, Uri base, String markup) {
  final media = node.descendants
      .whereType<XmlElement>()
      .where(_isMedia)
      .toList();
  if (media.isEmpty) return markup;
  var result = markup;
  if (result.trim().isEmpty) {
    final descriptions = media.where((e) => e.name.local == 'description');
    if (descriptions.isNotEmpty) {
      final description = descriptions.first;
      // YouTube puts multi-line plain text here; markup would join the lines.
      result = description.getAttribute('type') == 'html'
          ? description.innerText
          : const HtmlEscape()
                .convert(description.innerText.trim())
                .replaceAll('\n', '<br>');
    }
  }
  final existing=<Uri>{};
  for(final image in html.parseFragment(result).querySelectorAll('img')) {
    final uri=webUri(image.attributes['src'],base:base);
    if(uri!=null) existing.add(uri);
  }
  final appended=StringBuffer();
  var count=0;
  for(final element in media) {
    final name=element.name.local;
    final type=(element.getAttribute('type')??'').toLowerCase();
    final medium=(element.getAttribute('medium')??'').toLowerCase();
    if(name!='thumbnail' && !(name=='content' && (medium=='image' || type.startsWith('image/')))) continue;
    final uri=webUri(element.getAttribute('url'),base:base);
    if(uri==null || !existing.add(uri)) continue;
    appended.write('<p><img src="'+const HtmlEscape().convert(uri.toString())+'"></p>');
    if(++count>=12) break;
  }
  return result+appended.toString();
}

/// RSS 0.9x/2.0, RDF, Atom and Media RSS previews. No article prefetch.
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
      (feedUrl.path == '/feeds/videos.xml' || feedUrl.path == '/xml/feeds/videos.xml');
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
    final ordinary = atom
        ? _atomContent(_child(node,'content'))
        : _text(node,'encoded') ?? _text(node,'content') ?? _text(node,'description') ?? '';
    final content=_withMedia(node,feedUrl,ordinary.trim().isNotEmpty
        ? ordinary : atom ? _atomContent(_child(node,'summary')) : _text(node,'summary')??'');
    // Only an explicit provider Shorts permalink proves this classification.
    // A watch URL or short duration is not evidence of a standard video.
    final short = videoId != null && link != null &&
        link.scheme == 'https' && {'www.youtube.com','youtube.com'}.contains(link.host) &&
        link.pathSegments.length == 2 && link.pathSegments.first == 'shorts' &&
        link.pathSegments.last == videoId;
    final authorNode = _child(node, 'author');
    items[id] = FeedItem(
      id: id,
      externalId: external,
      title: plainFeedText(_text(node, 'title') ?? external),
      kind: youtube ? (short ? ContentKind.shortVideo : ContentKind.video) : ContentKind.article,
      url: videoId == null
          ? link
          : short ? Uri.https('www.youtube.com','/shorts/'+videoId) : Uri.https('www.youtube.com', '/watch', {'v': videoId}),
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

const youtubeHosts = {'youtube.com', 'www.youtube.com', 'm.youtube.com'};

/// A bare channel ID, or a channel address including any of its tabs.
Uri? youtubeChannelFeed(String input) {
  final uri = webUri(input);
  final id =
      uri != null &&
          youtubeHosts.contains(uri.host) &&
          uri.pathSegments.length >= 2 &&
          uri.pathSegments.first == 'channel'
      ? uri.pathSegments[1]
      : input.trim();
  if (!RegExp(r'^UC[A-Za-z0-9_-]{22}$').hasMatch(id)) return null;
  return Uri.https('www.youtube.com', '/feeds/videos.xml', {'channel_id': id});
}

final class FeedFetch {
  const FeedFetch(this.uri, this.page, this.etag, this.lastModified);
  final Uri uri;
  final FeedPage? page;
  final String? etag;
  final String? lastModified;
}

final class PublicDocument {
  const PublicDocument(this.uri, this.markup, this.contentType);
  final Uri uri;
  final String markup;
  final String contentType;
}

final class _Resource {
  const _Resource(this.uri, this.status, this.headers, this.text);
  final Uri uri;
  final int status;
  final Headers headers;
  final String text;
}

/// Foreground-only public HTTP client. Redirects are bounded and checked;
/// no cookies, credentials, TLS bypass, or permanent rate-limit retries.
final class PublicFeedClient {
  PublicFeedClient({Dio? dio})
    : _dio = dio ??
          Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: false,
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
          ));

  final Dio _dio;

  Future<FeedPage> fetch(Uri uri, CancelToken token) async {
    final result = await fetchConditional(uri, token);
    return result.page ?? (throw const SourceFailure(FailureType.malformedResponse));
  }

  Future<FeedFetch> fetchConditional(Uri uri, CancelToken token, {
    String? etag,
    String? lastModified,
    bool discover = false,
  }) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _fetchConditionalOnce(uri, token, etag: etag,
            lastModified: lastModified, discover: discover);
      } on SourceFailure catch (failure) {
        final retryable = failure.type == FailureType.timeout ||
            failure.type == FailureType.transientServerError ||
            failure.type == FailureType.networkUnavailable;
        if (!retryable || failure.retryAfter != null || attempt >= 2 ||
            token.isCancelled) rethrow;
        final delay = Duration(milliseconds: 2000 * (1 << attempt) +
            Random().nextInt(500));
        await Future.any<void>([
          Future<void>.delayed(delay),
          token.whenCancel.then<void>((_) {}),
        ]);
        if (token.isCancelled) {
          throw const SourceFailure(FailureType.cancelled);
        }
      }
    }
  }

  Future<FeedFetch> _fetchConditionalOnce(Uri uri, CancelToken token, {
    String? etag,
    String? lastModified,
    required bool discover,
  }) async {
    final conditional = <String, String>{
      if (etag != null) 'If-None-Match': etag,
      if (lastModified != null) 'If-Modified-Since': lastModified,
      'Accept': 'application/atom+xml, application/rss+xml, application/xml, text/xml, text/html;q=0.8',
    };
    var response = await _bounded(uri, token, conditional);
    if (response.status == 304) {
      return FeedFetch(response.uri, null, etag, lastModified);
    }
    final contentType = response.headers.value('content-type') ?? '';
    if (discover && contentType.toLowerCase().contains('text/html')) {
      final document = html.parse(response.text);
      Uri? discovered;
      for (final element in document.querySelectorAll('link[rel=alternate]')) {
        final type = element.attributes['type'] ?? '';
        if (!type.contains('rss+xml') && !type.contains('atom+xml')) continue;
        final candidate = webUri(element.attributes['href'], base: response.uri);
        if (candidate == null ||
            (response.uri.scheme == 'https' && candidate.scheme != 'https')) continue;
        discovered = candidate;
        break;
      }
      if (discovered == null) {
        throw const SourceFailure(FailureType.unsupportedContent);
      }
      response = await _bounded(discovered, token, {'Accept': conditional['Accept']!});
    }
    return FeedFetch(
      response.uri,
      parseFeed(response.text, response.uri, DateTime.now().toUtc()),
      response.headers.value('etag'),
      response.headers.value('last-modified'),
    );
  }

  Future<PublicDocument> fetchArticle(Uri uri, CancelToken token) async {
    final result = await _bounded(uri, token, {'Accept': 'text/html, application/xhtml+xml'});
    final type = result.headers.value('content-type')?.toLowerCase() ?? '';
    if (!type.contains('text/html') && !type.contains('application/xhtml+xml')) {
      throw const SourceFailure(FailureType.unsupportedContent);
    }
    return PublicDocument(result.uri, result.text, type);
  }

  Future<_Resource> _bounded(Uri uri, CancelToken token, Map<String, String> headers) async {
    if (webUri(uri.toString()) == null) {
      throw const SourceFailure(FailureType.unsupportedContent);
    }
    try {
      return await _request(uri, token, headers).timeout(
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
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        throw const SourceFailure(FailureType.timeout);
      }
      throw const SourceFailure(FailureType.networkUnavailable);
    } on TimeoutException {
      token.cancel();
      throw const SourceFailure(FailureType.timeout);
    } on FormatException {
      throw const SourceFailure(FailureType.malformedResponse);
    }
  }

  Future<_Resource> _request(Uri uri, CancelToken token, Map<String, String> headers) async {
    var current = uri;
    var requestHeaders = Map<String, String>.of(headers);
    for (var redirects = 0; redirects <= 5; redirects++) {
      if (token.isCancelled) throw const SourceFailure(FailureType.cancelled);
      final result = await _dio.getUri<ResponseBody>(
        current,
        cancelToken: token,
        options: Options(
          headers: requestHeaders,
          followRedirects: false,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
      final status = result.statusCode ?? 0;
      final body = result.data;
      if ([301, 302, 303, 307, 308].contains(status)) {
        if (body != null) await body.stream.listen((_) {}).cancel();
        final next = webUri(result.headers.value('location'), base: current);
        if (next == null || (current.scheme == 'https' && next.scheme != 'https')) {
          throw const SourceFailure(FailureType.accessDenied);
        }
        // Validators belong to the requested representation.
        requestHeaders = Map.of(requestHeaders)
          ..remove('If-None-Match')
          ..remove('If-Modified-Since');
        current = next;
        continue;
      }
      if (status == 304) {
        if (body != null) await body.stream.listen((_) {}).cancel();
        return _Resource(current, status, result.headers, '');
      }
      if (status != 200 || body == null) {
        if (body != null) await body.stream.listen((_) {}).cancel();
        if (status == 429) {
          throw SourceFailure(FailureType.rateLimited,
            retryAfter: parseRetryAfter(result.headers.value('retry-after'), DateTime.now()) ??
                DateTime.now().toUtc().add(const Duration(minutes: 15)));
        }
        if (status == 404 || status == 410) {
          throw const SourceFailure(FailureType.resourceNotFound);
        }
        if (status >= 500 && status <= 599) {
          throw SourceFailure(FailureType.transientServerError,
            retryAfter: parseRetryAfter(result.headers.value('retry-after'), DateTime.now()));
        }
        if (status == 401 || status == 403) {
          throw const SourceFailure(FailureType.accessDenied);
        }
        throw const SourceFailure(FailureType.unsupportedContent);
      }
      final bytes = <int>[];
      await for (final chunk in body.stream.timeout(const Duration(seconds: 15))) {
        if (token.isCancelled) throw const SourceFailure(FailureType.cancelled);
        if (bytes.length + chunk.length > maxFeedBytes) {
          token.cancel();
          throw const SourceFailure(FailureType.malformedResponse);
        }
        bytes.addAll(chunk);
      }
      return _Resource(current, status, result.headers, utf8.decode(bytes));
    }
    throw const SourceFailure(FailureType.malformedResponse);
  }

  void close() => _dio.close(force: true);
}

/// HTTP Retry-After accepts delta-seconds or an HTTP-date. Never shorten a
/// valid server-provided cooldown; malformed values use caller policy.
DateTime? parseRetryAfter(String? value, DateTime now) {
  if (value == null) return null;
  final seconds = int.tryParse(value.trim());
  if (seconds != null && seconds >= 0 && seconds <= 315360000) {
    return now.toUtc().add(Duration(seconds: seconds));
  }
  try {
    final date = HttpDate.parse(value).toUtc();
    return date.isAfter(now) ? date : now.toUtc();
  } on FormatException {
    return null;
  } on HttpException {
    return null;
  }
}
