"""Produce disposable reference data. The independent reader doesn't import this generator."""
from contextlib import closing
from hashlib import sha256
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "storage"))
from check_recovery import seed

NOTE = "\nFinal offline edit · 東京 • déjà vu\n"
WHEN = "2026-12-15T12:30:00Z"
BLOB = b"\x00\xff\x01\x02\x03"
URL = "https://example.org/guide?q=a%2Fb#section-2"


def expected(rev):
    # Explicit expectations, independent of queries, the Rust export and generated database.
    def bookmark(i, collection, created, favorite, status, source, notes, **fields):
        b = dict(id=i, original_url=URL, title="A guide to backups", description="",
                 collection_id=collection, favorite=favorite, status=status, created=created,
                 notes_md=notes, modified="2026-12-11T12:00:00Z", last_opened=None, trashed_at=None,
                 source_path=source, source_md=None, revision=1)
        if source:
            b["source_md"] = (ROOT / "storage/examples" / source).read_bytes().decode()
        b.update(fields)
        return b
    return dict(format="openmarks", version=1, library=[dict(singleton=1, library_id="synthetic-library", revision=rev)],
        collections=[dict(id=i, parent_id=p, name=n, position=0)
                     for i,p,n in [("a",None,"Work"),("b","a","Reference"),("c",None,"Personal")]],
        bookmarks=[
            bookmark("bm-a","b","2026-12-10",1,"unread","guide.md",
                     "## Why I saved it\nCafé notes. Compare the recovery example.\n",
                     description="A synthetic reading copy"),
            bookmark("bm-b","c","2026-12-11",0,"read","review.md",
                     "Keep a second copy for the weekend.\n" + (NOTE if rev == 2 else ""),
                     last_opened="2026-12-11T12:00:00Z",
                     modified=WHEN if rev == 2 else "2026-12-11T12:00:00Z", revision=rev),
            bookmark("bm-c","a","2026-12-11",0,"archived",None,"Keep in Trash.",
                     title="Older note", original_url="https://example.org/old",trashed_at=WHEN)],
        tags=[dict(id=k,name=v) for k,v in [("l","later"),("r","résumé"),("s","sqlite")]],
        bookmark_tags=[dict(bookmark_id="bm-"+k, tag_id=t, position=p)
                       for k,t,p in [("a","r",1),("a","s",0),("b","l",0),("b","s",1)]],
        attachments=[dict(id=i, bookmark_id=b, filename=n, media_type=t, sha256=sha256(d).hexdigest(),
                          content=d.hex().upper()) for i,b,n,t,d in [
            ("file1","bm-a","résumé.txt","text/plain","My independent copy. Café.\n".encode()),
            ("file2","bm-b","CON.txt","application/octet-stream",BLOB)]],
        tombstones=[dict(kind="bookmark",id="old",deleted_at="2026-12-11T00:00:00Z",revision=1)])


def generate(folder, worker):
    folder.mkdir()
    live = folder / "Closed profile"
    live.mkdir()
    database = live / "Library.sqlite"
    with closing(sqlite3.connect(database)) as conn:
        seed(conn)
        with conn:
            conn.execute("""INSERT INTO bookmarks(id,original_url,title,notes_md,collection_id,favorite,status,
                created,modified,trashed_at,revision) VALUES('bm-c','https://example.org/old',
                'Older note','Keep in Trash.','a',0,'archived','2026-12-11','2026-12-11T12:00:00Z',?,1)""",(WHEN,))
            conn.execute("INSERT INTO attachments VALUES('file2','bm-b','CON.txt','application/octet-stream',?,?)",
                         (sha256(BLOB).hexdigest(),BLOB))
    for revision in (1,2):
        if revision == 2:
            with closing(sqlite3.connect(database)) as db, db:
                db.execute("UPDATE bookmarks SET notes_md=notes_md||?, revision=2, modified=? WHERE id='bm-b'", (NOTE,WHEN))
                db.execute("UPDATE library SET revision=2")
        reference = expected(revision)
        data = json.loads(subprocess.check_output([worker,"export",database]))
        for table in reference:
            if reference[table] != data[table]:
                raise ValueError("Fixture differs from hand-written expectation for " + table)
        (folder / f"Expected-{revision}.json").write_bytes(json.dumps(reference,ensure_ascii=False,indent=2).encode())
        copy = Path(subprocess.check_output([worker,"publish",database,folder]).decode().strip())
        copy.rename(folder / f"Revision-{revision}")
    settings = dict(seenLibrary="synthetic-library",seenRevision=2,profileLibrary="synthetic-library",
                    profiles=[dict(name="Reading",folders=["b"],skip=["bm-b"],target="omit-device-code")],
                    searches=[dict(name="Index",query="tag:sqlite",scope="all")])
    (live / "Preferences.json").write_bytes(json.dumps(settings).encode())
    for filename in ["recover.py","read_encrypted.py","schema.sql","verify_generation.py","Recover.ps1"]:
        shutil.copyfile(ROOT/"storage"/filename,folder/filename)
    shutil.copyfile(ROOT/"tests/verify_trial.py",folder/"verify_trial.py")


if __name__ == "__main__":
    generate(Path(sys.argv[1]),Path(sys.argv[2]))
