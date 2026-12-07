// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shard_content_processing/shard_content_processing.dart';

enum ExportSource { rss, youtube, instagram }

enum ExistingNotePolicy { refuse, copy, overwrite }

class ExportDocument {
  const ExportDocument({
    required this.id,
    required this.title,
    required this.sourceName,
    required this.source,
    required this.markdown,
    required this.status,
    this.url,
    this.publishedAt,
    this.author,
    this.tags = const [],
  });

  final String id;
  final String title;
  final String sourceName;
  final ExportSource source;
  final String markdown;
  final String status;
  final Uri? url;
  final DateTime? publishedAt;
  final String? author;
  final List<String> tags;
}

class ExportResult {
  const ExportResult(this.relativePath, this.sha256);
  final String relativePath;
  final String sha256;
}

class ExistingNote implements Exception {
  const ExistingNote(this.path);
  final String path;
}

const defaultTemplate = '{{frontmatter}}\n\n# {{title}}\n\n{{content}}\n\n{{notes}}\n';

String portableName(String text) {
  var name = text.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ').trim()
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (name.isEmpty) name = 'Untitled';
  if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
      caseSensitive: false).hasMatch(name)) {
    name = '_' + name;
  }
  // Limit UTF-8 bytes, not UTF-16 code units.
  while (utf8.encode(name).length > 160) {
    final points = name.runes.toList()..removeLast();
    name = String.fromCharCodes(points);
  }
  return name.replaceAll(RegExp(r'[. ]+$'), '');
}

String renderNote(ExportDocument doc, {
  String template = defaultTemplate,
  bool personalNotes = false,
  required DateTime exportedAt,
}) {
  final values = <String, Object>{
    'title': doc.title,
    'source': doc.source.name,
    'source_id': doc.id,
    'feed': doc.sourceName,
    if (doc.url != null) 'url': doc.url.toString(),
    if (doc.author != null) 'author': doc.author!,
    if (doc.publishedAt != null) 'published': doc.publishedAt!.toUtc().toIso8601String(),
    'exported': exportedAt.toUtc().toIso8601String(),
    'content_status': doc.status,
    'tags': {doc.source.name, ...doc.tags.where((tag) => tag.trim().isNotEmpty)}.toList(),
  };
  final yaml = '---\n' + values.entries.map(
    (e) => e.key + ': ' + jsonEncode(e.value),
  ).join('\n') + '\n---';
  final substitutions = {
    'frontmatter': yaml,
    'title': escapeMarkdown(doc.title),
    'content': doc.markdown,
    'notes': personalNotes ? '## Personal notes\n' : '',
  };
  // One pass prevents content from being interpreted as template syntax.
  return template.replaceAllMapped(RegExp(r'\{\{([a-z_]+)\}\}'), (match) {
    final value = substitutions[match[1]];
    if (value == null) throw FormatException('Unknown template variable');
    return value;
  });
}

/// Local vault adapter. Uses only one existing vault and refuses traversal and
/// symlinked destination components. Existing notes are not overwritten unless
/// the caller explicitly selects overwrite. No authorization to copy images is
/// inferred from their public availability.
class VaultExporter {
  VaultExporter(this.vault);
  final Directory vault;

  Future<ExportResult> write(
    ExportDocument doc, {
    ExistingNotePolicy policy = ExistingNotePolicy.refuse,
    String? folder,
    String template = defaultTemplate,
    bool personalNotes = false,
  }) async {
    if (!await vault.exists()) throw FileSystemException('Vault not found');
    final root = await vault.resolveSymbolicLinks();
    final dirName = folder ?? switch (doc.source) {
      ExportSource.rss => 'RSS',
      ExportSource.youtube => 'YouTube',
      ExportSource.instagram => 'Instagram',
    };
    if (dirName.isEmpty || p.isAbsolute(dirName) || dirName.contains('\\')) {
      throw const FormatException('Invalid vault-relative folder');
    }
    var dir = root;
    for (final segment in dirName.split('/')) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw const FormatException('Invalid vault-relative folder');
      }
      dir = p.join(dir, segment);
      final kind = await FileSystemEntity.type(dir, followLinks: false);
      if (kind == FileSystemEntityType.notFound) await Directory(dir).create();
      if (await FileSystemEntity.type(dir, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw FileSystemException('Destination is not a real directory');
      }
    }
    final name = portableName(doc.sourceName + ' - ' + doc.title);
    var target = File(p.join(dir, name + '.md'));
    var suffix = 2;
    while (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw FileSystemException('Destination is not a regular file');
      }
      if (policy == ExistingNotePolicy.refuse) throw ExistingNote(target.path);
      if (policy == ExistingNotePolicy.overwrite) break;
      target = File(p.join(dir, name + ' (' + (suffix++).toString() + ').md'));
      if (suffix > 10000) throw FileSystemException('Too many name collisions');
    }
    final bytes = utf8.encode(renderNote(doc, template: template,
        personalNotes: personalNotes, exportedAt: DateTime.now()));
    final staging = await Directory(dir).createTemp('.shard-stage-');
    try {
      final temp = File(p.join(staging.path, 'note.md'));
      await temp.writeAsBytes(bytes, flush: true);
      // Linux hard-link publication is atomic and refuses an existing path.
      // Explicit overwrite uses atomic same-filesystem rename instead.
      if (policy == ExistingNotePolicy.overwrite) {
        await temp.rename(target.path);
      } else {
        final result = await Process.run('ln', ['--', temp.path, target.path]);
        if (result.exitCode != 0) {
          if (await FileSystemEntity.type(target.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            throw ExistingNote(target.path);
          }
          throw FileSystemException('Atomic vault publication failed');
        }
      }
      return ExportResult(p.relative(target.path, from: root),
          sha256.convert(bytes).toString());
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
