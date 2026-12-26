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

  test('Instagram share links lose their tracking parameters', () {
    expect(
      instagramProfile(
        'https://www.instagram.com/example?igsh=abc&utm_source=qr#x',
      ).toString(),
      'https://www.instagram.com/example/',
    );
  });

  test('provider addresses may omit the scheme, other input is unchanged', () {
    expect(
      completeSourceInput(' www.instagram.com/example '),
      'https://www.instagram.com/example',
    );
    expect(
      completeSourceInput('youtube.com/@Example'),
      'https://youtube.com/@Example',
    );
    for (final value in [
      '@Example',
      'example.org/feed',
      'https://youtube.com/x',
      'youtube.com.evil.test/x',
    ]) {
      expect(completeSourceInput(value), value);
    }
  });

  test('Instagram bookmarks accept profiles only', () {
    expect(instagramProfile('https://instagram.com/Example.Name/').toString(),
      'https://www.instagram.com/example.name/');
    for (final value in [
      'https://instagram.com/p/123/',
      'https://instagram.com/accounts/',
      'https://instagram.com/stories/example/',
      'https://instagram.com/reels/',
      'https://instagram.com.evil.example/example/',
      'http://instagram.com/example/',
    ]) {
      expect(instagramProfile(value), isNull);
    }
  });
}
