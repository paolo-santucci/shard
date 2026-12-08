// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';

enum DiagnosticEvent {
  refreshSuccess, refreshFailure, refreshSkipped, refreshCancelled,
  articleFailure, syncReady, syncRunning, syncSuccess, syncFailure,
  syncSuspended, syncDisconnected, localWriteFailure,
}
enum DiagnosticSource { rss, youtube, instagram, unknown }

/// Local diagnostics deliberately accept no arbitrary strings, exceptions,
/// URLs, identifiers, content or paths. No telemetry or scheduled work.
class DiagnosticLog {
  DiagnosticLog(this.directory, {DateTime Function()? clock, this.maxBytes = 20000000})
      : _clock = clock ?? DateTime.now {
    if (maxBytes < 1024) throw ArgumentError.value(maxBytes);
  }
  final Directory directory;
  final DateTime Function() _clock;
  final int maxBytes;
  Future<void> _tail = Future.value();
  static final _filename = RegExp(r'^shard-\d{4}-\d{2}-\d{2}\.jsonl$');

  String _day(DateTime date) => date.toUtc().toIso8601String().substring(0, 10);

  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _prepare() async {
    await directory.create(recursive: true);
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid diagnostics directory');
    }
    if (Platform.isLinux) {
      final result = await Process.run('chmod', ['700', directory.path]);
      if (result.exitCode != 0) throw const FileSystemException('Cannot protect diagnostics');
    }
  }

  Future<List<File>> _prune(DateTime now, {int reserve = 0}) async {
    await _prepare();
    final cutoff = 'shard-' + _day(now.subtract(const Duration(days: 6))) + '.jsonl';
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!_filename.hasMatch(name)) continue;
      if (name.compareTo(cutoff) < 0) {
        await entity.delete();
      } else {
        files.add(entity);
      }
    }
    files.sort((a,b) => a.path.compareTo(b.path));
    var total = 0;
    for (final file in files) { total += await file.length(); }
    while (files.isNotEmpty && total + reserve > maxBytes) {
      final file = files.removeAt(0);
      total -= await file.length();
      await file.delete();
    }
    return files;
  }

  Future<void> record(DiagnosticEvent event, {DiagnosticSource? source, int? elapsedMs,
      int? failureCode}) => _serial(() async {
    final now = _clock().toUtc();
    final line = jsonEncode({
      'time': now.toIso8601String(),
      'event': event.name,
      if (source != null) 'source': source.name,
      if (elapsedMs != null) 'elapsedMs': elapsedMs.clamp(0, 86400000),
      if (failureCode != null) 'failureCode': failureCode.clamp(0, 99),
    }) + '\n';
    await _prune(now, reserve: utf8.encode(line).length);
    final file = File(directory.path + Platform.pathSeparator + 'shard-' + _day(now) + '.jsonl');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.file) {
      throw const FileSystemException('Invalid diagnostics file');
    }
    await file.writeAsString(line, mode: FileMode.append, flush: true);
  });

  /// Return only records written by this schema. Reject malformed or edited
  /// records rather than exposing arbitrary local text through the UI.
  Future<String> export() => _serial(() async {
    final output = StringBuffer();
    for (final file in await _prune(_clock().toUtc())) {
      for (final line in await file.readAsLines()) {
        try {
          final value = jsonDecode(line);
          if (value is! Map<String,dynamic> ||
              value.keys.any((key) => !{'time','event','source','elapsedMs','failureCode'}.contains(key)) ||
              value['time'] is! String || DateTime.tryParse(value['time'] as String) == null ||
              !DiagnosticEvent.values.any((e) => e.name == value['event']) ||
              (value.containsKey('source') && !DiagnosticSource.values.any((s) => s.name == value['source'])) ||
              (value.containsKey('elapsedMs') && (value['elapsedMs'] is! int || (value['elapsedMs'] as int) < 0 || (value['elapsedMs'] as int) > 86400000)) ||
              (value.containsKey('failureCode') && (value['failureCode'] is! int || (value['failureCode'] as int) < 0 || (value['failureCode'] as int) > 99))) continue;
          // Normalize the date, so untrusted file text is never copied verbatim.
          value['time'] = DateTime.parse(value['time'] as String).toUtc().toIso8601String();
          output.writeln(jsonEncode(value));
        } on FormatException { continue; }
      }
    }
    return output.toString();
  });

  Future<void> clear() => _serial(() async {
    for (final file in await _prune(_clock().toUtc())) {
      await file.delete();
    }
  });
}
