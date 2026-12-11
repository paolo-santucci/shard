// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shard_content_export/shard_content_export.dart';
import 'package:shard_reader/export_history_dialog.dart';
import 'package:shard_reader/l10n/generated/app_localizations.dart';

const missing = RecordedNoteInspection(RecordedNoteStatus.unavailable);
const moved = RecordedNoteInspection(
  RecordedNoteStatus.unchanged,
  verifiedPath: '/vault/Archive/Moved.md',
);

class TestExporter extends VaultExporter {
  TestExporter(this.results) : super(Directory('/unused'));
  final List<RecordedNoteInspection> results;
  int scans = 0;
  int inspections = 0;

  @override
  Future<RecordedNoteInspection> inspectRecordedNote(
    String relativePath, String expectedHash,
  ) async {
    inspections++;
    return missing;
  }

  @override
  Future<RecordedNoteInspection> findRelocatedNote(
    String expectedHash, {
    int maxEntries = 2000,
    int maxTotalBytes = 64 * 1024 * 1024,
  }) async => results[scans++];
}

void main() {
  Future<void> start(
    WidgetTester tester,
    TestExporter exporter,
    ValueChanged<ExportHistoryDecision> onDecision, {
    bool inspect = true,
    bool destinationScoped = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(builder: (context) => TextButton(
          onPressed: () async {
            onDecision(await showExportHistoryDialog(
              context, exporter, 'Original.md', 'hash',
              vaultRoot: '/vault',
              destinationScoped: destinationScoped,
            ));
          },
          child: const Text('Start'),
        )),
      ),
    ));
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(exporter.inspections, 0);
    expect(exporter.scans, 0);
    if (inspect) {
      await tester.tap(find.text('Inspect this vault'));
      await tester.pumpAndSettle();
      expect(exporter.inspections, 1);
    }
  }

  testWidgets('scoped history still requires explicit inspection', (tester) async {
    final exporter = TestExporter([]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value,
        inspect: false, destinationScoped: true);
    expect(find.text('Current vault exports'), findsOneWidget);
    expect(find.text('Export destination not recorded'), findsNothing);
    expect(exporter.inspections, 0);
    await tester.tap(find.text('Inspect this vault'));
    await tester.pumpAndSettle();
    expect(exporter.inspections, 1);
    expect(exporter.scans, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.cancel);
  });

  testWidgets('scope selection distinguishes registered and unbound history',
      (tester) async {
    bool? selected;
    var returned = false;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(builder: (context) => TextButton(
          onPressed: () async {
            selected = await selectExportHistoryScope(context, '/vault');
            returned = true;
          },
          child: const Text('Choose'),
        )),
      ),
    ));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(returned, isFalse);
    await tester.tap(find.text('Current vault exports'));
    await tester.pumpAndSettle();
    expect(selected, isTrue);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unbound export history'));
    await tester.pumpAndSettle();
    expect(selected, isFalse);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
  });

  testWidgets('unbound history can be cancelled without reading the vault',
      (tester) async {
    final exporter = TestExporter([]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value, inspect: false);
    expect(find.textContaining('/vault'), findsOneWidget);
    expect(find.textContaining('Original.md'), findsOneWidget);
    expect(find.text('Open existing'), findsNothing);
    expect(find.text('Search for matching note'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.cancel);
    expect(exporter.inspections, 0);
    expect(exporter.scans, 0);
  });

  testWidgets('unbound history allows explicit copy without inspection',
      (tester) async {
    final exporter = TestExporter([]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value, inspect: false);
    await tester.tap(find.text('Create copy'));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.copy);
    expect(exporter.inspections, 0);
    expect(exporter.scans, 0);
  });

  testWidgets('older history selection does not automatically open a note',
      (tester) async {
    ExportHistorySelection? selected;
    var returned = false;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(builder: (context) => TextButton(
          onPressed: () async {
            selected = await selectExportHistoryRecord(
              context, ['RSS/Latest.md', 'RSS/Older.md'],
              hasOlder: true,
            );
            returned = true;
          },
          child: const Text('Choose'),
        )),
      ),
    ));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(returned, isFalse);
    await tester.tap(find.text('RSS/Older.md'));
    await tester.pumpAndSettle();
    expect(returned, isTrue);
    expect(selected, (index: 1, older: false));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Older exports'));
    await tester.pumpAndSettle();
    expect(selected, (index: null, older: true));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
  });

  testWidgets('relocation is explicit and rechecked before open', (tester) async {
    final exporter = TestExporter([moved, moved]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value);
    expect(exporter.scans, 0);
    expect(find.text("Open existing"), findsNothing);
    await tester.tap(find.text("Search for matching note"));
    await tester.pumpAndSettle();
    expect(exporter.scans, 1);
    expect(find.textContaining('/vault/Archive/Moved.md'), findsOneWidget);
    expect(decision, isNull);
    await tester.tap(find.text("Open existing"));
    await tester.pumpAndSettle();
    expect(exporter.scans, 2);
    expect(decision, (action: ExportHistoryAction.open, path: moved.verifiedPath));
  });

  testWidgets('changed or ambiguous relocation cannot be opened', (tester) async {
    final exporter = TestExporter([moved, missing]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value);
    await tester.tap(find.text("Search for matching note"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Open existing"));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.unavailable);
    expect(decision?.path, isNull);
  });

  testWidgets('unresolved relocation leaves explicit copy available', (tester) async {
    final exporter = TestExporter([missing]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value);
    await tester.tap(find.text("Search for matching note"));
    await tester.pumpAndSettle();
    expect(find.text("Open existing"), findsNothing);
    expect(find.textContaining("No unique matching note could be verified within the search limits."), findsOneWidget);
    await tester.tap(find.text("Create copy"));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.copy);
    expect(exporter.scans, 1);
  });

  testWidgets('cancel never triggers a relocation scan', (tester) async {
    final exporter = TestExporter([]);
    ExportHistoryDecision? decision;
    await start(tester, exporter, (value) => decision = value);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(decision?.action, ExportHistoryAction.cancel);
    expect(exporter.scans, 0);
  });
}
