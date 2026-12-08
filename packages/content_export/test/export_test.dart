import 'dart:io';
import 'dart:typed_data';
import 'package:shard_media/shard_media.dart';

import 'package:shard_content_export/shard_content_export.dart';
import 'package:test/test.dart';

void main() {
  final doc = ExportDocument(
    id: 'article:1', title: 'A / B', sourceName: 'Blog',
    source: ExportSource.rss, markdown: 'Body {{title}}',
    status: 'partial', tags: ['technology'],
  );

  test('frontmatter is escaped and template is single pass', () {
    final note = renderNote(doc, exportedAt: DateTime.utc(2026, 12, 3));
    expect(note, contains('content_status: "partial"'));
    expect(note, contains('Body {{title}}'));
    expect(note, contains('tags: ["rss","technology"]'));
  });

  test('direct export refuses collision, copies, rejects symlink', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    expect(first.relativePath, 'RSS/Blog - A _ B.md');
    final existing = File(vault.path + '/' + first.relativePath);
    await existing.writeAsString('User edit');
    await expectLater(exporter.write(doc), throwsA(isA<ExistingNote>()));
    final copy = await exporter.write(doc, policy: ExistingNotePolicy.copy);
    expect(copy.relativePath, isNot(first.relativePath));
    expect(await existing.readAsString(), 'User edit');
    await expectLater(exporter.write(doc, folder: '../outside'),
        throwsFormatException);
    await Link(vault.path + '/Unsafe').create('/tmp');
    await expectLater(exporter.write(doc, folder: 'Unsafe'),
        throwsA(isA<FileSystemException>()));
  });
  test('copies only explicitly authorized cached images and deduplicates', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final imageUri = Uri.parse('https://example.test/a.png');
    final document = ExportDocument(
      id: 'article:2', title: 'Images', sourceName: 'Blog',
      source: ExportSource.rss, status: 'partial',
      markdown: '![one](https://example.test/a.png)\n![two](https://example.test/b.png)',
    );
    final image = CachedImage(Uint8List.fromList(
      [137,80,78,71,13,10,26,10,0,0,0,0]), 'png');
    final first = await exporter.write(document,
      authorizedImages: {imageUri: image});
    final note = await File(vault.path + '/' + first.relativePath).readAsString();
    expect(note, contains('![[Attachments/'));
    expect(note, contains('[two](https://example.test/b.png)'));
    await exporter.write(document, policy: ExistingNotePolicy.copy,
      authorizedImages: {imageUri: image});
    expect(await Directory(vault.path + '/Attachments').list().length, 1);
  });
  test('rejects invalid template and keeps source metadata', () {
    expect(() => validateTemplate('{{content}}'), throwsFormatException);
    expect(() => validateTemplate('{{frontmatter}}\n{{unknown}}\n{{content}}'),
      throwsFormatException);
    validateTemplate(defaultTemplate);
  });
}
