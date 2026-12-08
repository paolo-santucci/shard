import 'dart:typed_data';
import 'package:shard_sync/shard_sync.dart';
import 'package:test/test.dart';

void main() {
  test('content addressed text roundtrips and rejects wrong hash', () async {
    final blob = SyncBlob('Testo italiano. ' * 5000);
    final copy = await SyncBlob.decode(blob.encode(),blob.hash);
    expect(copy.text,blob.text);
    expect(SyncBlob.pathFor(blob.hash),startsWith('blobs/'));
    await expectLater(SyncBlob.decode(blob.encode(),'0'*64),throwsFormatException);
    expect(() => SyncBlob.pathFor('../unsafe'),throwsFormatException);
    await expectLater(SyncBlob.decode(Uint8List(1024*1024+1),blob.hash),throwsFormatException);
  });
}
