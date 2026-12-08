import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_reader/diagnostics.dart';

void main() {
  test('diagnostics serialize concurrent events and expire old days', () async {
    final directory = await Directory.systemTemp.createTemp('shard-log-test');
    addTearDown(() => directory.delete(recursive:true));
    var now = DateTime.utc(2026,12,1);
    final log = DiagnosticLog(directory,clock:()=>now);
    await log.record(DiagnosticEvent.syncFailure);
    now = DateTime.utc(2026,12,8);
    await Future.wait([
      log.record(DiagnosticEvent.refreshSuccess,source:DiagnosticSource.rss,elapsedMs:10),
      log.record(DiagnosticEvent.refreshFailure,source:DiagnosticSource.youtube,failureCode:2),
    ]);
    final rows = (await log.export()).trim().split('\n').map(jsonDecode).toList();
    expect(rows.length,2);
    expect((rows.first as Map)['source'],'rss');
    expect((rows.last as Map)['failureCode'],2);
    await log.clear();
    expect(await log.export(),isEmpty);
  });

  test('diagnostics stay bounded and ignore injected arbitrary records', () async {
    final directory = await Directory.systemTemp.createTemp('shard-log-test');
    addTearDown(() => directory.delete(recursive:true));
    final log = DiagnosticLog(directory,clock:()=>DateTime.utc(2026,12,8),maxBytes:1024);
    for (var i=0;i<30;i++) {
      await log.record(DiagnosticEvent.refreshSuccess,elapsedMs:i);
    }
    final files = await directory.list().where((e)=>e is File).cast<File>().toList();
    expect(files.length,1);
    expect(await files.single.length(),lessThanOrEqualTo(1024));
    await files.single.writeAsString('{"time":"2026-12-08","event":"refreshSuccess","secret":"private"}\n',mode:FileMode.append);
    expect(await log.export(),isNot(contains('private')));
  });
}
