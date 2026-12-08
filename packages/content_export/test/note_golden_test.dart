// SPDX-License-Identifier: AGPL-3.0-only
import 'package:shard_content_export/shard_content_export.dart';
import 'package:test/test.dart';

void main() {
  final exportedAt = DateTime.utc(2026, 12, 9);
  for (final source in ExportSource.values) {
    test('${source.name} default note matches the complete golden', () {
      final doc = ExportDocument(
        id: '${source.name}:fixture',
        title: 'Sample',
        sourceName: 'Fixture',
        source: source,
        markdown: 'Body',
        status: 'partial',
        url: Uri.parse('https://example.test/item'),
        publishedAt: DateTime.utc(2026, 12, 8),
        author: 'Writer',
        tags: ['reading', source.name, 'reading'],
      );
      final expected = [
        '---',
        'title: "Sample"',
        'source: "${source.name}"',
        'source_id: "${source.name}:fixture"',
        'feed: "Fixture"',
        'url: "https://example.test/item"',
        'author: "Writer"',
        'published: "2026-12-08T00:00:00.000Z"',
        'exported: "2026-12-09T00:00:00.000Z"',
        'content_status: "partial"',
        'tags: ["${source.name}","reading"]',
        '---',
        '',
        '# Sample',
        '',
        'Body',
        '',
        '## Personal notes',
        '',
        '',
      ].join('\n');
      expect(
        renderNote(doc, exportedAt: exportedAt, personalNotes: true),
        expected,
      );
    });
  }

  test('provider title cannot create additional Markdown blocks', () {
    const doc = ExportDocument(
      id: 'rss:fixture',
      title: 'First\r\n# Injected\u0000\t[[private]]',
      sourceName: 'Fixture',
      source: ExportSource.rss,
      markdown: 'Body',
      status: 'partial',
    );
    final note = renderNote(doc, exportedAt: exportedAt);
    expect(note, contains(r'title: "First\r\n# Injected\u0000\t[[private]]"'));
    expect(note, contains(r'# First \# Injected \[\[private\]\]'));
    expect(note.split('\n').where((line) => line.startsWith('# ')), hasLength(1));
    expect(note, isNot(contains('\u0000')));
    expect(note, isNot(contains('\n# Injected')));
  });
}
