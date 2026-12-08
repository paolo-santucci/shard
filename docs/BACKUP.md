# Local backup and restore (Fedora prototype)

Requirement: DAT-08, SUB-06. Python 3 standard library only. The command-line adapter requires Shard to be closed. It shares the installation advisory lock with the app.

Run from repository root; replace the database path with the actual application support directory (the Flutter Linux application ID is org.shard.reader). Example:

    python3 scripts/backup.py --db /path/to/shard.sqlite backup /private/shard-backup.zip
    python3 scripts/backup.py --db /path/to/shard.sqlite subscriptions /private/subscriptions.json
    python3 scripts/backup.py --db /path/to/shard.sqlite restore /private/shard-backup.zip --previous /private/before-restore.zip --confirm-replace

The ZIP has a consistent SQLite snapshot, manifest, and SHA-256 checksums. No cache or vault files are copied. The archive is plaintext and can include personal content and feed URLs. Use a private destination. Never share it casually. The tool does not detect secrets embedded by a user in arbitrary content/URLs. Existing backups are never overwritten.

Restore requires an initialized schema-v3 database with matching core schema. It validates entries, checksums, bounds and integrity, writes a pre-restore ZIP, then atomically replaces the closed database. The archive keeps old journal data for recovery; restored data is disconnected from sync and old sync identity/tables are removed. A populated restored database must not automatically join a previous workspace.

This implementation is deliberately CLI-only; GUI storage controls and JSON import are still open. Subscription JSON v1 includes public RSS/Atom/YouTube sources, folders associated with them, and membership links. Real graphical validation and crash-injection testing remain open.

## Subscription JSON import

With Shard closed, run `python3 scripts/backup.py --db /path/to/reader.sqlite import-subscriptions /path/to/subscriptions.json`. Imports v1 public RSS/Atom/YouTube lists without fetching content, preserves existing sources, and merges folder memberships. The operation rejects malformed lists and refuses enrolled installations; restore or detach into a disconnected installation first. Back up the database before importing. No credentials or Instagram profile list are imported.
