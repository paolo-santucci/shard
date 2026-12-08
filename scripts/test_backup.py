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
            con.execute("PRAGMA user_version=3")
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


if __name__ == "__main__":
    unittest.main()
