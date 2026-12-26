// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shard_core/shard_core.dart' show webUri;

enum SocialMediaKind { image, video }

/// One slide of a post or a story. [url] is null when the provider withholds
/// the file (for example licensed audio); the original post stays reachable.
final class SocialMedia {
  const SocialMedia(this.kind, {this.url, this.poster});

  final SocialMediaKind kind;
  final Uri? url;
  final Uri? poster;
}

final class SocialContent {
  SocialContent({required this.caption, required Iterable<SocialMedia> media})
    : media = List.unmodifiable(media);

  final String caption;
  final List<SocialMedia> media;
}

const _escape = HtmlEscape();

/// Store a post as ordinary feed markup, so search, offline reading, the image
/// cache and vault export need no Instagram-specific storage. The file address
/// of a video is kept only in a data attribute: generic renderers show the
/// poster and a link to [permalink], never a playable or exported stream.
String encodeSocialContent(SocialContent content, {Uri? permalink}) {
  final output = StringBuffer();
  if (content.caption.trim().isNotEmpty) {
    final lines = _escape.convert(content.caption.trim()).split('\n');
    output.write('<p>${lines.join('<br>')}</p>');
  }
  for (final media in content.media) {
    final url = _escape.convert(media.url?.toString() ?? '');
    switch (media.kind) {
      case SocialMediaKind.image:
        output.write(
          '<figure data-media="image"><img src="$url" alt="Image"></figure>',
        );
      case SocialMediaKind.video:
        final poster = media.poster == null
            ? ''
            : '<img src="${_escape.convert(media.poster.toString())}" alt="Image">';
        final link = permalink == null
            ? ''
            : '<p><a href="${_escape.convert(permalink.toString())}">Video</a></p>';
        output.write(
          '<figure data-media="video" data-src="$url">$poster$link</figure>',
        );
    }
  }
  return output.toString();
}

/// Read back what [encodeSocialContent] wrote. Slides keep the provider order.
SocialContent decodeSocialContent(String markup) {
  final fragment = html.parseFragment(markup);
  final media = <SocialMedia>[];
  for (final figure in fragment.querySelectorAll('figure[data-media]')) {
    final image = webUri(figure.querySelector('img')?.attributes['src']);
    media.add(
      figure.attributes['data-media'] == 'video'
          ? SocialMedia(
              SocialMediaKind.video,
              url: webUri(figure.attributes['data-src']),
              poster: image,
            )
          : SocialMedia(SocialMediaKind.image, url: image),
    );
    figure.remove();
  }
  final caption = StringBuffer();
  for (final node in fragment.querySelectorAll('p').expand((p) => p.nodes)) {
    caption.write(
      node is Element && node.localName == 'br' ? '\n' : node.text ?? '',
    );
  }
  return SocialContent(caption: caption.toString(), media: media);
}
