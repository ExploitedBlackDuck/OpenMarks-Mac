"""Exercise the extracted or source pilot with synthetic data only."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, os.environ.get("OM_PILOT", str(Path(__file__).resolve().parents[1]/"portable")))
import protected as secure
from protected import ProtectedSession, Session, writer, encode
from recover import read_source

PASSWORD = "temporary café 東京  "
ROW = dict(url="https://example.org/guide?q=a%2Fb#section-2",title="Bookmark sentinel",
           description="Protected test", collection="Study/Work", favorite=False, notes="A private test note",
           status="unread", tags=["one","résumé"])


class ProtectedTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="OM-pilot-")
        self.addCleanup(tmp.cleanup)
        self.parent = Path(tmp.name)
        self.copies = self.parent/"Backups"
        self.copies.mkdir()
        self.s = ProtectedSession.create(self.parent, PASSWORD)

    def assert_same_state(self, a, b):
        # Rust inspection has no presentation order. Compare every record and
        # field, including ordered tags. The UI sorts by modified date and ID.
        def by_id(state):
            return dict(state, bookmarks=sorted(state["bookmarks"], key=lambda row:row["id"]))
        self.assertEqual(by_id(a),by_id(b))

    def test_encrypted_only_and_explicit_export(self):
        s = self.s
        with self.assertRaises(ValueError):
            ProtectedSession.create(self.parent, "short")
        s.change("save", item=ROW)
        s.backup(self.copies)
        s.change("save", item=dict(ROW, title="Same URL", notes="Second note"))
        self.assertEqual(len(list(self.copies.glob("*.omlock"))), 2)
        for f in self.parent.rglob("*"):
            if f.is_file():
                self.assertFalse(f.name.startswith("Library.sqlite"))
                content = f.read_bytes()
                for marker in (PASSWORD.encode(), b"example.org", b"Bookmark sentinel", b"private test note"):
                    self.assertNotIn(marker, content)
        target = self.parent/"export.json"
        with self.assertRaises(ValueError):
            s.export(target)
        self.assertFalse(target.exists())
        s.export(target, allow_plaintext=True)
        self.assertEqual(json.loads(target.read_bytes()), read_source(s.folder, lambda:PASSWORD)[0])
        with self.assertRaises(FileExistsError):
            s.export(target, allow_plaintext=True)
        folder, state, document = s.folder, s.state, s.doc
        s.lock()
        self.assertIsNone(s.key)
        self.assertIsNone(s.doc)
        self.assertIsNone(s.state)
        with self.assertRaises(ValueError):
            s.change("save", item=ROW)
        with self.assertRaises(ValueError):
            ProtectedSession.open(folder,PASSWORD.strip())
        with self.assertRaises(ValueError):
            Session.open(folder)
        reopened = ProtectedSession.open(folder,PASSWORD)
        self.assert_same_state(reopened.state,state)
        self.assertEqual(reopened.doc,document)

    def test_stale_writer_and_rollback(self):
        s = self.s
        old = s.sealed.read_bytes()
        stale = ProtectedSession.open(s.folder,PASSWORD)
        s.change("save",item=ROW)
        current = s.sealed.read_bytes()
        self.assertNotEqual(current[24:36],old[24:36])
        with self.assertRaises(ValueError):
            stale.change("save",item=ROW)
        s.sealed.write_bytes(old)
        with self.assertRaises(ValueError):
            ProtectedSession.open(s.folder,PASSWORD)
        s.sealed.write_bytes(current)
        damaged = bytearray(current)
        damaged[-1] ^= 4
        s.sealed.write_bytes(damaged)
        with self.assertRaises(ValueError):
            s.change("save",item=ROW)
        with self.assertRaises(ValueError):
            ProtectedSession.open(s.folder,PASSWORD)
        self.assertEqual(s.sealed.read_bytes(),damaged)

    def test_locked_or_interrupted_before_commit(self):
        s = self.s
        previous = s.sealed.read_bytes()
        with writer(s.folder), self.assertRaises(ValueError):
            s.change("save",item=ROW)
        with patch.object(secure.os,"replace",side_effect=OSError("Disk full")), self.assertRaises(OSError):
            s.change("save",item=ROW)
        with patch.object(secure,"LIMIT",64), self.assertRaises(ValueError):
            s.change("save",item=ROW)
        self.assertEqual(s.sealed.read_bytes(),previous)
        self.assertEqual(s.state["revision"],0)
        self.assertEqual(ProtectedSession.open(s.folder,PASSWORD).state,s.state)
        self.assertEqual(sorted(f.name for f in s.folder.iterdir()),
                         [".openmarks-write","Library.omlock","Preferences.json"])

    def test_marker_failure_after_commit(self):
        s = self.s
        replace = os.replace
        def fail_marker(path,target):
            if target == s.marker:
                raise OSError("No space")
            replace(path,target)
        with patch.object(secure.os,"replace",side_effect=fail_marker):
            s.change("save",item=ROW)
        self.assertIn("marker failed",s.notice)
        reopened = ProtectedSession.open(s.folder,PASSWORD)
        self.assertEqual(reopened.state["revision"],1)
        self.assertEqual(read_source(s.folder,lambda:PASSWORD)[0]["bookmarks"][0]["notes_md"],ROW["notes"])
        reopened.change("save",item=ROW)
        self.assertEqual(json.loads(s.marker.read_bytes())["seenRevision"],2)

    def test_backup_disconnect_and_wrong_purpose(self):
        s = self.s
        s.change("save",item=ROW)
        s.backup(self.copies)
        copy = next(self.copies.glob("*.omlock"))
        stored = copy.read_bytes()
        moved = self.parent/"Disconnected"
        self.copies.rename(moved)
        self.copies.mkdir()
        s.change("save",item=dict(ROW,title="Latest"))
        self.assertIn("unavailable",s.notice)
        self.assertFalse(list(self.copies.iterdir()))
        self.assertEqual((moved/copy.name).read_bytes(),stored)
        s.backup(self.copies)
        fresh = next(self.copies.glob("*.omlock"))
        restored = ProtectedSession.restore(self.parent,fresh,PASSWORD)
        self.assert_same_state(restored.state,s.state)
        self.assertEqual(restored.doc,s.doc)
        self.assertEqual(restored.key.header,s.key.header)
        self.assertNotEqual(s.folder,restored.folder)
        self.assertNotEqual(s.sealed.read_bytes()[24:36],restored.sealed.read_bytes()[24:36])
        local = self.parent/"pretend-backup.omlock"
        local.write_bytes(s.sealed.read_bytes())
        with self.assertRaises(ValueError):
            ProtectedSession.restore(self.parent,local,PASSWORD)
        with self.assertRaises(ValueError):
            ProtectedSession.restore(self.parent,fresh,PASSWORD,reviewed=read_source(moved/copy.name,lambda:PASSWORD)[:2])

    def test_plain_to_separate_protected_copy(self):
        plain = Session.create(self.parent)
        plain.change("save",item=ROW)
        before = plain.db.read_bytes()
        doc,prefs,_ = read_source(plain.folder)
        protected = ProtectedSession.create(self.parent,PASSWORD,encode(doc),prefs)
        self.assertEqual(read_source(protected.folder,lambda:PASSWORD)[0],doc)
        self.assertEqual(plain.db.read_bytes(),before)
        protected.db.touch()
        with self.assertRaises(ValueError):
            protected.change("save",item=ROW)
        with self.assertRaises(ValueError):
            ProtectedSession.open(protected.folder,PASSWORD)


if __name__ == "__main__":
    unittest.main(verbosity=2)
