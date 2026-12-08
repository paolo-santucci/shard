// SPDX-License-Identifier: AGPL-3.0-only
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shard_core/shard_core.dart';

class ArticleContent {
  const ArticleContent({
    required this.markdown,
    required this.plainText,
    required this.images,
    this.canonicalUrl,
  });

  final String markdown;
  final String plainText;
  final List<Uri> images;
  final Uri? canonicalUrl;
}

const _discard =
    'script,style,noscript,iframe,object,embed,form,nav,footer,aside,'
    'button,input,svg,template,video,audio,canvas,[hidden],[aria-hidden=true]';

String _clean(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Prevent remote HTML, Markdown directives and wiki-links from becoming
/// active markup in generated notes. Structural markup is emitted by us.
String escapeMarkdown(String value) => value.replaceAllMapped(
  RegExp(r'[\\\x60*_[\]<>#!|~]'),
  (match) => '\\' + match[0]!,
);

String _url(Uri uri) => uri.toString().replaceAll('(', '%28')
    .replaceAll(')', '%29').replaceAll('<', '%3C').replaceAll('>', '%3E');

/// Conservative article extraction. No script execution, authentication,
/// paywall circumvention or speculative canonical alias across origins.
ArticleContent? extractArticle(String markup, Uri pageUrl) {
  final doc = html.parse(markup);
  for (final element in doc.querySelectorAll(_discard)) {
    element.remove();
  }
  final candidates = doc.querySelectorAll('article, main, [role=main]');
  if (candidates.isEmpty) return null;
  final ordered = [...candidates]..sort(
    (a, b) => _clean(b.text).length.compareTo(_clean(a.text).length),
  );
  final candidate = ordered.first;
  final plain = _clean(candidate.text);
  // A minimum is only an extraction-quality heuristic, not evidence that
  // a publisher has made the entire article available.
  if (plain.length < 120) return null;
  // Ambiguous declarations and links injected into the article body are
  // not canonical evidence. Only a single same-origin head link is used.
  final declarations=doc.querySelectorAll('head link[rel=canonical]');
  final link=declarations.length==1
      ? webUri(declarations.single.attributes['href'],base:pageUrl) : null;
  final canonical=link!=null && link.origin==pageUrl.origin
      ? link.removeFragment() : null;
  return _render(candidate, pageUrl, canonicalUrl: canonical);
}

ArticleContent formatFeedContent(String markup, Uri pageUrl) {
  final doc = html.parseFragment(markup);
  for (final element in doc.querySelectorAll(_discard)) {
    element.remove();
  }
  final root = Element.tag('div');
  for (final node in doc.nodes.toList()) {
    root.append(node);
  }
  return _render(root, pageUrl);
}

ArticleContent _render(Element root, Uri base, {Uri? canonicalUrl}) {
  final images = <Uri>[];
  String render(Node node) {
    if (node is Text) return escapeMarkdown(node.text.replaceAll(RegExp(r'\s+'), ' '));
    if (node is! Element) return '';
    final tag = node.localName;
    if (tag == 'img') {
      final src = webUri(node.attributes['src'], base: base);
      if (src == null) return '';
      images.add(src);
      // Images are deliberately not hot-linked into the exported document.
      // The authorized attachment adapter can replace this textual marker.
      return '\n\n![' + escapeMarkdown(node.attributes['alt'] ?? 'Image') +
          '](' + _url(src) + ')\n\n';
    }
    if (tag == 'pre') {
      final text = node.text;
      final fence = '~' * (RegExp(r'~+').allMatches(text)
          .fold<int>(3, (max, m) => m[0]!.length >= max ? m[0]!.length + 1 : max));
      return '\n\n$fence\n$text\n$fence\n\n';
    }
    final content = node.nodes.map(render).join();
    if (tag != null && RegExp(r'^h[1-6]$').hasMatch(tag)) {
      return '\n\n' + ('#' * int.parse(tag.substring(1))) +
          ' ' + content.trim() + '\n\n';
    }
    switch (tag) {
      case 'a':
        final link = webUri(node.attributes['href'], base: base);
        return link == null ? content : '[' + content.trim() + '](' + _url(link) + ')';
      case 'strong':
      case 'b':
        return '**' + content.trim() + '**';
      case 'em':
      case 'i':
        return '*' + content.trim() + '*';
      case 'code':
        return content;
      case 'li':
        return '\n- ' + content.trim();
      case 'ul':
      case 'ol':
      case 'p':
      case 'section':
      case 'div':
      case 'article':
      case 'main':
      case 'figure':
      case 'figcaption':
        return '\n\n' + content.trim() + '\n\n';
      case 'blockquote':
        return '\n\n' + content.trim().split('\n').map((s) => '> ' + s).join('\n') + '\n\n';
      case 'br':
        return '\n';
      case 'tr':
        return '\n' + node.children.map((c) => _clean(c.text)).map(escapeMarkdown).join(' | ') + '\n';
      default:
        return content;
    }
  }

  return ArticleContent(
    markdown: render(root).replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
    plainText: _clean(root.text),
    images: List.unmodifiable(images.toSet()),
    canonicalUrl: canonicalUrl,
  );
}
