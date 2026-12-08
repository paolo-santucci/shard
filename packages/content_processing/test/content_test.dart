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

  test('reader preserves table structure, ordered lists and code whitespace', () {
    final content=formatFeedContent(
      '<p>First</p><p>Second</p><table><tr><th>Title</th><th>Value</th></tr>'
      '<tr><td>A</td><td>12</td></tr></table><ol start="3"><li>Three</li><li>Four</li></ol>'
      '<p><code>a \x60 b</code></p><pre>line 1\n\n\nline 4</pre>',uri);
    expect(content.plainText,contains('First Second'));
    expect(content.markdown,contains('| Title | Value |\n| --- | --- |\n| A | 12 |'));
    expect(content.markdown,contains('3. Three\n4. Four'));
    expect(content.markdown,contains('\x60\x60 a \x60 b \x60\x60'));
    expect(content.markdown,contains('line 1\n\n\nline 4'));
  });
}
