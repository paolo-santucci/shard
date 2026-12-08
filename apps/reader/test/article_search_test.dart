import 'package:flutter_test/flutter_test.dart';
import 'package:shard_reader/article_search.dart';

void main() {
  test('literal article search is case insensitive, bounded and preserves original text', () {
    final matches=articleMatches('First [a]. Second [A].','[a]');
    expect(matches.map((m)=>m.match),['[a]','[A]']);
    expect(articleMatches('text','.*'),isEmpty);
    expect(articleMatches('word '*1000,'word'),hasLength(500));
    expect(articleMatches('text',''),isEmpty);
    expect(readingMinutes('word '*221),2);
    expect(readingMinutes(''),0);
  });
}
