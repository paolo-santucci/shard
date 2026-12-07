import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:shard_media/shard_media.dart';
import 'package:test/test.dart';

void main() {
  test('cache reads valid raster bytes and clears only managed files', () async {
    final root=await Directory.systemTemp.createTemp('shard-media-');
    addTearDown(()=>root.delete(recursive:true));
    final uri=Uri.parse('https://example.org/a.png');
    final key=sha256.convert(uri.toString().codeUnits).toString();
    final bytes=[137,80,78,71,13,10,26,10,0,0,0,0];
    await File(root.path+'/$key.png').writeAsBytes(bytes);
    final protected=File(root.path+'/unmanaged.txt');
    await protected.writeAsString('keep');
    final cache=MediaCache(root);
    expect((await cache.read(uri))?.extension,'png');
    expect(await cache.usage(),bytes.length);
    await cache.clear();
    expect(await cache.read(uri),isNull);
    expect(await protected.exists(),isTrue);
  });
}
