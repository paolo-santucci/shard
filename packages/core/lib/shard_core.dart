// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:crypto/crypto.dart';

enum SourceType { rss, atom, youtube, instagram }

enum ContentKind { article, video, image, carousel, reel, story }

enum FailureType {
  networkUnavailable,
  timeout,
  accessDenied,
  rateLimited,
  resourceNotFound,
  transientServerError,
  malformedResponse,
  unsupportedContent,
  cancelled,
  storageError,
}

final class SourceFailure implements Exception {
  const SourceFailure(this.type, {this.retryAfter});

  final FailureType type;
  final DateTime? retryAfter;

  @override
  String toString() => 'SourceFailure(' + type.name + ')';
}

/// Accept only HTTP(S) links without embedded credentials.
Uri? webUri(String? raw, {Uri? base}) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    final parsed = Uri.parse(raw.trim());
    final uri = base == null ? parsed : base.resolveUri(parsed);
    if (!uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    return uri;
  } on FormatException {
    return null;
  }
}

/// Conservative identity: preserve query, path and scheme, drop fragments.
/// Verified canonical URL and alias reconciliation are later tasks.
String stableArticleId(Uri feed, String guid, Uri? link) {
  final identity = link == null
      ? 'feed:' + feed.removeFragment().toString() + ':$guid'
      : 'url:' + link.removeFragment().toString();
  return 'article:' + sha256.convert(utf8.encode(identity)).toString();
}

final class Subscription {
  const Subscription({
    required this.id,
    required this.url,
    required this.type,
    required this.name,
    this.enabled = true,
  });

  final String id;
  final Uri url;
  final SourceType type;
  final String name;
  final bool enabled;
}

final class FeedItem {
  const FeedItem({
    required this.id,
    required this.externalId,
    required this.title,
    required this.kind,
    required this.fetchedAt,
    this.url,
    this.publishedAt,
    this.feedContent = '',
    this.author,
  });

  final String id;
  final String externalId;
  final String title;
  final ContentKind kind;
  final Uri? url;
  final DateTime? publishedAt;
  final DateTime fetchedAt;
  final String feedContent;
  final String? author;
}

final class FeedPage {
  FeedPage({
    required this.title,
    required this.sourceType,
    required Iterable<FeedItem> items,
  }) : items = List.unmodifiable(items);

  final String title;
  final SourceType sourceType;
  final List<FeedItem> items;
}

final class RefreshContext {
  const RefreshContext({
    required this.now,
    required this.isCancelled,
    this.etag,
    this.lastModified,
  });

  final DateTime now;
  final bool Function() isCancelled;
  final String? etag;
  final String? lastModified;
}

abstract interface class FeedSource {
  SourceType get type;

  Future<FeedPage> fetchItems(
    Subscription subscription,
    RefreshContext context,
  );
}

final class UserItemState {
  const UserItemState({
    this.read = false,
    this.saved = false,
    this.exported = false,
  });

  final bool read;
  final bool saved;
  final bool exported;
}
