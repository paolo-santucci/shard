# SPDX-License-Identifier: AGPL-3.0-only
import contextlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
import zipfile

import backup


class BackupTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.db = self.root / "shard.sqlite"
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.execute(f"PRAGMA user_version={backup.SCHEMA}")
            for table in backup.CORE_TABLES:
                if table.startswith("item_search"):
                    continue
                if table == "local_settings":
                    con.execute("CREATE TABLE local_settings(key TEXT PRIMARY KEY,value TEXT)")
                elif table == "subscriptions":
                    con.execute("CREATE TABLE subscriptions(id TEXT PRIMARY KEY,url TEXT UNIQUE,name TEXT,source_type TEXT,enabled INTEGER,retention_days INTEGER)")
                elif table == "folders":
                    con.execute("CREATE TABLE folders(id TEXT PRIMARY KEY,name TEXT)")
                elif table == "folder_subscriptions":
                    con.execute("CREATE TABLE folder_subscriptions(folder_id TEXT,subscription_id TEXT,PRIMARY KEY(folder_id,subscription_id))")
                elif table == "feed_entries":
                    con.execute("CREATE TABLE feed_entries(id TEXT PRIMARY KEY,published_at INTEGER,fetched_at INTEGER)")
                elif table == "feed_entry_sources":
                    con.execute("CREATE TABLE feed_entry_sources(item_id TEXT,subscription_id TEXT,PRIMARY KEY(item_id,subscription_id))")
                elif table == "article_aliases":
                    con.execute("CREATE TABLE article_aliases(alias_id TEXT PRIMARY KEY,canonical_id TEXT)")
                elif table == "article_contents":
                    con.execute("CREATE TABLE article_contents(item_id TEXT PRIMARY KEY,canonical_url TEXT)")
                elif table == "destination_export_records":
                    con.execute("CREATE TABLE destination_export_records(destination_id TEXT,item_id TEXT,relative_path TEXT,content_hash TEXT,exported_at INTEGER,PRIMARY KEY(destination_id,item_id,relative_path))")
                else:
                    con.execute("CREATE TABLE " + table + "(id TEXT PRIMARY KEY)")
            con.execute("CREATE VIRTUAL TABLE item_search USING fts5(body)")
            con.execute("INSERT INTO local_settings VALUES('vault_path','original')")
            con.execute("INSERT INTO local_settings VALUES('secret','not backed up')")
            con.execute("CREATE TABLE sync_identity(writer TEXT)")
            con.execute("INSERT INTO sync_identity VALUES('old-writer')")
            con.commit()

    def test_roundtrip(self):
        archive = self.root / "backup.zip"
        previous = self.root / "previous.zip"
        backup.snapshot(self.db, archive)
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.execute("UPDATE local_settings SET value='changed' WHERE key='vault_path'")
            con.commit()
        backup.restore(self.db, archive, previous)
        self.assertTrue(previous.exists())
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            self.assertEqual(con.execute("SELECT * FROM local_settings").fetchall(),
                             [("vault_path", "original")])
            self.assertIsNone(con.execute(
                "SELECT name FROM sqlite_schema WHERE name='sync_identity'").fetchone())

    def test_export_destination_identity_is_not_restored(self):
        archive = self.root / "backup.zip"
        keys = ("local_export_destination_root", "local_export_destination_id")
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.executemany("INSERT INTO local_settings VALUES(?,?)",
                            [(keys[0], "/vault/one"), (keys[1], "old-id")])
            con.execute("INSERT INTO destination_export_records VALUES(?,?,?,?,?)",
                        ("old-id", "article:1", "RSS/Note.md", "hash", 1))
            con.commit()
        backup.snapshot(self.db, archive)
        staged = self.root / "archived.sqlite"
        backup.extract_checked(archive, staged)
        with contextlib.closing(sqlite3.connect(staged)) as con:
            self.assertEqual(con.execute(
                "SELECT key FROM local_settings WHERE key IN (?,?)", keys
            ).fetchall(), [])
            # Simulate an archive produced by a version retaining these keys.
            con.executemany("INSERT INTO local_settings VALUES(?,?)",
                            [(keys[0], "/vault/one"), (keys[1], "old-id")])
            con.commit()
        import hashlib
        legacy = self.root / "with-destination.zip"
        with zipfile.ZipFile(archive) as source, zipfile.ZipFile(legacy, "w") as target:
            manifest = source.read("manifest.json")
            target.writestr("manifest.json", manifest)
            target.write(staged, "reader.sqlite")
            target.writestr("checksums.json", backup.json_bytes({
                "reader.sqlite": backup.digest(staged),
                "manifest.json": hashlib.sha256(manifest).hexdigest(),
            }))
        backup.restore(self.db, legacy, self.root / "previous.zip")
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            self.assertEqual(con.execute(
                "SELECT key FROM local_settings WHERE key IN (?,?)", keys
            ).fetchall(), [])
            self.assertEqual(con.execute(
                "SELECT value FROM local_settings WHERE key='vault_path'"
            ).fetchone(), ("original",))
            self.assertEqual(con.execute(
                "SELECT destination_id,content_hash FROM destination_export_records"
            ).fetchall(), [("old-id", "hash")])

    def test_existing_backup_is_not_overwritten(self):
        archive = self.root / "backup.zip"
        archive.write_text("existing")
        with self.assertRaises(FileExistsError):
            backup.snapshot(self.db, archive)
        self.assertEqual(archive.read_text(), "existing")

    def test_rejects_unexpected_archive_path(self):
        archive = self.root / "invalid.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr("../outside", "invalid")
        with self.assertRaises(ValueError):
            backup.restore(self.db, archive, self.root / "previous.zip")
        self.assertFalse((self.root / "previous.zip").exists())

    def test_corrupted_manifest_is_rejected(self):
        archive = self.root / "backup.zip"
        backup.snapshot(self.db, archive)
        bad = self.root / "bad.zip"
        with zipfile.ZipFile(archive) as source, zipfile.ZipFile(bad, "w") as target:
            for name in source.namelist():
                data = source.read(name)
                if name == "manifest.json":
                    manifest = json.loads(data)
                    manifest["createdAt"] = "modified"
                    data = json.dumps(manifest).encode()
                target.writestr(name, data)
        with self.assertRaises(ValueError):
            backup.restore(self.db, bad, self.root / "previous.zip")


    def test_import_idempotent_and_rejects_dangling_membership(self):
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.execute("DROP TABLE sync_identity")
            con.commit()
        data = {"formatVersion": 1,
                "subscriptions": [{"id": "old", "url": "https://example.test/rss",
                                   "name": "Example", "sourceType": "rss",
                                   "enabled": True, "retentionDays": None}],
                "folders": [{"id": "f", "name": "News"}],
                "memberships": [{"folderId": "f", "subscriptionId": "old"}]}
        path = self.root / "sources.json"
        path.write_text(json.dumps(data))
        backup.import_subscriptions(self.db, path)
        backup.import_subscriptions(self.db, path)
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            self.assertEqual(con.execute("SELECT count(*) FROM subscriptions").fetchone(), (1,))
            self.assertEqual(con.execute("SELECT count(*) FROM folder_subscriptions").fetchone(), (1,))
        data["memberships"][0]["folderId"] = "missing"
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            backup.import_subscriptions(self.db, path)


    def test_prepare_and_restart_restore(self):
        archive = self.root / "backup.zip"
        backup.snapshot(self.db, archive)
        backup.prepare_restore(self.db, archive)
        self.assertTrue((self.root / backup.PENDING / "ready").is_file())
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.execute("UPDATE local_settings SET value='changed' WHERE key='vault_path'")
            con.commit()
        with backup.locked_database(self.db):
            backup.restore_pending(self.db)
        self.assertFalse((self.root / backup.PENDING).exists())
        self.assertFalse((self.root / backup.PROCESSING).exists())
        self.assertEqual(len(list(self.root.glob(".shard-recovery-*/before.zip"))), 1)
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            self.assertEqual(con.execute("SELECT value FROM local_settings WHERE key='vault_path'").fetchone(), ("original",))

    def test_cancel_and_invalid_staging(self):
        archive = self.root / "backup.zip"
        backup.snapshot(self.db, archive)
        backup.prepare_restore(self.db, archive)
        backup.cancel_pending(self.db)
        self.assertFalse((self.root / backup.PENDING).exists())
        invalid = self.root / "invalid.zip"
        invalid.write_text("invalid")
        with self.assertRaises(zipfile.BadZipFile):
            backup.prepare_restore(self.db, invalid)
        self.assertFalse((self.root / backup.PENDING).exists())


    def test_restore_schema_v3_archive_into_current(self):
        old = self.root / "old.sqlite"
        with contextlib.closing(sqlite3.connect(self.db)) as src:
            with contextlib.closing(sqlite3.connect(old)) as dest:
                src.backup(dest)
                dest.execute("DROP TABLE article_aliases")
                dest.execute("DROP TABLE destination_export_records")
                dest.execute("PRAGMA user_version=3")
                dest.commit()
        manifest = backup.json_bytes({"formatVersion": 1, "schemaVersion": 3,
                                      "application": "Shard"})
        import hashlib
        archive = self.root / "v3.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.write(old, "reader.sqlite")
            z.writestr("manifest.json", manifest)
            z.writestr("checksums.json", backup.json_bytes({
                "reader.sqlite": backup.digest(old),
                "manifest.json": hashlib.sha256(manifest).hexdigest(),
            }))
        backup.prepare_restore(self.db, archive)
        with backup.locked_database(self.db):
            backup.restore_pending(self.db)
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            self.assertEqual(con.execute("PRAGMA user_version").fetchone(), (backup.SCHEMA,))
            self.assertIsNotNone(con.execute(
                "SELECT name FROM sqlite_schema WHERE name='article_aliases'").fetchone())
            self.assertEqual(con.execute(
                "SELECT value FROM local_settings WHERE key='vault_path'").fetchone(), ("original",))


    def test_old_v4_backup_without_indexes_is_restorable(self):
        archive = self.root / "old-v4.zip"
        old = self.root / "v4.sqlite"
        with contextlib.closing(sqlite3.connect(self.db)) as src:
            with contextlib.closing(sqlite3.connect(old)) as dest:
                src.backup(dest)
                dest.execute("DROP TABLE destination_export_records")
                dest.execute("PRAGMA user_version=4")
                dest.commit()
        import hashlib
        manifest = backup.json_bytes({"formatVersion": 1, "schemaVersion": 4,
                                      "application": "Shard"})
        with zipfile.ZipFile(archive, "w") as z:
            z.write(old, "reader.sqlite")
            z.writestr("manifest.json", manifest)
            z.writestr("checksums.json", backup.json_bytes({
                "reader.sqlite": backup.digest(old),
                "manifest.json": hashlib.sha256(manifest).hexdigest(),
            }))
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            for _, ddl in backup.READER_INDEXES.values():
                con.execute(ddl.replace("CREATE INDEX ", "CREATE INDEX IF NOT EXISTS ", 1))
            con.commit()
        backup.restore(self.db, archive, self.root / "previous.zip")
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            for name, (table, ddl) in backup.READER_INDEXES.items():
                self.assertEqual(con.execute(
                    "SELECT tbl_name,sql FROM sqlite_schema WHERE name=?", (name,)
                ).fetchone(), (table, ddl))
            backup.check_db(con)
            self.assertEqual(con.execute(
                "SELECT count(*) FROM destination_export_records").fetchone(), (0,))

    def test_modified_derived_index_is_rejected(self):
        with contextlib.closing(sqlite3.connect(self.db)) as con:
            con.execute("CREATE INDEX reader_feed_chronology ON feed_entries(id)")
            con.commit()
            with self.assertRaises(ValueError):
                backup.check_db(con)


if __name__ == "__main__":
    unittest.main()
