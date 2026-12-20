"""Check authenticated offline recovery without any working OpenMarks executable."""
from pathlib import Path
import json
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"storage"))
from recover import read_source, write_bundle, require

root = Path(sys.argv[1])
password = lambda: "synthetic checkpoint only"


def refused(file, key=password):
    try:
        read_source(file,key)
    except ValueError:
        return
    raise RuntimeError("Unexpected encrypted recovery success")


with TemporaryDirectory() as tmp:
    dest = Path(tmp)
    source = root / "Backup.omlock"
    refused(source,lambda: "wrong synthetic password")
    bad = dest / "changed.omlock"
    content = source.read_bytes()
    for index in (5,13,30,85,len(content)-1):
        changed = bytearray(content)
        changed[index] ^= 1
        bad.write_bytes(changed)
        refused(bad)
    bad.write_bytes((root/"Protected profile/Library.omlock").read_bytes())
    refused(bad)
    doc, prefs, kind = read_source(bad,password,local=True)
    write_bundle(dest/"Recovered",doc,prefs,kind)
    require(json.loads((dest/"Recovered/Library.json").read_bytes()) ==
            json.loads((root/"Expected-protected.json").read_bytes()), "Recovered fields")
    require("not portable" not in (dest/"Recovered/Profiles.json").read_text(), "Device binding included")
    print("PASS protected offline extraction, wrong password, five altered regions and wrong file purpose")
