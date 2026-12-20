"""Compare the two manual Mac exports with an independently read recovery copy."""
import hashlib
import json
from pathlib import Path
import subprocess

path = Path(__file__).resolve().parents[1] / "target" / "panel-fixtures"
raw = (path / "OpenMarks.json").read_bytes()
assert raw == (path / "Restored.json").read_bytes(), "Export changed on restore"
data = json.loads(raw)
assert data["format"] == "openmarks" and data["version"] == 1
notes = {row["id"]: row for row in data["bookmarks"]}
assert len(data["bookmarks"]) == 2 and set(notes) == {"bm-a", "bm-b"}
assert {row["original_url"] for row in notes.values()} == {
    "https://example.org/guide?q=a%2Fb#section-2"
}
for key, name in [("bm-a", "guide.md"), ("bm-b", "review.md")]:
    assert notes[key]["source_md"] == (path / name).read_text(encoding="utf-8")
assert {row["favorite"] for row in notes.values()} == {0, 1}
assert {row["status"] for row in notes.values()} == {"unread", "read"}
print("PASS two native JSON exports are byte-identical and preserve both Markdown notes")


def query(db, sql):
    result = subprocess.check_output(["sqlite3", "-readonly", "-json", str(db), sql])
    return json.loads(result or "[]")


def normalize(rows):
    return sorted(json.dumps(row, sort_keys=True) for row in rows)


copies = []
for marker in (path / "Recovery").glob("OpenMarks-*/COMPLETE"):
    db = marker.parent / "library.sqlite"
    if db.is_file() and query(db, "SELECT * FROM library") == data["library"]:
        copies.append(db)
assert copies, "No recovery copy matching the exported library and revision"
tables = ["library", "collections", "bookmarks", "bookmark_tags", "tags", "attachments", "tombstones"]
for db in copies:
    assert query(db, "PRAGMA integrity_check") == [{"integrity_check": "ok"}]
    assert not query(db, "PRAGMA foreign_key_check")
    for table in tables:
        assert normalize(query(db, f"SELECT * FROM {table}")) == normalize(data[table]), table
    for line in (db.parent / "SHA256SUMS").read_text().splitlines():
        digest, file = line.split(maxsplit=1)
        assert file in {"library.sqlite", "schema.sql", "Read-me.txt", "recover.sql"}
        assert hashlib.sha256((db.parent / file).read_bytes()).hexdigest() == digest
print("PASS SQLite CLI matched all seven tables, integrity, foreign keys and file digests")
