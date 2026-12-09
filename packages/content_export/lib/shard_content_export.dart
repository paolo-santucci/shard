// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shard_content_processing/shard_content_processing.dart';
import 'package:shard_media/shard_media.dart' show CachedImage, rasterExtension, maxImageBytes;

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

void validateTemplate(String template) {
  if (template.length > 65536 || !template.startsWith('{{frontmatter}}') ||
      !template.contains('{{content}}')) {
    throw const FormatException('Template must start with frontmatter and include content');
  }
  final remainder = template.replaceAllMapped(RegExp(r'\{\{([a-z_]+)\}\}'), (match) {
    if (!{'frontmatter', 'title', 'content', 'notes'}.contains(match[1])) {
      throw const FormatException('Unknown template variable');
    }
    return '';
  });
  if (remainder.contains('{{') || remainder.contains('}}')) {
    throw const FormatException('Invalid template expression');
  }
}

String renderNote(ExportDocument doc, {
  String template = defaultTemplate,
  bool personalNotes = false,
  required DateTime exportedAt,
  String? contentOverride,
}) {
  validateTemplate(template);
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
    // A provider title is data, never a new Markdown block. Preserve the
    // original value in JSON-escaped YAML, but keep the heading on one line.
    'title': escapeMarkdown(doc.title.replaceAll(RegExp(r'[\s\x00-\x1f\x7f]+'), ' ').trim()),
    'content': contentOverride ?? doc.markdown,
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
final _remoteImage = RegExp(r'!\[((?:\\.|[^\]\\])*)\]\((https?://[^)\s]+)\)');

Set<Uri> exportImageUris(String markdown) =>
    _remoteImage.allMatches(markdown).map((m) => Uri.tryParse(m[2]!))
        .whereType<Uri>().toSet();

/// Distinct referenced images unavailable for the explicitly requested export.
Set<Uri> missingExportImageUris(String markdown, Iterable<Uri> available) =>
    exportImageUris(markdown).difference(available.toSet());

enum RecordedNoteStatus { unchanged, changed, unavailable }

class RecordedNoteInspection {
  const RecordedNoteInspection(this.status, {this.verifiedPath});

  final RecordedNoteStatus status;
  // Only an exact byte-for-byte match can be offered as a verified note.
  final String? verifiedPath;
}

class VaultExporter {
  VaultExporter(this.vault, {String? expectedRoot})
      : _expectedRoot = expectedRoot;
  final Directory vault;
  final String? _expectedRoot;

  /// Resolve the configured destination, refusing a changed canonical path
  /// during an operation that already presented choices to the user.
  /// This is a path guard, not a persistent filesystem identity or lock.
  Future<String> resolveRoot() async {
    final root = await vault.resolveSymbolicLinks();
    if (_expectedRoot != null && root != _expectedRoot) {
      throw FileSystemException('Vault destination changed');
    }
    return root;
  }

  /// Inspect a local history record without modifying the vault. Unknown,
  /// inaccessible, oversized and symlinked paths are deliberately unresolved.
  Future<RecordedNoteInspection> inspectRecordedNote(
    String relativePath,
    String expectedHash,
  ) => _inspectRecordedNote(relativePath, expectedHash, 16 * 1024 * 1024);

  Future<RecordedNoteInspection> _inspectRecordedNote(
    String relativePath,
    String expectedHash,
    int maxBytes,
  ) async {
    const unavailable = RecordedNoteInspection(RecordedNoteStatus.unavailable);
    final segments = relativePath.split('/');
    if (p.isAbsolute(relativePath) ||
        relativePath.contains('\\') ||
        !relativePath.endsWith('.md') ||
        segments.any((s) => s.isEmpty || s == '.' || s == '..') ||
        expectedHash.length != 64 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
      return unavailable;
    }
    try {
      var candidate = await resolveRoot();
      for (var i = 0; i < segments.length; i++) {
        candidate = p.join(candidate, segments[i]);
        final expected = i == segments.length - 1
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory;
        if (await FileSystemEntity.type(candidate, followLinks: false) !=
            expected) {
          return unavailable;
        }
      }
      final file = File(candidate);
      final length = await file.length();
      if (length > maxBytes) return unavailable;
      final digest = await sha256.bind(file.openRead(0, length)).first;
      if (await file.length() != length) return unavailable;
      if (digest.toString() != expectedHash) {
        return const RecordedNoteInspection(RecordedNoteStatus.changed);
      }
      return RecordedNoteInspection(
        RecordedNoteStatus.unchanged,
        verifiedPath: candidate,
      );
    } on FileSystemException {
      return unavailable;
    } on ArgumentError {
      return unavailable;
    }
  }

  /// Explicit, read-only relocation search within the configured vault.
  /// Only a unique exact match in the eligible, bounded search is returned.
  /// Hidden entries, links and oversized notes are not eligible. An
  /// incomplete or ambiguous search is unresolved, never an overwrite hint.
  Future<RecordedNoteInspection> findRelocatedNote(
    String expectedHash, {
    int maxEntries = 2000,
    int maxTotalBytes = 64 * 1024 * 1024,
  }) async {
    const unavailable = RecordedNoteInspection(RecordedNoteStatus.unavailable);
    if (expectedHash.length != 64 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash) ||
        maxEntries < 1 ||
        maxEntries > 2000 ||
        maxTotalBytes < 1 ||
        maxTotalBytes > 64 * 1024 * 1024) {
      return unavailable;
    }
    try {
      final root = await resolveRoot();
      final pending = <Directory>[Directory(root)];
      var entries = 0;
      var remaining = maxTotalBytes;
      RecordedNoteInspection? match;
      while (pending.isNotEmpty) {
        final directory = pending.removeLast();
        if (await FileSystemEntity.type(directory.path, followLinks: false) !=
                FileSystemEntityType.directory ||
            await directory.resolveSymbolicLinks() != directory.path) {
          return unavailable;
        }
        await for (final entity in directory.list(followLinks: false)) {
          if (++entries > maxEntries) return unavailable;
          if (p.basename(entity.path).startsWith('.')) continue;
          final kind =
              await FileSystemEntity.type(entity.path, followLinks: false);
          if (kind == FileSystemEntityType.link) continue;
          if (kind == FileSystemEntityType.directory) {
            pending.add(Directory(entity.path));
            continue;
          }
          if (kind != FileSystemEntityType.file ||
              !entity.path.endsWith('.md')) {
            continue;
          }
          final length = await File(entity.path).length();
          // Shard exports are nonempty; do not open zero-length special files.
          if (length == 0 || length > 16 * 1024 * 1024) continue;
          if (length > remaining) return unavailable;
          remaining -= length;
          final relative = p.relative(entity.path, from: root);
          final inspection =
              await _inspectRecordedNote(relative, expectedHash, length);
          if (inspection.status == RecordedNoteStatus.unavailable) {
            return unavailable;
          }
          if (inspection.status == RecordedNoteStatus.unchanged) {
            if (match != null) return unavailable;
            match = inspection;
          }
        }
      }
      return match ?? unavailable;
    } on FileSystemException {
      return unavailable;
    } on ArgumentError {
      return unavailable;
    }
  }

  /// Revalidate the exact candidate explicitly selected by the user.
  /// A different match, ambiguity, edits or an incomplete search must not
  /// redirect an already confirmed launch to another file.
  Future<String?> recheckRelocatedNote(
    String expectedHash,
    String confirmedPath,
  ) async {
    final current = await findRelocatedNote(expectedHash);
    return current.verifiedPath == confirmedPath ? current.verifiedPath : null;
  }

  Future<ExportResult> write(
    ExportDocument doc, {
    ExistingNotePolicy policy = ExistingNotePolicy.refuse,
    String? folder,
    String template = defaultTemplate,
    bool personalNotes = false,
    String attachmentFolder = 'Attachments',
    Map<Uri, CachedImage> authorizedImages = const {},
  }) async {
    if (!await vault.exists()) throw FileSystemException('Vault not found');
    final root = await resolveRoot();
    final dirName = folder ?? switch (doc.source) {
      ExportSource.rss => 'RSS',
      ExportSource.youtube => 'YouTube',
      ExportSource.instagram => 'Instagram',
    };
    final dir = await _directory(root, dirName);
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
    final links = <Uri, String>{};
    for (final uri in exportImageUris(doc.markdown)) {
      final image = authorizedImages[uri];
      if (image == null) continue;
      if (image.bytes.length > maxImageBytes ||
          rasterExtension(image.bytes) != image.extension) {
        throw const FormatException('Invalid raster attachment');
      }
      final attachmentDir = await _directory(root, attachmentFolder);
      final name = sha256.convert(image.bytes).toString() + '.' + image.extension;
      final file = File(p.join(attachmentDir, name));
      await _publishAttachment(file, image.bytes);
      links[uri] = p.relative(file.path, from: root).replaceAll(p.separator, '/');
    }
    final content = doc.markdown.replaceAllMapped(_remoteImage, (match) {
      final link = links[Uri.tryParse(match[2]!)];
      return link == null ? '[' + match[1]! + '](' + match[2]! + ')' :
          '![[' + link + ']]';
    });
    final bytes = utf8.encode(renderNote(doc, template: template,
        personalNotes: personalNotes, exportedAt: DateTime.now(),
        contentOverride: content));
    final staging = await Directory(dir).createTemp('.shard-stage-');
    try {
      final temp = File(p.join(staging.path, 'note.md'));
      await temp.writeAsBytes(bytes, flush: true);
      // Linux hard-link publication is atomic and refuses an existing path.
      // Explicit overwrite uses atomic same-filesystem rename instead.
      if (policy == ExistingNotePolicy.overwrite) {
        await temp.rename(target.path);
      } else {
        // Another export or Obsidian may claim the selected name between
        // inspection and publication. Only explicit copy mode can retry.
        while (true) {
          final result = await Process.run(
            'ln', ['-T', '--', temp.path, target.path],
          );
          if (result.exitCode == 0) break;
          final kind = await FileSystemEntity.type(
            target.path, followLinks: false,
          );
          if (kind == FileSystemEntityType.notFound) {
            throw FileSystemException('Atomic vault publication failed');
          }
          if (kind != FileSystemEntityType.file) {
            throw FileSystemException('Destination is not a regular file');
          }
          if (policy != ExistingNotePolicy.copy) {
            throw ExistingNote(target.path);
          }
          if (suffix > 10000) {
            throw FileSystemException('Too many name collisions');
          }
          target = File(p.join(dir, '$name (${suffix++}).md'));
        }
      }
      return ExportResult(p.relative(target.path, from: root),
          sha256.convert(bytes).toString());
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<String> _directory(String root, String folder) async {
    if (folder.isEmpty || p.isAbsolute(folder) || folder.contains('\\') ||
        folder.contains('[') || folder.contains(']') || folder.contains('|') ||
        folder.contains('#') || folder.contains('^')) {
      throw const FormatException('Invalid vault-relative folder');
    }
    var dir = root;
    for (final segment in folder.split('/')) {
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
    return dir;
  }

  Future<void> _publishAttachment(File file, List<int> bytes) async {
    final staging = await file.parent.createTemp('.shard-stage-');
    try {
      final temp = File(p.join(staging.path, 'attachment'));
      await temp.writeAsBytes(bytes, flush: true);
      final result = await Process.run('ln', ['-T', '--', temp.path, file.path]);
      if (result.exitCode == 0) return;
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
          await file.length() != bytes.length ||
          sha256.convert(await file.readAsBytes()) != sha256.convert(bytes)) {
        throw FileSystemException('Attachment collision or publication failure');
      }
    } finally {
      await staging.delete(recursive: true);
    }
  }

}
