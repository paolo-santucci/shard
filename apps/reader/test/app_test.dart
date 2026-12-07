import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_reader/main.dart';

void main() {
  testWidgets('bootstrap shell opens from an empty local database', (tester) async {
    final db = ReaderDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const ShardApp(),
    ));
    await tester.pump();
    expect(find.text('Shard'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
