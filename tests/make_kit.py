"""Build a synthetic transfer kit and check the independent reader before packaging."""
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "storage"))
from check_recovery import seed, SENTENCE, TABLES

cli = ROOT / "target/OpenMarks.app/Contents/Helpers/openmarks"
out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True, exist_ok=True)
with TemporaryDirectory() as temp:
    root = Path(temp)
    live = root / "live.sqlite"
    conn = sqlite3.connect(live)
    try:
        seed(conn)
        with conn:
            conn.execute("UPDATE bookmarks SET notes_md=notes_md||?,modified=?,revision=2 WHERE id='bm-b'",
                         (SENTENCE, "2026-12-12T12:00:00Z"))
            conn.execute("UPDATE library SET revision=2")
        expected = {"format": "openmarks", "version": 1}
        conn.row_factory = sqlite3.Row
        for table in TABLES:
            rows = conn.execute(f"SELECT * FROM {table} ORDER BY 1,2")
            expected[table] = [dict(row) for row in rows]
        for item in expected["attachments"]:
            item["content"] = item["content"].hex().upper()
    finally:
        conn.close()
    source = Path(subprocess.check_output([cli, "publish", live, root], text=True).strip())
    live.unlink()
    kit = root / "kit"
    kit.mkdir()
    shutil.copytree(source, kit / "Revision-2")
    shutil.copyfile(ROOT / "storage/verify_generation.py", kit / "verify_generation.py")
    shutil.copyfile(ROOT / "tests/Transfer.md", kit / "README.md")
    (kit / "Expected.json").write_text(json.dumps(expected, ensure_ascii=False), encoding="utf-8")
    reader = [sys.executable, "verify_generation.py", "Revision-2", "--expect", "Expected.json"]
    recovered = root / "recovered.json"
    subprocess.run([*reader, "--output", recovered], cwd=kit, check=True)
    dest = root / "fresh.sqlite"
    subprocess.run([cli,"init",dest],check=True,stdout=subprocess.DEVNULL)
    subprocess.run([cli,"restore",dest],input=recovered.read_bytes(),check=True,stdout=subprocess.DEVNULL)
    if json.loads(subprocess.check_output([cli,"export",dest])) != expected:
        raise ValueError("Independent extraction didn't round-trip")
    print("PASS restored independently extracted JSON into an empty Rust library")
    for file in kit.rglob("*"):
        target = out / file.relative_to(kit)
        if file.is_dir():
            target.mkdir(exist_ok=True)
        elif not target.exists():
            shutil.copyfile(file, target)
        elif target.read_bytes()!=file.read_bytes():
            raise SystemExit("Use an empty test kit directory to preserve previous files.")
