import 'package:flutter_test/flutter_test.dart';
import 'package:shard_reader/player_pages.dart';

void main() {
  test('player bridge accepts bounded numbers only', () {
    expect((parsePlayerMessage('42')! as PlayerPosition).seconds, 42);
    expect((parsePlayerMessage('error:153')! as PlayerError).code, 153);
    expect((parsePlayerMessage('error')! as PlayerError).code, isNull);
    expect(parsePlayerMessage('error:file'), isA<VideoFileError>());
    for (final raw in [
      '',
      '-1',
      '1.5',
      '864001',
      '9999999',
      'error:',
      'error:x',
      '{"a":1}',
    ]) {
      expect(parsePlayerMessage(raw), isNull, reason: raw);
    }
  });

  test('site links leave the player, the player and its frames stay', () {
    for (final url in [
      'https://www.youtube.com/watch?v=abcdefghijk',
      'https://www.youtube.com/@Example',
      'https://www.youtube.com/',
      'https://youtu.be/abcdefghijk',
    ]) {
      expect(leavesYoutubePlayer(Uri.parse(url)), isTrue, reason: url);
    }
    for (final url in [
      'https://www.youtube.com/embed/abcdefghijk?start=3',
      'https://googleads.g.doubleclick.net/pagead',
      '$applicationOrigin/',
    ]) {
      expect(leavesYoutubePlayer(Uri.parse(url)), isFalse, reason: url);
    }
  });

  test('YouTube page is official, identified and never plays by itself', () {
    final page = youtubePlayerPage('abcdefghijk', startSeconds: -5);
    expect(page.baseUrl, 'https://org.shard.reader/');
    expect(page.html, contains('https://www.youtube.com/iframe_api'));
    expect(page.html, contains('autoplay:0'));
    expect(page.html, contains('start:0,'));
    expect(page.html, contains('strict-origin-when-cross-origin'));
    expect(() => youtubePlayerPage('"</script>'), throwsFormatException);
  });

  test('direct video page escapes addresses and waits for the user', () {
    final page = directVideoPage(
      Uri.parse('https://cdn.test/v.mp4?a=1&b=2'),
      poster: Uri.parse('https://cdn.test/p.jpg'),
    );
    expect(page.html, contains('src="https://cdn.test/v.mp4?a=1&amp;b=2"'));
    expect(page.html, contains('preload="none"'));
    expect(page.html, isNot(contains('autoplay')));
    expect(
      () => directVideoPage(Uri.parse('http://cdn.test/v.mp4')),
      throwsFormatException,
    );
  });
}
