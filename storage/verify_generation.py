"""Check a schema-1 recovery folder with the SQLite CLI. No OpenMarks installation required."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import subprocess

FILES = ("library.sqlite", "schema.sql", "recover.sql", "Read-me.txt")
TABLES = ("library", "collections", "bookmarks", "tags", "bookmark_tags", "attachments", "tombstones")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_files(root):
    require(root.is_dir() and not root.is_symlink(), "Choose a regular revision directory")
    for name in FILES + ("COMPLETE", "SHA256SUMS"):
        path = root / name
        require(path.is_file() and not path.is_symlink(), f"Missing or linked file {name}")
        if name in ("COMPLETE", "SHA256SUMS"):
            require(path.stat().st_size <= 1024, "Oversized verification metadata")
    for suffix in ("-wal", "-shm", "-journal"):
        require(not os.path.lexists(root / ("library.sqlite" + suffix)), "Unexpected SQLite sidecar")
    lines = []
    for name in FILES:
        digest = sha256()
        with (root / name).open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        lines.append(f"{digest.hexdigest()}  {name}\n")
    manifest = "".join(lines).encode("ascii")
    require((root / "SHA256SUMS").read_bytes() == manifest, "Checksum mismatch")
    marker = sha256(manifest).hexdigest().encode("ascii")
    require((root / "COMPLETE").read_bytes() == marker, "Completion marker mismatch")
    return marker


def read_copy(root):
    marker = check_files(root)
    db = (root / "library.sqlite").absolute()

    def query(sql):
        raw = subprocess.check_output(
            ["sqlite3", "-init", os.devnull, "-readonly", "-batch", "-json", str(db),
             "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; " + sql], encoding="utf-8"
        )
        return json.loads(raw) if raw.strip() else []

    require(query("PRAGMA integrity_check") == [{"integrity_check": "ok"}], "Integrity check failed")
    require(not query("PRAGMA foreign_key_check"), "Broken relationships")
    require(query("PRAGMA user_version") == [{"user_version": 1}], "Expected schema 1")
    data = {"format": "openmarks", "version": 1}
    for name in TABLES:
        fields = ("id,bookmark_id,filename,media_type,sha256,hex(content) AS content"
                  if name == "attachments" else "*")
        data[name] = query(f"SELECT {fields} FROM {name} ORDER BY 1,2")
    require(len(data["library"]) == 1, "Missing library identity")
    for item in data["attachments"]:
        require(sha256(bytes.fromhex(item["content"])).hexdigest() == item["sha256"].lower(),
                "Attachment checksum mismatch")
    require(check_files(root) == marker, "The folder changed during recovery")
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--expect", type=Path, help="Independent expected JSON for this exact revision")
    parser.add_argument("--output", type=Path, help="Write a new, unencrypted JSON file")
    args = parser.parse_args()
    actual = read_copy(args.directory)
    version = subprocess.check_output(["sqlite3", "-version"], text=True).split()[0]
    print(platform.system(), platform.machine(), "SQLite CLI", version)
    print("Recovered revision", actual["library"][0]["revision"], "with", len(actual["bookmarks"]), "bookmarks")
    if args.expect:
        expected = json.loads(args.expect.read_text(encoding="utf-8"))
        for field in ("format", "version") + TABLES:
            require(actual[field] == expected[field], "Difference in " + field)
        print("PASS exact comparison of all seven tables and attachment digests")
    else:
        print("Checksums passed. Confirm identity and revision separately before relying on the copy.")
    if args.output:
        with args.output.open("x", encoding="utf-8") as out:
            json.dump(actual, out, ensure_ascii=False, separators=(",", ":"))
            out.write("\n")
        print("Wrote an unencrypted JSON copy.")


if __name__ == "__main__":
    try:
        os.umask(0o077)
        main()
    except (OSError, ValueError, subprocess.CalledProcessError, KeyError) as error:
        raise SystemExit(f"Recovery check failed. {error}")
