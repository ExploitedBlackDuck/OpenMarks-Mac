"""Read actual Swift backups and return pilot-made files for the native Swift tests."""
from pathlib import Path
import json
import os
import sys

sys.path.insert(0, os.environ.get("OM_PILOT", str(Path(__file__).resolve().parents[1]/"portable")))
from protected import ProtectedSession, encode, memory
from recover import read_source, require

source, trial = map(Path, sys.argv[1:])
password = "synthetic checkpoint only"
trial.mkdir()
original = source/"Backup.omlock"
expected = json.loads((source/"Expected-protected.json").read_bytes())
before = original.read_bytes()
s = ProtectedSession.restore(trial,original,password)
require(s._archive()==expected, "Changed a Mac record on restore")
for f in [source/"Protected profile", s.folder]:
    result = read_source(f,lambda:password)
    require(result[0]==expected, "Protected profile mismatch")
    copied = ProtectedSession.restore(trial,f,password,reviewed=result[:2])
    require(copied.doc==s.doc and copied.settings==s.settings, "Closed profile didn't survive recovery")

def publish(session, name):
    folder = trial/name
    folder.mkdir()
    session.backup(folder)
    session.destination = None
    file, = folder.glob("*.omlock")
    data, settings, _ = read_source(file,lambda:password)
    require(data==session._archive(), "Independent reader differed from Rust")
    require(settings["profiles"][0]["name"]=="Study" and settings["searches"][0]["query"]=="tag:news"
            and "target" not in settings["profiles"][0], "Portable settings changed")
    file.rename(trial/(name+".omlock"))

publish(s,"same")
s.change("save", item=dict(url="https://example.org/portable",title="Returned from the pilot",
    collection="Return",notes="Offline return · 東京",description="",tags=["one","résumé"],
    favorite=True,status="unread"))
publish(s,"newer")
(trial/"expected.json").write_bytes(s.doc)
new_data = s._archive()
require(new_data["attachments"] == expected["attachments"],"Attachment changed")
require(original.read_bytes()==before and s.sealed.read_bytes()[8:24]==before[8:24],"Source or salt changed")
# A separately edited copy can have the same revision but different contents.
other = ProtectedSession.restore(trial,original,password)
other.change("favorite",ids=[next(b["id"] for b in other.state["bookmarks"] if not b["trashed"])])
publish(other,"diverged")
require(other.state["revision"]==s.state["revision"],"Branch needs the same revision")
# Emulate a preference-only edit without changing the library revision.
other.settings["searches"].append({"name":"Pilot","query":"tag:sample","scope":"all"})
other._save(other.state,other.doc)
publish(other,"settings")
# A noncanonical row order shouldn't produce a spurious difference.
new_data["bookmarks"].reverse()
reordered = ProtectedSession.create(trial,password,encode(new_data),s.settings)
publish(reordered,"reordered")
require(memory(s.worker,"report",reordered.doc)==memory(s.worker,"report",s.doc),"Canonical report differs")
print("PASS Swift to encrypted pilot and independent recovery, settings, retained salt, altered order and revised backups")
