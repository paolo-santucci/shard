import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:shard_media/shard_media.dart';
import 'package:test/test.dart';

void main() {
  test(
    're-signed Instagram addresses share one cached file, others do not',
    () {
      Uri u(String value) => Uri.parse(value);
      expect(
        cacheIdentity(u('https://scontent-a.cdninstagram.com/v/1.jpg?oe=1')),
        cacheIdentity(u('https://scontent-b.cdninstagram.com/v/1.jpg?oe=2')),
      );
      expect(
        cacheIdentity(u('https://scontent-a.cdninstagram.com/v/1.jpg')),
        isNot(cacheIdentity(u('https://scontent-a.cdninstagram.com/v/2.jpg'))),
      );
      for (final value in [
        'https://example.org/a.png?v=1',
        'https://evilcdninstagram.com/a.png?v=1',
        'http://x.fbcdn.net/a.png?v=1',
      ]) {
        expect(cacheIdentity(u(value)), value);
      }
    },
  );

  test(
    'cache reads valid raster bytes and clears only managed files',
    () async {
      final root = await Directory.systemTemp.createTemp('shard-media-');
      addTearDown(() => root.delete(recursive: true));
      final uri = Uri.parse('https://example.org/a.png');
      final key = sha256.convert(uri.toString().codeUnits).toString();
      final bytes = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0];
      await File(root.path + '/$key.png').writeAsBytes(bytes);
      final protected = File(root.path + '/unmanaged.txt');
      await protected.writeAsString('keep');
      final cache = MediaCache(root);
      expect((await cache.read(uri))?.extension, 'png');
      expect(await cache.usage(), bytes.length);
      await cache.clear();
      expect(await cache.read(uri), isNull);
      expect(await protected.exists(), isTrue);
    },
  );
}
