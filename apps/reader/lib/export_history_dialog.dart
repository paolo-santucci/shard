// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter/material.dart';
import 'package:shard_content_export/shard_content_export.dart';

import 'l10n/generated/app_localizations.dart';

enum ExportHistoryAction { cancel, open, copy, current, unavailable }

typedef ExportHistoryDecision = ({ExportHistoryAction action, String? path});

typedef ExportHistorySelection = ({int? index, bool older});

/// Select the current registered destination or the unbound compatibility
/// projection. Neither choice authorizes reading or writing vault files.
Future<bool?> selectExportHistoryScope(BuildContext context, String vaultRoot) {
  final labels = AppLocalizations.of(context)!;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(labels.exportHistoryChooseTitle),
      content: Text(vaultRoot),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(labels.exportHistoryCurrentVault),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(labels.exportHistoryUnboundRecords),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
      ],
    ),
  );
}

/// Choose a local history record explicitly before inspecting its bytes.
/// The caller supplies a bounded, most-recent-first list and retains the
/// matching record/hash. Selecting a path never authorizes opening or writing.
Future<ExportHistorySelection?> selectExportHistoryRecord(
  BuildContext context,
  List<String> relativePaths, {
  bool hasOlder = false,
}) {
  final labels = AppLocalizations.of(context)!;
  return showDialog<ExportHistorySelection>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(labels.exportHistoryChooseTitle),
      content: SizedBox(
        width: 480,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: relativePaths.length,
          itemBuilder: (context, index) => ListTile(
            title: Text(relativePaths[index]),
            onTap: () => Navigator.pop(context, (index: index, older: false)),
          ),
        ),
      ),
      actions: [
        if (hasOlder)
          TextButton(
            onPressed: () => Navigator.pop(
              context, (index: null, older: true),
            ),
            child: Text(labels.exportHistoryOlder),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
      ],
    ),
  );
}

/// Keep history recovery read-only until the caller receives an explicit
/// publication decision. A failed search leaves the original export choices
/// available without requiring the user to restart the export workflow.
Future<ExportHistoryDecision> showExportHistoryDialog(
  BuildContext context,
  VaultExporter exporter,
  String relativePath,
  String contentHash, {
  required String vaultRoot,
  bool destinationScoped = false,
}) async {
  final labels = AppLocalizations.of(context)!;
  // Even scoped evidence is not proof of filesystem identity. Keep inspection
  // explicit, and never treat legacy projection records as destination-bound.
  final consent = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(destinationScoped
          ? labels.exportHistoryCurrentVault
          : labels.exportHistoryUnboundTitle),
      content: Text(
        '${destinationScoped ? labels.exportHistoryScopedExplanation : labels.exportHistoryUnboundExplanation}\n\n$vaultRoot\n$relativePath',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, 'inspect'),
          child: Text(labels.exportHistoryInspectVault),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'copy'),
          child: Text(labels.createCopy),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'current'),
          child: Text(labels.exportCurrentFilename),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(labels.cancel),
        ),
      ],
    ),
  );
  if (!context.mounted || consent == null) {
    return (action: ExportHistoryAction.cancel, path: null);
  }
  if (consent == 'copy') {
    return (action: ExportHistoryAction.copy, path: null);
  }
  if (consent == 'current') {
    return (action: ExportHistoryAction.current, path: null);
  }
  if (consent != 'inspect') {
    return (action: ExportHistoryAction.cancel, path: null);
  }
  var inspection = await exporter.inspectRecordedNote(relativePath, contentHash);
  var searched = false;
  while (context.mounted) {
    final verifiedPath = inspection.verifiedPath;
    final explanation = searched
        ? (verifiedPath != null
            ? labels.exportHistoryMatchExplanation
            : labels.exportHistorySearchUnresolved)
        : switch (inspection.status) {
            RecordedNoteStatus.unchanged => labels.exportHistoryUnchanged,
            RecordedNoteStatus.changed => labels.exportHistoryChanged,
            RecordedNoteStatus.unavailable => labels.exportHistoryUnavailable,
          };
    final displayedPath = searched && verifiedPath != null
        ? verifiedPath
        : relativePath;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(searched && verifiedPath != null
            ? labels.exportHistoryMatchTitle
            : labels.exportHistoryTitle),
        content: Text('$explanation\n\n$displayedPath'),
        actions: [
          if (verifiedPath != null)
            TextButton(
              onPressed: () => Navigator.pop(context, 'open'),
              child: Text(labels.openExisting),
            ),
          if (!searched && verifiedPath == null)
            TextButton(
              onPressed: () => Navigator.pop(context, 'search'),
              child: Text(labels.exportHistorySearch),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'copy'),
            child: Text(labels.createCopy),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'current'),
            child: Text(labels.exportCurrentFilename),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(labels.cancel),
          ),
        ],
      ),
    );
    if (!context.mounted || choice == null) break;
    if (choice == 'search') {
      searched = true;
      inspection = await exporter.findRelocatedNote(contentHash);
      continue;
    }
    if (choice == 'open') {
      // Recheck the selected path, never redirect to another match.
      final path = searched
          ? await exporter.recheckRelocatedNote(contentHash, verifiedPath!)
          : (await exporter.inspectRecordedNote(relativePath, contentHash))
              .verifiedPath;
      if (!context.mounted) break;
      if (path == null || path != verifiedPath) {
        return (action: ExportHistoryAction.unavailable, path: null);
      }
      return (action: ExportHistoryAction.open, path: path);
    }
    if (choice == 'copy') {
      return (action: ExportHistoryAction.copy, path: null);
    }
    if (choice == 'current') {
      return (action: ExportHistoryAction.current, path: null);
    }
    break;
  }
  return (action: ExportHistoryAction.cancel, path: null);
}
