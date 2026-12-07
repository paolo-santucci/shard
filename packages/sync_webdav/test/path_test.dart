import 'package:shard_sync_webdav/shard_sync_webdav.dart';
import 'package:test/test.dart';

void main() {
  test('confines paths to a configured HTTPS collection', () {
    final adapter = WebDavStorage(
      root: Uri.parse('https://example.org/dav/reader-sync/'),
      username: 'test', password: 'fixture',
    );
    addTearDown(adapter.close);
    expect(adapter.urlFor('events/linux/0001.json.gz').toString(),
      'https://example.org/dav/reader-sync/events/linux/0001.json.gz');
    expect(() => adapter.urlFor('../outside'), throwsFormatException);
    expect(() => adapter.urlFor('events/%2e%2e'), throwsFormatException);
    expect(() => WebDavStorage(root: Uri.parse('http://example.org/dav/'),
      username: 'test', password: 'fixture'), throwsFormatException);
  });
}
