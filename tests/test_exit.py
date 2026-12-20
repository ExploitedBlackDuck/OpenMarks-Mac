"""Exit rehearsal on synthetic profiles. Needs a built Rust worker, Python and PyYAML."""
from contextlib import closing
from pathlib import Path
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest

from portable_fixture import generate, expected, ROOT
from interrupted import prepare
from recover import read_source, write_bundle, checksum, snapshot

EXE = "openmarks.exe" if os.name=="nt" else "openmarks"
BIN = ROOT / "target/debug" / EXE


class ExitTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.kit = self.root / "Kit"
        generate(self.kit,BIN)
        self.profile = self.kit / "Closed profile"
        self.db = self.profile / "Library.sqlite"
        self.out = self.root / "Recovery #2 · 東京"

    def test_no_app_required(self):
        subprocess.run([sys.executable,"-S",self.kit/"verify_trial.py"],check=True,cwd=self.root)
        call = [sys.executable,"-S",self.kit/"recover.py",self.profile,"--output",self.out,
                "--expect-library","synthetic-library","--min-revision","2"]
        subprocess.run(call,cwd=self.root,check=True,stdout=subprocess.DEVNULL)
        before = checksum(self.out/"Library.json")
        self.assertNotEqual(0,subprocess.run(call,capture_output=True).returncode)
        self.assertEqual(before,checksum(self.out/"Library.json"))
        self.assertFalse((self.out/"Attachments/CON.txt").exists())
        self.assertIn("東京",(self.out/"Bookmarks.html").read_text(encoding="utf-8"))
        new = self.root/"New library.sqlite"
        subprocess.run([BIN,"init",new],check=True,stdout=subprocess.DEVNULL)
        subprocess.run([BIN,"restore",new],input=(self.out/"Library.json").read_bytes(),
                       check=True,stdout=subprocess.DEVNULL)
        self.assertEqual(json.loads(subprocess.check_output([BIN,"export",new])),expected(2))

    def test_child_collection_precedes_parent(self):
        data = expected(2)
        data["collections"].reverse()
        archive = self.root/"Unordered.json"
        archive.write_bytes(json.dumps(data).encode())
        self.assertEqual(read_source(archive)[0],data)

    def test_stale_missing_and_mixed(self):
        with self.assertRaises(ValueError):
            read_source(self.kit/"Revision-1",minimum=2)
        with self.assertRaises(ValueError):
            read_source(self.profile,expected="other")
        (self.profile/"Preferences.json").write_text('{"seenLibrary":"synthetic-library","seenRevision":3}')
        with self.assertRaises(ValueError):
            read_source(self.profile)
        (self.profile/"Library.omlock").write_bytes(b"dummy")
        with self.assertRaises(ValueError):
            read_source(self.profile)
        folder = self.kit/"Revision-2"
        (folder/"COMPLETE").unlink()
        with self.assertRaises(ValueError):
            read_source(folder)
        with (self.kit/"Revision-1/library.sqlite").open("ab") as f:
            f.write(b"bad")
        with self.assertRaises(ValueError):
            read_source(self.kit/"Revision-1")

    def test_hot_journal_preserves_last_commit_and_original(self):
        directory = self.root/"Stopped"
        prepare(BIN,directory)
        original = snapshot(list(directory.iterdir()))
        doc, _, _ = read_source(directory)
        self.assertEqual(doc,json.loads((directory/"Expected.json").read_bytes()))
        self.assertEqual(original,snapshot(list(directory.iterdir())))

    def test_last_edit_in_wal(self):
        # The active connection exists only to make a stable closed copy with an uncheckpointed edit.
        directory = self.root/"Retained"
        with closing(sqlite3.connect(self.db)) as db:
            db.executescript("""PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
                BEGIN; UPDATE library SET revision=3;
                UPDATE bookmarks SET notes_md='Newest saved text', revision=3 WHERE id='bm-b'; COMMIT;""")
            shutil.copytree(self.profile,directory)
        prefs = directory/"Preferences.json"
        prefs.write_text('{"seenLibrary":"synthetic-library","seenRevision":3}')
        self.assertTrue((directory/"Library.sqlite-wal").exists())
        before = snapshot(list(directory.iterdir()))
        doc, _, _ = read_source(directory)
        self.assertEqual(doc["bookmarks"][1]["notes_md"],"Newest saved text")
        self.assertEqual(before,snapshot(list(directory.iterdir())))
        (directory/"Library.sqlite-wal").unlink()
        with self.assertRaises(ValueError):
            read_source(directory)

    def test_unsafe_names_and_text_are_inert(self):
        with closing(sqlite3.connect(self.db)) as conn, conn:
            conn.execute("UPDATE attachments SET filename='../escape.html'")
            conn.execute("UPDATE bookmarks SET title='<script>don’t render</script>'")
        write_bundle(self.out,*read_source(self.profile))
        text = (self.out/"Bookmarks.html").read_text(encoding="utf-8")
        self.assertNotIn("<script>", text)
        self.assertIn("&lt;script&gt;",text)
        self.assertFalse((self.out/"escape.html").exists())
        self.assertEqual(sorted(p.name for p in (self.out/"Attachments").iterdir()),
                         ["000001.bin","000002.bin"])

    def test_corrupt_rows_never_create_output(self):
        src = self.root/"Broken.json"
        for bad in [
                lambda x:x["attachments"][0].update(content="FF"),
                lambda x:x["bookmarks"][1].update(original_url="javascript:no"),
                lambda x:x["bookmarks"][0].update(collection_id="absent"),
                lambda x:x["library"][0].update(revision=0),
                lambda x:x["collections"][0].update(parent_id="b"),
                lambda x:x["bookmarks"][0].update(id="old")]:
            doc = expected(2)
            bad(doc)
            src.write_bytes(json.dumps(doc).encode())
            with self.assertRaises((ValueError,sqlite3.Error)):
                write_bundle(self.out,*read_source(src))
            self.assertFalse(self.out.exists())

    def test_symlink_and_unknown_sidecar(self):
        if os.name!="nt":
            link = self.root/"alias"
            link.symlink_to(self.profile,target_is_directory=True)
            with self.assertRaises(ValueError):
                read_source(link)
            (self.profile/"Library.sqlite-wal").symlink_to(self.db)
            with self.assertRaises(ValueError):
                read_source(self.profile)
        (self.kit/"Revision-1/library.sqlite-wal").touch()
        with self.assertRaises(ValueError):
            read_source(self.kit/"Revision-1")


if __name__ == "__main__":
    unittest.main(verbosity=2)
