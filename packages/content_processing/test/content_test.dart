import 'package:shard_content_processing/shard_content_processing.dart';
import 'package:test/test.dart';

void main() {
  final uri = Uri.parse('https://example.org/article');

  test('extracts article and drops active markup', () {
    final result = extractArticle(
      '<head><link rel="canonical" href="/canonical"></head>'
      '<article><h2>Heading</h2><p>' + ('Visible text. ' * 20) +
      '</p><script>secret()</script><a href="javascript:alert(1)">bad</a>'
      '<img src="/picture.png" alt="Photo"></article>', uri)!;
    expect(result.markdown, contains('## Heading'));
    expect(result.markdown, isNot(contains('secret()')));
    expect(result.markdown, isNot(contains('javascript:')));
    expect(result.images.single.toString(), 'https://example.org/picture.png');
    expect(result.canonicalUrl.toString(), 'https://example.org/canonical');
  });

  test('insufficient extraction is not claimed to be full', () {
    expect(extractArticle('<body>Login</body>', uri), isNull);
  });

  test('feed text is escaped and relative links resolved', () {
    final content = formatFeedContent(
      '<p>[[private]] &lt;script&gt;</p><a href="/page">Link</a>', uri);
    expect(content.markdown, contains(r'\[\[private\]\]'));
    expect(content.markdown, contains('[Link](https://example.org/page)'));
  });

  test('conflicting, foreign and body canonical hints are not trusted', () {
    final body='<article><p>'+('Visible text. '*20)+'</p></article>';
    for(final markup in [
      '<head><link rel="canonical" href="/one"><link rel="canonical" href="/two"></head>'+body,
      '<head><link rel="canonical" href="https://other.example/path"></head>'+body,
      '<head></head><body><link rel="canonical" href="/other">'+body+'</body>',
    ]) {
      expect(extractArticle(markup,uri)?.canonicalUrl,isNull);
    }
  });
}
