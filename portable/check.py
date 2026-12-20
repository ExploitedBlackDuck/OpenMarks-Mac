"""Rehearse an offline save, interruption, reopen, recovery and fresh restore."""
import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from session import HERE, Session, matches, encode, WORKER

sys.path.insert(0,str(HERE/"Recovery" if (HERE/"Recovery").is_dir() else HERE.parent/"storage"))
from recover import read_source, write_bundle, require


def refusal(fn):
    try:
        fn()
    except (OSError, ValueError):
        return
    raise AssertionError("Operation should have been refused.")


def check(worker=WORKER):
    with TemporaryDirectory(prefix="OM-Desktop-") as tmp:
        parent = Path(tmp) / "Study · Café 東京"
        parent.mkdir()
        s = Session.create(parent, worker=worker)
        b = dict(url="https://example.org/guide?q=a%2Fb#section-2",title="Guide",description="Reading",
                 collection="Study/Work",favorite=False,notes="Original",status="unread",tags=["one","résumé"])
        s.change("save",item=b)
        ident = s.state["bookmarks"][0]["id"]
        saved = Session.open(s.folder,worker)
        saved.change("save",item=dict(b,notes="Second purpose",collection="Home",title="Two"))
        refusal(lambda:s.change("favorite",ids=[ident]))
        require(len(saved.state["bookmarks"])==2,"Lost duplicate URL")
        require(all(row["url"]==b["url"] for row in saved.state["bookmarks"]),"URL changed")
        second = next(row["id"] for row in saved.state["bookmarks"] if row["id"]!=ident)
        saved.change("save",item=dict(b,id=ident,notes="Latest offline edit • 東京"))
        saved.change("favorite",ids=[ident])
        saved.change("save",item=dict(b,id=second,status="archived",notes="Second purpose"))
        favorites = [row for row in saved.state["bookmarks"] if matches(row,"Favorites","résumé 東京")]
        require(len(favorites)==1 and favorites[0]["id"]==ident,"Search and favorite")
        saved.change("trash",ids=[second])
        reopened = Session.open(s.folder,worker)
        require(sum(matches(row,"Trash","") for row in reopened.state["bookmarks"])==1,"Trash restart")
        reopened.change("restore",ids=[second])
        require(sum(matches(row,"Archived","") for row in reopened.state["bookmarks"])==1,"Restore archive")
        refusal(lambda:reopened.change("save",item=dict(b,url="file:///private")))
        print("PASS desktop creation, reopen, URL duplicates, search, edit, favorite, archive, Trash, restore and stale writer")

        backup = parent/"Recovery"
        backup.mkdir()
        reopened.backup(backup)
        previous = next(backup.iterdir())
        old = read_source(previous)[0]
        moved = parent/"Disconnected"
        backup.rename(moved)
        backup.mkdir()
        reopened.change("save",item=dict(b,id=ident,notes="Final committed change · 東京",favorite=True))
        require("unavailable" in reopened.notice and not list(backup.iterdir()),"Replacement folder used")
        current = read_source(s.folder)[0]
        require(old["library"][0]["revision"]+1 == current["library"][0]["revision"],"Stale backup detection")
        require(any(r["notes_md"]=="Final committed change · 東京" for r in current["bookmarks"]),"Last edit missing")
        require(old==read_source(moved/previous.name)[0],"Last backup damaged")
        reopened.backup(backup)
        reopened.change("favorite",ids=[ident])
        require("verified" in reopened.notice,"Automatic backup not verified")
        doc = read_source(s.folder)[0]
        require(any(read_source(folder)[0]==doc for folder in backup.iterdir()),"Current backup differs")
        exported = parent/"Full.json"
        reopened.export(exported)
        refusal(lambda:reopened.export(exported))
        require(json.loads(exported.read_bytes())==doc,"Working and exported records differ")
        print("PASS disconnected destination, preserved backup, later working edit, explicit switch and verified automatic copy")
        restored = Session.create(parent,encode(doc),worker=worker)
        require(restored.folder!=s.folder and read_source(restored.folder)[0]==doc,"Restore differs")
        refusal(lambda:Session.create(parent,b'{}',worker))
        write_bundle(parent/"Independent", *read_source(restored.folder))
        require(json.loads((parent/"Independent/Library.json").read_bytes()) == doc,"Recovery differs")
        print("PASS independent plaintext recovery and complete Rust restore in a separate directory")


if __name__ == "__main__":
    os.umask(0o077)
    check()
