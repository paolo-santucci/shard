# Local backup and restore (Fedora prototype)

Requirement: DAT-08, SUB-06. Python 3 standard library only. The command-line adapter requires Shard to be closed. It shares the installation advisory lock with the app.

Run from repository root; replace the database path with the actual application support directory (the Flutter Linux application ID is org.shard.reader). Example:

    python3 scripts/backup.py --db /path/to/shard.sqlite backup /private/shard-backup.zip
    python3 scripts/backup.py --db /path/to/shard.sqlite subscriptions /private/subscriptions.json
    python3 scripts/backup.py --db /path/to/shard.sqlite restore /private/shard-backup.zip --previous /private/before-restore.zip --confirm-replace

The ZIP has a consistent SQLite snapshot, manifest, and SHA-256 checksums. No cache or vault files are copied. The archive is plaintext and can include personal content and feed URLs. Use a private destination. Never share it casually. The tool does not detect secrets embedded by a user in arbitrary content/URLs. Existing backups are never overwritten.

Restore requires an initialized schema-v5 database with matching core schema. Matching v3/v4 archives can be restored by adding the missing empty alias and/or destination export table from the installed schema to the staged database. It validates entries, checksums, bounds and integrity, writes a pre-restore ZIP, then atomically replaces the closed database. The archive keeps old journal data for recovery; restored data is disconnected from sync and old sync identity/tables are removed. A populated restored database must not automatically join a previous workspace.

CLI operations and graphical backup/staged recovery are supported; JSON import remains offline CLI. Subscription JSON v1 includes public RSS/Atom/YouTube sources, folders associated with them, and membership links. Real graphical validation and crash-injection testing remain open.

## Subscription JSON import

With Shard closed, run `python3 scripts/backup.py --db /path/to/reader.sqlite import-subscriptions /path/to/subscriptions.json`. Imports v1 public RSS/Atom/YouTube lists without fetching content, preserves existing sources, and merges folder memberships. The operation rejects malformed lists and refuses enrolled installations; restore or detach into a disconnected installation first. Back up the database before importing. No credentials or Instagram profile list are imported.

## Graphical backup and restart recovery

Settings → Local storage → Backup and recovery invokes the bundled canonical Python adapter. Python 3 is a local Fedora runtime dependency. Enter an absolute output ZIP/JSON path; existing outputs are not overwritten. Online SQLite backup is read-only and consistent. Restore validates and copies the exact archive to a private pending directory, can be cancelled, and is applied at next app startup before the app database is opened. The offline lock still protects replacement. On success the pre-restore archive is retained as `.shard-recovery-*/before.zip` under application support. An interrupted `.shard-restore-processing` directory blocks automatic retry; inspect it with the app closed. Import of subscription JSON remains an offline CLI operation. No periodic recovery or network service is installed.

Derived reader indexes are rebuilt on database open and during restore. Older matching v3/v4 archives may omit these indexes; any present named reader index must match the application's fixed DDL. Logical table schema validation is unchanged.

Local export destination registration (canonical root and opaque installation-local identifier) is excluded from new ZIP snapshots and explicitly discarded on restore. The configured vault path remains a preference, not proof of original destination. Legacy export history remains unbound and requires explicit inspection consent. Schema v5 preserves scoped export evidence in the archive, but its opaque historical IDs cannot be activated by restore: the current destination registration is discarded. Legacy history is not backfilled into scoped records.
