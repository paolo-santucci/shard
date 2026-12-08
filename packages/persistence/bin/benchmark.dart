// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'package:shard_persistence/shard_persistence.dart';

Future<T> timed<T>(Map<String,Object?> results,String label,Future<T> Function() work) async {
  final watch=Stopwatch()..start();
  final result=await work();
  results[label]=watch.elapsedMicroseconds/1000;
  return result;
}

/// Synthetic, disk-backed SQLite benchmark. Bulk fixture generation is not
/// measured as production feed acquisition. No network or personal data.
Future<void> main(List<String> args) async {
  final temp=await Directory.systemTemp.createTemp('shard-benchmark-');
  final file=File(temp.path+'/benchmark.sqlite');
  final results=<String,Object?>{'items':100000,'fixture':'synthetic SQL bulk seed',
    'dart':Platform.version,'operatingSystem':Platform.operatingSystemVersion};
  ReaderDatabase? database;
  try {
    final db=ReaderDatabase.open(file);
    database=db;
    final ok=await timed(results,'initialOpenMs',db.probeFts5);
    if(!ok) throw StateError('FTS5 unavailable');
    await timed(results,'bulkSeedMs',()=>db.transaction(() async {
      await db.customStatement("INSERT INTO subscriptions(id,url,name,source_type,enabled) VALUES('fixture','https://fixture.invalid/rss','Fixture','rss',1)");
      await db.customStatement('''
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<100000)
        INSERT INTO feed_entries(id,external_id,title,kind,url,published_at,fetched_at,feed_content,author)
        SELECT 'fixture-'||i,CAST(i AS TEXT),'Article '||i,'article',
          'https://fixture.invalid/'||i,1700000000+i,1700000000+i,
          CASE WHEN i%1000=0 THEN 'quasar astronomy' ELSE 'ordinary article body' END,'Fixture author'
        FROM n
      ''');
      await db.customStatement("INSERT INTO feed_entry_sources(item_id,subscription_id) SELECT id,'fixture' FROM feed_entries");
      await db.customStatement('INSERT INTO item_states(item_id,is_read,saved,exported) SELECT id,0,0,0 FROM feed_entries');
    }));
    await timed(results,'syntheticIndexRebuildMs',()=>db.transaction(() async {
      await db.customStatement('DELETE FROM item_search');
      await db.customStatement("INSERT INTO item_search(item_id,title,author,source,body) SELECT id,title,author,'Fixture',feed_content FROM feed_entries");
    }));
    await db.close();
    database=null;
    final reopened=ReaderDatabase.open(file);
    database=reopened;
    if(!await timed(results,'reopenMs',reopened.probeFts5)) throw StateError('FTS5 unavailable after reopen');
    final first=await timed(results,'first100QueryMs',()=>reopened.customSelect(
      'SELECT id,title FROM feed_entries ORDER BY published_at DESC,fetched_at DESC,id ASC LIMIT 100').get());
    if(first.length!=100) throw StateError('Incorrect page size');
    final window=await timed(results,'readerWindow100Ms',()=>reopened.watchFeedWindow((
      sourceId:null,folderId:null,sourceType:null,filter:'all',search:'',
      hiddenShorts:'[]',limit:100,after:null,
    )).first);
    if(window.rows.length!=100 || !window.hasMore) throw StateError('Incorrect reader window');
    final all=await timed(results,'currentFullFeedStreamMs',()=>reopened.watchEntries().first);
    if(all.length!=100000) throw StateError('Incorrect fixture size');
    final search=await timed(results,'fts100MatchesMs',()=>reopened.searchIds('quasar').first);
    if(search.length!=100) throw StateError('Unexpected search result count');
    await timed(results,'singleItemReindexMs',()=>reopened.reindexItem('fixture-1000'));
    results['databaseBytes']=await file.length();
    results['searchMatches']=search.length;
    final report=const JsonEncoder.withIndent('  ').convert(results);
    stdout.writeln(report);
    if(args.isNotEmpty) await File(args.single).writeAsString(report+'\n');
  } finally {
    await database?.close();
    await temp.delete(recursive:true);
  }
}
