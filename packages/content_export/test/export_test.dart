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
  test('pinned vault rejects a retargeted destination before reading or writing',
      () async {
    final parent = await Directory.systemTemp.createTemp('shard-vault-pin-');
    addTearDown(() => parent.delete(recursive: true));
    final firstVault = await Directory('${parent.path}/first').create();
    final secondVault = await Directory('${parent.path}/second').create();
    final alias = await Link('${parent.path}/configured').create(firstVault.path);
    final exporter = VaultExporter(Directory(alias.path),
        expectedRoot: await firstVault.resolveSymbolicLinks());
    final first = await exporter.write(doc);
    final original = File('${firstVault.path}/${first.relativePath}');
    final other = File('${secondVault.path}/${first.relativePath}');
    await other.parent.create(recursive: true);
    await original.copy(other.path);
    final bytes = await other.readAsBytes();
    expect((await exporter.inspectRecordedNote(first.relativePath, first.sha256))
        .status, RecordedNoteStatus.unchanged);

    await alias.update(secondVault.path);
    expect((await exporter.inspectRecordedNote(first.relativePath, first.sha256))
        .status, RecordedNoteStatus.unavailable);
    expect((await exporter.findRelocatedNote(first.sha256)).status,
        RecordedNoteStatus.unavailable);
    await expectLater(exporter.write(doc, policy: ExistingNotePolicy.overwrite),
        throwsA(isA<FileSystemException>()));
    await expectLater(exporter.write(doc, policy: ExistingNotePolicy.copy),
        throwsA(isA<FileSystemException>()));
    expect(await other.readAsBytes(), bytes);
    expect(await original.readAsBytes(), bytes);
    expect(await other.parent.list().length, 1);

    await alias.update(firstVault.path);
    expect((await exporter.inspectRecordedNote(first.relativePath, first.sha256))
        .status, RecordedNoteStatus.unchanged);
  });

  test('concurrent explicit copies publish unique notes without overwriting',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final existing = File(vault.path + '/' + first.relativePath);
    await existing.writeAsString('User edit');
    final copies = await Future.wait(List.generate(8, (_) =>
        VaultExporter(vault).write(doc, policy: ExistingNotePolicy.copy)));
    expect(copies.map((copy) => copy.relativePath).toSet(), hasLength(8));
    expect(await existing.readAsString(), 'User edit');
    for (final copy in copies) {
      expect(copy.relativePath, isNot(first.relativePath));
      final file = File(vault.path + '/' + copy.relativePath);
      expect(await file.readAsString(), contains('Body {{title}}'));
    }
    expect(await Directory(vault.path + '/RSS').list().length, 9);
  });

  test('copy refuses a symlink occupying a collision suffix', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final outsideNote = File(vault.path + '/untouched.md');
    await outsideNote.writeAsString('Do not replace');
    final suffix = first.relativePath.replaceFirst('.md', ' (2).md');
    await Link(vault.path + '/' + suffix).create(outsideNote.path);
    await expectLater(
      exporter.write(doc, policy: ExistingNotePolicy.copy),
      throwsA(isA<FileSystemException>()),
    );
    expect(await outsideNote.readAsString(), 'Do not replace');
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
  test('missing image detection distinguishes partial and text-only export',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final available = Uri.parse('https://example.test/a.png');
    final missing = Uri.parse('https://example.test/b.png');
    const markdown = '![one](https://example.test/a.png)\n'
        '![two](https://example.test/b.png)\n'
        '![again](https://example.test/b.png)';
    expect(missingExportImageUris(markdown, [available]), {missing});
    expect(missingExportImageUris(markdown, [available, missing]), isEmpty);
    expect(missingExportImageUris(markdown, []), {available, missing});
    expect(missingExportImageUris('No images', []), isEmpty);

    final document = ExportDocument(
      id: 'article:3',
      title: 'Text only',
      sourceName: 'Blog',
      source: ExportSource.rss,
      markdown: markdown,
      status: 'partial',
    );
    final result = await VaultExporter(vault).write(document);
    final note =
        await File(vault.path + '/' + result.relativePath).readAsString();
    expect(note, contains('[one](https://example.test/a.png)'));
    expect(note, contains('[two](https://example.test/b.png)'));
    expect(note, isNot(contains('![[')));
    expect(await Directory(vault.path + '/Attachments').exists(), isFalse);
  });

  test('history distinguishes unchanged, edited and missing notes', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final file = File(vault.path + '/' + first.relativePath);
    final unchanged =
        await exporter.inspectRecordedNote(first.relativePath, first.sha256);
    expect(unchanged.status, RecordedNoteStatus.unchanged);
    expect(unchanged.verifiedPath, await file.resolveSymbolicLinks());

    await file.writeAsString('Personal annotations');
    final changed =
        await exporter.inspectRecordedNote(first.relativePath, first.sha256);
    expect(changed.status, RecordedNoteStatus.changed);
    expect(changed.verifiedPath, isNull);
    final moved = await file.rename(vault.path + '/Moved.md');
    final missing =
        await exporter.inspectRecordedNote(first.relativePath, first.sha256);
    expect(missing.status, RecordedNoteStatus.unavailable);
    expect(missing.verifiedPath, isNull);
    expect(await moved.readAsString(), 'Personal annotations');
  });

  test('history refuses traversal, symlinks and oversized notes', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final file = File(vault.path + '/' + first.relativePath);
    await Link(vault.path + '/Linked.md').create(file.path);
    await Link(vault.path + '/LinkedDir').create(file.parent.path);
    for (final path in [
      '../outside.md',
      file.path,
      'Linked.md',
      'LinkedDir/' + first.relativePath.split('/').last,
    ]) {
      final result = await exporter.inspectRecordedNote(path, first.sha256);
      expect(result.status, RecordedNoteStatus.unavailable);
      expect(result.verifiedPath, isNull);
    }
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.truncate(16 * 1024 * 1024 + 1);
    } finally {
      await handle.close();
    }
    expect(
      (await exporter.inspectRecordedNote(first.relativePath, first.sha256))
          .status,
      RecordedNoteStatus.unavailable,
    );
  });

  test('history rejects malformed SHA-256 without opening a note', () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final file = File(vault.path + '/' + first.relativePath);
    final original = await file.readAsBytes();
    for (final hash in [
      '',
      first.sha256.substring(1),
      first.sha256 + '\n',
      'g' + first.sha256.substring(1),
    ]) {
      final result = await exporter.inspectRecordedNote(first.relativePath, hash);
      expect(result.status, RecordedNoteStatus.unavailable);
      expect(result.verifiedPath, isNull);
    }
    expect(await file.readAsBytes(), original);
    expect(
      (await exporter.inspectRecordedNote(first.relativePath, first.sha256))
          .status,
      RecordedNoteStatus.unchanged,
    );
  });

  test('relocation finds a unique moved note without changing the vault',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final folder = await Directory(vault.path + '/Archive/2026')
        .create(recursive: true);
    final moved = await File(vault.path + '/' + first.relativePath)
        .rename(folder.path + '/Renamed.md');
    final bytes = await moved.readAsBytes();
    await File(folder.path + '/Other.md').writeAsString('Different note');

    final result = await exporter.findRelocatedNote(first.sha256);
    expect(result.status, RecordedNoteStatus.unchanged);
    expect(result.verifiedPath, await moved.resolveSymbolicLinks());
    expect(await moved.readAsBytes(), bytes);
    expect(await File(vault.path + '/' + first.relativePath).exists(), isFalse);
  });

  test('relocation confirmation refuses changed or substituted matches',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final moved = await File(vault.path + '/' + first.relativePath)
        .rename(vault.path + '/Moved.md');
    final candidate = (await exporter.findRelocatedNote(first.sha256))
        .verifiedPath!;
    expect(
      await exporter.recheckRelocatedNote(first.sha256, candidate),
      candidate,
    );

    final duplicate = await moved.copy(vault.path + '/Duplicate.md');
    expect(
      await exporter.recheckRelocatedNote(first.sha256, candidate),
      isNull,
    );
    await duplicate.delete();

    final renamed = await moved.rename(vault.path + '/RenamedAgain.md');
    expect(
      await exporter.recheckRelocatedNote(first.sha256, candidate),
      isNull,
    );
    final newCandidate = (await exporter.findRelocatedNote(first.sha256))
        .verifiedPath!;
    await renamed.writeAsString('Personal edits');
    expect(
      await exporter.recheckRelocatedNote(first.sha256, newCandidate),
      isNull,
    );
    expect(await renamed.readAsString(), 'Personal edits');
  });

  test('relocation refuses ambiguous matches and incomplete searches',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    addTearDown(() => vault.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final file = File(vault.path + '/' + first.relativePath);
    final duplicate = await file.copy(vault.path + '/Duplicate.md');
    final ambiguous = await exporter.findRelocatedNote(first.sha256);
    expect(ambiguous.status, RecordedNoteStatus.unavailable);
    expect(ambiguous.verifiedPath, isNull);
    await duplicate.delete();

    for (final result in [
      await exporter.findRelocatedNote(first.sha256, maxEntries: 1),
      await exporter.findRelocatedNote(first.sha256, maxTotalBytes: 1),
      await exporter.findRelocatedNote('invalid'),
    ]) {
      expect(result.status, RecordedNoteStatus.unavailable);
      expect(result.verifiedPath, isNull);
    }
    expect(await file.exists(), isTrue);
  });

  test('relocation does not follow links or inspect hidden directories',
      () async {
    final vault = await Directory.systemTemp.createTemp('shard-vault-');
    final outside = await Directory.systemTemp.createTemp('shard-outside-');
    addTearDown(() => vault.delete(recursive: true));
    addTearDown(() => outside.delete(recursive: true));
    final exporter = VaultExporter(vault);
    final first = await exporter.write(doc);
    final moved = await File(vault.path + '/' + first.relativePath)
        .rename(outside.path + '/Outside.md');
    await Link(vault.path + '/Linked.md').create(moved.path);
    await Link(vault.path + '/LinkedDir').create(outside.path);
    final hidden = await Directory(vault.path + '/.hidden').create();
    await moved.copy(hidden.path + '/Hidden.md');

    final result = await exporter.findRelocatedNote(first.sha256);
    expect(result.status, RecordedNoteStatus.unavailable);
    expect(result.verifiedPath, isNull);
    expect(await moved.exists(), isTrue);
  });

  test('rejects invalid template and keeps source metadata', () {
    expect(() => validateTemplate('{{content}}'), throwsFormatException);
    expect(() => validateTemplate('{{frontmatter}}\n{{unknown}}\n{{content}}'),
      throwsFormatException);
    validateTemplate(defaultTemplate);
  });
}
