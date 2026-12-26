import 'package:shard_source_instagram/social_content.dart';
import 'package:test/test.dart';

void main() {
  test('caption lines, slide order and signed addresses survive storage', () {
    final image = Uri.parse('https://cdn.test/a.jpg?stp=x&_nc_sid=1');
    final video = Uri.parse('https://cdn.test/v.mp4?oe=1&oh=2');
    final poster = Uri.parse('https://cdn.test/p.jpg');
    final decoded = decodeSocialContent(
      encodeSocialContent(
        SocialContent(
          caption: 'First & <b>line</b>\n\nSecond',
          media: [
            SocialMedia(SocialMediaKind.image, url: image),
            SocialMedia(SocialMediaKind.video, url: video, poster: poster),
            const SocialMedia(SocialMediaKind.video),
          ],
        ),
        permalink: Uri.parse('https://www.instagram.com/p/AbCdE/'),
      ),
    );
    expect(decoded.caption, 'First & <b>line</b>\n\nSecond');
    expect(decoded.media.map((m) => m.kind), [
      SocialMediaKind.image,
      SocialMediaKind.video,
      SocialMediaKind.video,
    ]);
    expect(decoded.media[0].url, image);
    expect(decoded.media[1].url, video);
    expect(decoded.media[1].poster, poster);
    expect(decoded.media[2].url, isNull);
  });

  test('unsafe addresses are never decoded', () {
    final decoded = decodeSocialContent(
      '<figure data-media="video" data-src="javascript:alert(1)">'
      '<img src="file:///etc/passwd"></figure>',
    );
    expect(decoded.media.single.url, isNull);
    expect(decoded.media.single.poster, isNull);
  });
}
