import 'dart:io';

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
}
