#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Offline Fedora backup/restore adapter. No external service or dependencies."""
import argparse
import contextlib
import datetime
import fcntl
import hashlib
import json
import os
import shutil
from pathlib import Path
import sqlite3
import tempfile
from urllib.parse import urlsplit
import zipfile

SCHEMA = 5
MAX_DB = 2 * 1024**3
MAX_JSON = 16 * 1024**2
MEMBERS = {"manifest.json", "reader.sqlite", "checksums.json"}
CORE_TABLES = {
    "subscriptions", "feed_entries", "feed_entry_sources", "item_states",
    "article_contents", "local_settings", "export_records", "evicted_entries",
    "folders", "folder_subscriptions", "article_aliases", "destination_export_records", "item_search", "item_search_data",
    "item_search_idx", "item_search_content", "item_search_docsize",
    "item_search_config",
}
# These are derived indexes, not logical schema objects. Match the exact
# SQLite-stored DDL before excluding them from compatibility comparison.
# Keep in step with ReaderDatabase._ensureReaderIndexes.
READER_INDEXES = {
    "reader_feed_chronology": ("feed_entries", "CREATE INDEX reader_feed_chronology ON feed_entries(COALESCE(published_at,fetched_at) DESC,id ASC)"),
    "reader_alias_root": ("article_aliases", "CREATE INDEX reader_alias_root ON article_aliases(canonical_id,alias_id)"),
    "reader_article_canonical": ("article_contents", "CREATE INDEX reader_article_canonical ON article_contents(canonical_url)"),
    "reader_source_membership": ("feed_entry_sources", "CREATE INDEX reader_source_membership ON feed_entry_sources(subscription_id,item_id)"),
    "reader_folder_membership": ("folder_subscriptions", "CREATE INDEX reader_folder_membership ON folder_subscriptions(subscription_id,folder_id)"),
}
SYNC_TABLES = {
    "sync_identity", "sync_events", "sync_checkpoints", "sync_staged_batches",
    "sync_field_versions", "sync_tombstones", "sync_source_links", "sync_blobs", "sync_materialized_content",
}
SETTINGS = {
    "vault_path", "attachment_folder", "retention_days", "export_open_after",
    "rss_minutes", "youtube_minutes", "instagram_minutes", "rss_concurrency", "youtube_concurrency",
    "rss_per_host", "cache_limit_mb", "home_view", "list_mode", "theme_mode", "hide_shorts", "reader_scale", "reader_width",
    *("template:" + source for source in ("rss", "youtube", "instagram")),
    *("notes:" + source for source in ("rss", "youtube", "instagram")),
}


@contextlib.contextmanager
def locked_database(db):
    """Same advisory lock as the desktop composition root. Never restore live."""
    if not db.is_file() or db.is_symlink():
        raise ValueError("An initialized, regular Shard database is required")
    with open(db.parent / ".shard.lock", "a+b") as lock:
        try:
            fcntl.lockf(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("Close Shard before backup or restore") from exc
        yield


def connect(path, readonly=False):
    mode = "ro" if readonly else "rw"
    con = sqlite3.connect(path.resolve().as_uri() + "?mode=" + mode, uri=True)
    con.execute("PRAGMA trusted_schema=OFF")
    con.execute("PRAGMA busy_timeout=5000")
    return con


def core_tables(version):
    if version == 3:
        return CORE_TABLES - {"article_aliases", "destination_export_records"}
    if version == 4:
        return CORE_TABLES - {"destination_export_records"}
    return CORE_TABLES


def schema(con, version=SCHEMA):
    core = core_tables(version)
    rows = con.execute(
        "SELECT type,name,tbl_name,sql FROM sqlite_schema "
        "WHERE name NOT LIKE 'sqlite_%' ORDER BY type,name"
    ).fetchall()
    for kind, name, table, sql in rows:
        if kind not in {"table", "index"} or table not in core | SYNC_TABLES:
            raise ValueError("Unknown schema object")
        if name in READER_INDEXES:
            expected_table, expected_sql = READER_INDEXES[name]
            if kind != "index" or table != expected_table or sql != expected_sql:
                raise ValueError("Invalid derived reader index")
        if kind == "table" and sql and "VIRTUAL TABLE" in sql.upper():
            if name != "item_search" or "USING FTS5(" not in sql.upper():
                raise ValueError("Unexpected virtual table")
    return [row for row in rows
            if row[2] not in SYNC_TABLES and row[1] not in READER_INDEXES]


def check_db(con, version=SCHEMA):
    if version not in {3, 4, SCHEMA} or con.execute("PRAGMA user_version").fetchone()[0] != version:
        raise ValueError("Unsupported database schema version")
    result = schema(con, version)
    core = core_tables(version)
    if {r[1] for r in result if r[0] == "table"} != core:
        raise ValueError("Incomplete Shard schema")
    if con.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        raise ValueError("Database integrity check failed")
    if con.execute("PRAGMA foreign_key_check").fetchone() is not None:
        raise ValueError("Foreign key integrity check failed")
    return result


def digest(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def json_bytes(data):
    return json.dumps(data, ensure_ascii=False, sort_keys=True, indent=2).encode("utf-8")


def publish(staged, output):
    # Atomic no-overwrite publication; temporary file is on the same filesystem.
    os.chmod(staged, 0o600)
    os.link(staged, output, follow_symlinks=False)


def snapshot(db, output):
    if not output.parent.is_dir():
        raise ValueError("Backup destination directory does not exist")
    with tempfile.TemporaryDirectory(prefix=".shard-backup-", dir=output.parent) as temp:
        temp = Path(temp)
        copied = temp / "reader.sqlite"
        with contextlib.closing(connect(db, readonly=True)) as src:
            check_db(src)
            with contextlib.closing(sqlite3.connect(copied)) as dest:
                src.backup(dest)
                dest.execute("PRAGMA trusted_schema=OFF")
                # Preserve the effective portable template in a disconnected
                # restored installation. The shared cache is not an enrollment.
                for source in ("rss", "youtube", "instagram"):
                    shared = dest.execute("SELECT value FROM local_settings WHERE key=?",
                                          ("shared_template:" + source,)).fetchone()
                    override = dest.execute("SELECT value FROM local_settings WHERE key=?",
                                            ("template_override:" + source,)).fetchone()
                    if shared is not None and (override is None or override[0] != "true"):
                        dest.execute("INSERT INTO local_settings(key,value) VALUES(?,?) "
                                     "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                                     ("template:" + source, shared[0]))
                # Only application settings known to contain no credentials.
                placeholders = ",".join("?" for _ in SETTINGS)
                dest.execute(
                    "DELETE FROM local_settings WHERE key NOT IN (" + placeholders +
                    ") AND key NOT LIKE 'playback:%'", tuple(SETTINGS)
                )
                dest.commit()
                dest.execute("PRAGMA journal_mode=DELETE")
                dest.execute("VACUUM")
                check_db(dest)
        if copied.stat().st_size > MAX_DB:
            raise ValueError("Database exceeds backup limit")
        manifest = {
            "formatVersion": 1, "schemaVersion": SCHEMA, "application": "Shard",
            "createdAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "containsCredentialStore": False,
        }
        manifest_bytes = json_bytes(manifest)
        checksums = {
            "reader.sqlite": digest(copied),
            "manifest.json": hashlib.sha256(manifest_bytes).hexdigest(),
        }
        staged = temp / "backup.zip"
        with zipfile.ZipFile(staged, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.write(copied, "reader.sqlite")
            archive.writestr("manifest.json", manifest_bytes)
            archive.writestr("checksums.json", json_bytes(checksums))
        publish(staged, output)


def read_small(archive, name):
    info = archive.getinfo(name)
    if info.file_size > MAX_JSON:
        raise ValueError("Backup metadata too large")
    return archive.read(info)


def extract_checked(backup, target):
    if backup.stat().st_size > MAX_DB + MAX_JSON:
        raise ValueError("Backup archive exceeds limit")
    with zipfile.ZipFile(backup) as archive:
        infos = archive.infolist()
        if len(infos) != 3 or {i.filename for i in infos} != MEMBERS:
            raise ValueError("Unexpected or duplicate archive entries")
        for info in infos:
            if info.is_dir() or info.flag_bits & 1:
                raise ValueError("Unsupported archive member")
        manifest_bytes = read_small(archive, "manifest.json")
        manifest = json.loads(manifest_bytes)
        checksums = json.loads(read_small(archive, "checksums.json"))
        if (manifest.get("formatVersion") != 1 or manifest.get("schemaVersion") not in {3, 4, SCHEMA}
                or manifest.get("application") != "Shard"):
            raise ValueError("Incompatible backup manifest")
        if checksums.get("manifest.json") != hashlib.sha256(manifest_bytes).hexdigest():
            raise ValueError("Manifest checksum mismatch")
        if archive.getinfo("reader.sqlite").file_size > MAX_DB:
            raise ValueError("Database exceeds restore limit")
        total = 0
        with archive.open("reader.sqlite") as src, open(target, "xb") as dst:
            for chunk in iter(lambda: src.read(1024 * 1024), b""):
                total += len(chunk)
                if total > MAX_DB:
                    raise ValueError("Expanded database exceeds restore limit")
                dst.write(chunk)
            dst.flush()
            os.fsync(dst.fileno())
        if digest(target) != checksums.get("reader.sqlite"):
            raise ValueError("Database checksum mismatch")
        return manifest["schemaVersion"]


def validate_recovered(con, expected, version):
    """Compare older backups against the installed schema minus additive
    tables. Never execute DDL supplied by a backup."""
    actual = check_db(con, version)
    comparable = [row for row in expected if row[2] in core_tables(version)]
    if actual != comparable:
        raise ValueError("Backup schema differs from installed schema")


def restore(db, backup, previous):
    if db.resolve() == previous.resolve():
        raise ValueError("Recovery path must differ from database")
    with tempfile.TemporaryDirectory(prefix=".shard-restore-", dir=db.parent) as temp:
        target = Path(temp) / "restored.sqlite"
        version = extract_checked(backup, target)
        with contextlib.closing(connect(db)) as current:
            expected = check_db(current)
            result = current.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()
            if result and result[0] != 0:
                raise ValueError("Database is busy")
        with contextlib.closing(connect(target)) as recovered:
            validate_recovered(recovered, expected, version)
            if version < SCHEMA:
                # Add only trusted, application-owned DDL. Existing legacy
                # history is never promoted into destination-scoped records.
                for table in sorted(CORE_TABLES - core_tables(version)):
                    ddl = next(row[3] for row in expected
                               if row[0] == "table" and row[1] == table)
                    recovered.execute(ddl)
                recovered.execute(f"PRAGMA user_version={SCHEMA}")
                recovered.commit()
                validate_recovered(recovered, expected, SCHEMA)
            # Rebuild missing derived indexes from trusted application DDL.
            # Older archives do not need to contain them.
            for _, ddl in READER_INDEXES.values():
                recovered.execute(ddl.replace("CREATE INDEX ", "CREATE INDEX IF NOT EXISTS ", 1))
            # A restored installation cannot inherit local vault provenance.
            # Older archives may contain these keys even though new snapshots
            # exclude them from the settings allowlist.
            recovered.execute(
                "DELETE FROM local_settings WHERE key IN (?,?)",
                ("local_export_destination_root", "local_export_destination_id"),
            )
            # Archive retains the original journal for manual recovery. Never
            # activate the restored writer or replay its old sequence numbers.
            for table in sorted(SYNC_TABLES):
                recovered.execute("DROP TABLE IF EXISTS " + table)
            recovered.commit()
            recovered.execute("PRAGMA journal_mode=DELETE")
            recovered.execute("VACUUM")
            check_db(recovered)
        # Keep a complete backup of the current data before atomic replacement.
        snapshot(db, previous)
        for suffix in ("-wal", "-shm", "-journal"):
            if Path(str(db) + suffix).exists():
                raise ValueError("Live journal exists; refusing replacement")
        os.chmod(target, 0o600)
        os.replace(target, db)
        fd = os.open(db.parent, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


def subscriptions(db, output):
    with contextlib.closing(connect(db, readonly=True)) as con:
        con.execute("BEGIN")
        check_db(con)
        rows = con.execute(
            "SELECT id,url,name,source_type,enabled,retention_days "
            "FROM subscriptions WHERE source_type IN ('rss','atom','youtube') ORDER BY id"
        ).fetchall()
        sources = []
        for id_, url, name, kind, enabled, days in rows:
            parsed = urlsplit(url)
            if parsed.scheme not in {"http", "https"} or not parsed.hostname or parsed.username:
                continue
            sources.append(dict(id=id_, url=url, name=name, sourceType=kind,
                                enabled=bool(enabled), retentionDays=days))
        ids = {s["id"] for s in sources}
        memberships = [dict(folderId=f, subscriptionId=s) for f, s in con.execute(
            "SELECT folder_id,subscription_id FROM folder_subscriptions"
        ) if s in ids]
        used = {m["folderId"] for m in memberships}
        folders = [dict(id=i, name=n) for i, n in con.execute("SELECT id,name FROM folders")
                   if i in used]
        data = {"formatVersion": 1, "subscriptions": sources,
                "folders": folders, "memberships": memberships}
    with tempfile.TemporaryDirectory(prefix=".shard-subscriptions-", dir=output.parent) as temp:
        staged = Path(temp) / "subscriptions.json"
        staged.write_bytes(json_bytes(data))
        publish(staged, output)


def import_subscriptions(db, source):
    """Import a validated v1 public-subscription list into an offline DB.
    Existing subscriptions are not overwritten and sync workspaces are refused.
    """
    if source.stat().st_size > MAX_JSON:
        raise ValueError("Subscription list exceeds limit")
    data = json.loads(source.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or set(data) != {
        "formatVersion", "subscriptions", "folders", "memberships"
    } or data["formatVersion"] != 1:
        raise ValueError("Unsupported subscription list")
    for key in ("subscriptions", "folders", "memberships"):
        if not isinstance(data[key], list) or len(data[key]) > 10000:
            raise ValueError("Invalid collection")
    def string(value, limit):
        return isinstance(value, str) and 0 < len(value) <= limit and not any(
            ord(ch) < 32 for ch in value
        )
    ids, urls, folders, links = {}, set(), {}, set()
    for item in data["subscriptions"]:
        if not isinstance(item, dict) or set(item) != {
            "id", "url", "name", "sourceType", "enabled", "retentionDays"
        }:
            raise ValueError("Invalid subscription")
        old, url, name = item["id"], item["url"], item["name"]
        if not all((string(old, 4096), string(url, 2048), string(name, 1024))):
            raise ValueError("Invalid subscription values")
        parsed = urlsplit(url)
        if parsed.scheme not in {"https", "http"} or not parsed.hostname or (
            parsed.username is not None or parsed.password is not None or parsed.fragment
        ):
            raise ValueError("Invalid public URL")
        if item["sourceType"] not in ("rss", "atom", "youtube") or type(item["enabled"]) is not bool:
            raise ValueError("Invalid source type")
        days = item["retentionDays"]
        if days is not None and (type(days) is not int or not 0 <= days <= 36500):
            raise ValueError("Invalid retention")
        if old in ids or url in urls:
            raise ValueError("Duplicate subscription")
        ids[old] = item
        urls.add(url)
    for folder in data["folders"]:
        if not isinstance(folder, dict) or set(folder) != {"id", "name"} or not (
            string(folder["id"], 4096) and string(folder["name"], 1024)
        ) or folder["id"] in folders:
            raise ValueError("Invalid folder")
        folders[folder["id"]] = folder["name"]
    for link in data["memberships"]:
        if not isinstance(link, dict) or set(link) != {"folderId", "subscriptionId"}:
            raise ValueError("Invalid membership")
        f, s = link["folderId"], link["subscriptionId"]
        if not isinstance(f, str) or not isinstance(s, str) or f not in folders or s not in ids:
            raise ValueError("Dangling membership")
        links.add((f, s))
    with contextlib.closing(connect(db)) as con:
        check_db(con)
        if con.execute("SELECT 1 FROM sqlite_schema WHERE name='sync_identity'").fetchone():
            raise ValueError("Import is only available to disconnected installations")
        con.execute("PRAGMA foreign_keys=ON")
        with con:
            mapping = {}
            for old, item in ids.items():
                url = item["url"]
                row = con.execute("SELECT id FROM subscriptions WHERE url=?", (url,)).fetchone()
                if row:
                    mapping[old] = row[0]
                    continue
                con.execute(
                    "INSERT INTO subscriptions(id,url,name,source_type,enabled,retention_days) "
                    "VALUES(?,?,?,?,?,?)",
                    (url, url, item["name"], item["sourceType"], item["enabled"], item["retentionDays"])
                )
                mapping[old] = url
            folder_mapping = {}
            for old, name in folders.items():
                row = con.execute("SELECT id FROM folders WHERE name=? ORDER BY id LIMIT 1", (name,)).fetchone()
                if row:
                    folder_mapping[old] = row[0]
                else:
                    new = os.urandom(16).hex()
                    con.execute("INSERT INTO folders(id,name) VALUES(?,?)", (new, name))
                    folder_mapping[old] = new
            for folder, subscription in links:
                con.execute(
                    "INSERT OR IGNORE INTO folder_subscriptions(folder_id,subscription_id) VALUES(?,?)",
                    (folder_mapping[folder], mapping[subscription])
                )
        check_db(con)


# A ready marker is written only after validating the exact staged bytes.
# The app executes restore-pending before opening its database. A failed or
# interrupted restore is never retried automatically.
PENDING = ".shard-restore-pending"
PROCESSING = ".shard-restore-processing"


def prepare_restore(db, source):
    if not source.is_file() or source.is_symlink() or source.stat().st_size > MAX_DB + MAX_JSON:
        raise ValueError("Invalid archive")
    pending = db.parent / PENDING
    if (db.parent / PROCESSING).exists():
        raise ValueError("Review interrupted recovery first")
    pending.mkdir(mode=0o700)
    try:
        archive = pending / "archive.zip"
        total = 0
        with open(source, "rb") as src, open(archive, "xb") as dst:
            for chunk in iter(lambda: src.read(1024 * 1024), b""):
                total += len(chunk)
                if total > MAX_DB + MAX_JSON:
                    raise ValueError("Archive exceeds limit")
                dst.write(chunk)
            dst.flush()
            os.fsync(dst.fileno())
        target = pending / "validation.sqlite"
        version = extract_checked(archive, target)
        with contextlib.closing(connect(db, readonly=True)) as current:
            expected = check_db(current)
        with contextlib.closing(connect(target, readonly=True)) as recovered:
            validate_recovered(recovered, expected, version)
        target.unlink()
        with open(pending / "ready", "xb") as marker:
            marker.flush()
            os.fsync(marker.fileno())
        fd = os.open(pending, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    except BaseException:
        shutil.rmtree(pending)
        raise


def cancel_pending(db):
    pending = db.parent / PENDING
    if pending.is_symlink() or not pending.is_dir():
        raise ValueError("No staged recovery")
    if any(entry.is_symlink() or not entry.is_file() or
           entry.name not in {"archive.zip", "ready", "validation.sqlite"}
           for entry in pending.iterdir()):
        raise ValueError("Unexpected staged files")
    shutil.rmtree(pending)


def restore_pending(db):
    pending = db.parent / PENDING
    processing = db.parent / PROCESSING
    if pending.is_symlink() or not pending.is_dir() or processing.exists():
        raise ValueError("Review pending or interrupted recovery")
    if {entry.name for entry in pending.iterdir()} != {"ready", "archive.zip"} or any(
        entry.is_symlink() or not entry.is_file() for entry in pending.iterdir()
    ):
        raise ValueError("Recovery is not ready")
    pending.rename(processing)
    restore(db, processing / "archive.zip", processing / "before.zip")
    # Keep the pre-restore ZIP, not the staged copy of the user's archive.
    (processing / "archive.zip").unlink()
    (processing / "ready").unlink()
    history = db.parent / (".shard-recovery-" + os.urandom(16).hex())
    processing.rename(history)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", required=True, type=Path, help="Initialized Shard database")
    sub = parser.add_subparsers(dest="command", required=True)
    for command in ("backup", "subscriptions", "backup-live", "subscriptions-live"):
        p = sub.add_parser(command)
        p.add_argument("output", type=Path)
    p = sub.add_parser("prepare-restore")
    p.add_argument("source", type=Path)
    sub.add_parser("cancel-pending")
    sub.add_parser("restore-pending")
    p = sub.add_parser("import-subscriptions")
    p.add_argument("source", type=Path)
    p = sub.add_parser("restore")
    p.add_argument("backup", type=Path)
    p.add_argument("--previous", required=True, type=Path,
                   help="New ZIP path for the pre-restore database")
    p.add_argument("--confirm-replace", action="store_true", required=True)
    args = parser.parse_args()
    try:
        # SQLite's online backup API produces a consistent read-only snapshot
        # while the app holds its installation lock. Destructive operations
        # still require the exclusive offline lock.
        if args.command == "backup-live":
            snapshot(args.db, args.output)
        elif args.command == "subscriptions-live":
            subscriptions(args.db, args.output)
        elif args.command == "prepare-restore":
            prepare_restore(args.db, args.source)
        elif args.command == "cancel-pending":
            cancel_pending(args.db)
        else:
            with locked_database(args.db):
                if args.command == "restore-pending":
                    restore_pending(args.db)
                elif args.command == "backup":
                    snapshot(args.db, args.output)
                elif args.command == "subscriptions":
                    subscriptions(args.db, args.output)
                elif args.command == "import-subscriptions":
                    import_subscriptions(args.db, args.source)
                else:
                    restore(args.db, args.backup, args.previous)
    except (OSError, ValueError, sqlite3.Error, zipfile.BadZipFile) as exc:
        # CLI errors avoid dumping database rows, credentials or archive contents.
        parser.exit(1, "Shard backup operation failed: " + type(exc).__name__ + "\n")
    print("Completed. Backup files are plaintext; store them privately.")


if __name__ == "__main__":
    main()
