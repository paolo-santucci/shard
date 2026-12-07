import 'package:shard_core/shard_core.dart';
import 'package:test/test.dart';

void main() {
  test('web URI accepts relative links and rejects credentials and scripts', () {
    final base = Uri.parse('https://example.org/feed');
    expect(webUri('/article', base: base).toString(),
        'https://example.org/article');
    expect(webUri('javascript:alert(1)'), isNull);
    expect(webUri('https://user:password@example.org/'), isNull);
    expect(webUri('file:///etc/passwd'), isNull);
  });

  test('article identity preserves query but ignores fragment', () {
    final a = Uri.parse('https://a.example/feed');
    final b = Uri.parse('https://b.example/feed');
    final one = Uri.parse('https://example.org/x?a=1#one');
    final two = Uri.parse('https://example.org/x?a=1#two');
    expect(stableArticleId(a, 'a', one), stableArticleId(b, 'b', two));
    expect(
      stableArticleId(a, 'a', one),
      isNot(stableArticleId(a, 'a', Uri.parse('https://example.org/x?a=2'))),
    );
    expect(stableArticleId(a, 'same', null),
        isNot(stableArticleId(b, 'same', null)));
  });
}
