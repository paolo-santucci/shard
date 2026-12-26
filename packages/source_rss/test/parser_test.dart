import 'package:html/parser.dart' as html;
import 'package:shard_core/shard_core.dart';
import 'package:shard_source_rss/shard_source_rss.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3);
  final url = Uri.parse('https://example.org/rss');

  test('RSS imports ordinary response, deduplicates, resolves relative URLs', () {
    final page = parseFeed('''
<rss version="2.0"><channel><title>Example</title>
<item><guid>1</guid><title>First</title><link>/a</link></item>
<item><guid>2</guid><title>Updated</title><link>/a</link></item>
<item><guid>3</guid><title>Second</title></item>
</channel></rss>''', url, now);
    expect(page.sourceType, SourceType.rss);
    expect(page.items.length, 2);
    expect(page.items.first.title, 'Updated');
    expect(page.items.first.url.toString(), 'https://example.org/a');
    expect(plainFeedText('<p>Text</p><script>hidden</script>'), 'Text');
  });

  test('RSS date offset is preserved as UTC', () {
    final page = parseFeed('''
<rss><channel><title>Example</title><item><guid>1</guid>
<pubDate>Thu, 03 Dec 2026 12:00:00 +0100</pubDate>
</item></channel></rss>''', url, now);
    expect(page.items.single.publishedAt, DateTime.utc(2026, 12, 3, 11));
  });

  test('Atom retains stable video identity from YouTube feed', () {
    final page = parseFeed('''
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:yt="http://www.youtube.com/xml/schemas/2015">
<title>Example Channel</title><entry><id>yt:video:abcdefghijk</id>
<yt:videoId>abcdefghijk</yt:videoId><title>Video</title>
<published>2026-12-03T10:00:00Z</published></entry></feed>''',
      Uri.parse('https://www.youtube.com/feeds/videos.xml?channel_id=UC1234567890123456789012'),
      now,
    );
    expect(page.sourceType, SourceType.youtube);
    expect(page.items.single.id, 'youtube:abcdefghijk');
    expect(page.items.single.kind, ContentKind.video);
  });

  test('rejects DTD and unsupported root', () {
    expect(
      () => parseFeed('<!DOCTYPE rss><rss/>', url, now),
      throwsA(isA<SourceFailure>()),
    );
    expect(() => parseFeed('<html/>', url, now), throwsA(isA<SourceFailure>()));
  });

  test('channel resolver supports IDs but does not guess handles', () {
    const id = 'UC1234567890123456789012';
    expect(youtubeChannelFeed(id)?.queryParameters['channel_id'], id);
    expect(
      youtubeChannelFeed('https://www.youtube.com/channel/$id'),
      youtubeChannelFeed(id),
    );
    expect(
      youtubeChannelFeed('https://m.youtube.com/channel/$id/videos?si=x'),
      youtubeChannelFeed(id),
    );
    expect(youtubeChannelFeed('@example'), isNull);
  });
  test('Retry-After supports delta and date; invalid values are ignored', () {
    expect(parseRetryAfter('60', now), now.add(const Duration(seconds: 60)));
    expect(parseRetryAfter('Thu, 03 Dec 2026 01:00:00 GMT', now),
      DateTime.utc(2026, 12, 3, 1));
    expect(parseRetryAfter('invalid', now), isNull);
  });

  test('only matching explicit YouTube Shorts links classify Shorts', () {
    FeedPage page(String link) => parseFeed('''
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:yt="http://www.youtube.com/xml/schemas/2015">
<title>Example</title><entry><id>yt:video:abcdefghijk</id>
<yt:videoId>abcdefghijk</yt:videoId><title>Video</title>
<link rel="alternate" href="$link"/></entry></feed>''',
      Uri.parse('https://www.youtube.com/feeds/videos.xml?channel_id=UC1234567890123456789012'),now);
    expect(page('https://www.youtube.com/shorts/abcdefghijk').items.single.kind,ContentKind.shortVideo);
    expect(page('https://www.youtube.com/watch?v=abcdefghijk').items.single.kind,ContentKind.video);
    expect(page('https://example.test/shorts/abcdefghijk').items.single.kind,ContentKind.video);
    expect(page('https://www.youtube.com/shorts/zyxwvutsrqp').items.single.kind,ContentKind.video);
  });

  test('Media RSS preserves description and safe declared images, not video enclosures', () {
    final page=parseFeed('''
<rss xmlns:m="http://search.yahoo.com/mrss/" xmlns:fake="https://invalid.test/">
<channel><title>Media fixture</title><item><guid>1</guid><title>Media</title>
<m:group><m:description>Plain &lt;tag&gt; text</m:description>
<m:thumbnail url="/photo.png"/><m:thumbnail url="/photo.png"/>
<m:content url="/image.jpg" type="image/jpeg"/>
<m:content url="/movie.mp4" type="video/mp4"/>
<m:thumbnail url="javascript:alert(1)"/>
<fake:thumbnail url="/foreign.png"/>
</m:group></item></channel></rss>''',url,now);
    final content=page.items.single.feedContent;
    expect(content,contains('Plain &lt;tag&gt; text'));
    final images=html.parseFragment(content).querySelectorAll('img');
    expect(images.map((image)=>image.attributes['src']),[
      'https://example.org/photo.png','https://example.org/image.jpg',
    ]);
    expect(content,isNot(contains('movie.mp4')));
    expect(content,isNot(contains('javascript:')));
    expect(content,isNot(contains('foreign.png')));
  });

  test('plain multi-line YouTube descriptions keep their line breaks', () {
    final page = parseFeed(
      '''
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:m="http://search.yahoo.com/mrss/">
<title>Fixture</title><entry><id>one</id><title>One</title>
<m:group><m:description>First &lt;line&gt;
Second</m:description></m:group></entry></feed>''',
      url,
      now,
    );
    expect(page.items.single.feedContent, 'First &lt;line&gt;<br>Second');
  });

  test(
    'Atom preserves XHTML and escapes literal text without following src',
    () {
      final page = parseFeed(
        '''
<feed xmlns="http://www.w3.org/2005/Atom"><title>Atom</title>
<entry><id>one</id><title>One</title><content type="xhtml">
<div xmlns="http://www.w3.org/1999/xhtml"><p>Rich <b>text</b></p></div>
</content></entry>
<entry><id>two</id><title>Two</title><content type="text">&lt;literal&gt;</content></entry>
<entry><id>three</id><title>Three</title><content src="/external"/><summary>Fallback</summary></entry>
</feed>''',url,now);
    expect(page.items[0].feedContent,contains('<b>text</b>'));
    expect(page.items[1].feedContent,contains('&lt;literal&gt;'));
    expect(page.items[2].feedContent,'Fallback');
  });
}
