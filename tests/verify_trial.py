"""Offline Mac transfer check. No OpenMarks installation or live data is needed."""
import argparse
import json
from pathlib import Path
import platform
import sqlite3
from tempfile import TemporaryDirectory
from recover import read_source, write_bundle, require, TABLES, checksum


def compare(doc, reference):
    require(set(doc) == set(reference), "Unexpected top-level fields")
    for field in ("version","format",*TABLES):
        require(doc[field] == reference[field], "Mismatch in " + field)


def run(root, protected):
    print(platform.system(), platform.machine(), "Python", platform.python_version(), "SQLite", sqlite3.sqlite_version)
    with TemporaryDirectory(prefix="om-trial-") as tmp:
        for name,rev in (("Revision-1",1),("Revision-2",2),("Closed profile",2)):
            reference = json.loads((root / f"Expected-{rev}.json").read_bytes())
            result = read_source(root / name, expected="synthetic-library", minimum=rev)
            compare(result[0], reference)
            target = Path(tmp) / name
            write_bundle(target,*result)
            compare(json.loads((target/"Library.json").read_bytes()),reference)
            require(checksum(target/"SHA256SUMS") == (target/"COMPLETE").read_text(), "Missing completion marker")
            for index,row in enumerate(reference["attachments"],1):
                require(checksum(target/"Attachments"/f"{index:06}.bin") == row["sha256"],"Binary mismatch")
            require(len(reference["bookmarks"])==3 and len(reference["tombstones"])==1,"Incomplete expectations")
            if name == "Closed profile":
                prefs = json.loads((target/"Profiles.json").read_bytes())
                require(prefs["paths"] == {"b":"Work/Reference"} and prefs["searches"][0]["query"]=="tag:sqlite"
                        and "target" not in prefs["profiles"][0], "Profile mapping or privacy")
            print("PASS",name,"revision",rev,"all seven tables and both files match")
        if protected:
            password = lambda: "synthetic checkpoint only"
            original = json.loads((root/"Expected-protected.json").read_bytes())
            for source in ("Backup.omlock", "Protected profile"):
                recovered, prefs, _ = read_source(root/source, password)
                compare(recovered, original)
                require(prefs["profiles"][0]["name"]=="Study" and "target" not in prefs["profiles"][0]
                        and prefs["searches"][0]["query"]=="tag:news","Portable settings mismatch")
                print("PASS",source,"all seven tables, attachments, profiles and saved searches")
        else:
            print("Encrypted checks skipped. Use --protected with the Mac encrypted fixtures.")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--protected",action="store_true")
    ap.add_argument("--fixtures",type=Path,default=Path(__file__).resolve().parent)
    args = ap.parse_args()
    run(args.fixtures, args.protected)
