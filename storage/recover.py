"""Recover a closed OpenMarks profile, verified generation, encrypted backup or full JSON archive."""
import argparse
import getpass
import hashlib
import html
import json
import os
from pathlib import Path
import re
import sqlite3
import stat
import tempfile
import warnings
from contextlib import closing
from urllib.parse import urlsplit

from verify_generation import TABLES, check_files, require

BASE = Path(__file__).resolve().parent
LIMIT = 256 * 1024 * 1024
PREFS = "Preferences.json"
SIDE = ("-journal", "-wal", "-shm")


def regular(path, directory=False):
    info = path.lstat()
    require(not (getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT),
            "Choose a local copy without reparse points.")
    require((stat.S_ISDIR if directory else stat.S_ISREG)(info.st_mode),
            "Choose regular files and folders without symbolic links.")
    return info


def exists(path):
    return os.path.lexists(path)


def unique(entries):
    result = {}
    for k, v in entries:
        require(k not in result, "Duplicate JSON key.")
        result[k] = v
    return result


def decode(raw):
    obj = json.loads(raw.decode("utf-8"), object_pairs_hook=unique)
    require(isinstance(obj, dict), "Expected a JSON object.")
    return obj


def read_file(path, limit=LIMIT):
    size = regular(path).st_size
    require(0 < size <= limit, "Empty or oversized input file.")
    with path.open("rb") as stream:
        raw = stream.read(size + 1)
    require(len(raw) == size, "Input changed during recovery.")
    return raw


def checksum(path, copy=None):
    regular(path)
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
            if copy is not None:
                copy.write(block)
    return h.hexdigest()


def snapshot(files, dest=None):
    result = {}
    for path in files:
        if exists(path):
            regular(path)
            if dest:
                with (dest / path.name).open("xb") as out:
                    result[path.name] = checksum(path, out)
            else:
                result[path.name] = checksum(path)
    return result


def check_db(conn):
    require(conn.execute("PRAGMA user_version").fetchone() == (1,), "Unknown library schema.")
    require(conn.execute("PRAGMA integrity_check").fetchall() == [("ok",)], "Damaged database.")
    require(not conn.execute("PRAGMA foreign_key_check").fetchone(), "Broken relationships.")


def extract(db):
    # Run SQLite's normal crash recovery only in the disposable directory.
    with closing(sqlite3.connect(db.as_uri() + "?mode=rw", uri=True)) as conn:
        conn.execute("PRAGMA trusted_schema=OFF")
        conn.execute("PRAGMA temp_store=MEMORY")
        conn.execute("PRAGMA query_only=ON")
        check_db(conn)
        tables = conn.execute("SELECT type,name FROM sqlite_schema WHERE type IN ('table','view','trigger')").fetchall()
        require(set(tables) == {("table", n) for n in TABLES}, "Unexpected tables, views or triggers.")
        data = {"format": "openmarks", "version": 1}
        conn.row_factory = sqlite3.Row
        for name in TABLES:
            rows = [dict(r) for r in conn.execute(f"SELECT * FROM {name} ORDER BY 1,2")]
            if name == "attachments":
                for row in rows:
                    require(isinstance(row.get("content"), bytes), "Missing attachment data.")
                    row["content"] = row["content"].hex().upper()
            data[name] = rows
    return data


def paths_for(doc):
    by_id = {row["id"]: row for row in doc["collections"]}
    result = {}
    for ident in by_id:
        parts, current = [], ident
        while current is not None:
            require(current in by_id and len(parts) < 32, "Missing, cyclic or deeply nested collection.")
            row = by_id[current]
            part = row["name"]
            require(part and "/" not in part and part == part.strip(), "Invalid collection name.")
            parts.append(part)
            current = row["parent_id"]
        result[ident] = "/".join(reversed(parts))
    require(len(set(result.values())) == len(result), "Duplicate collection path.")
    return result


def validate(doc):
    require(set(doc) == {"format", "version", *TABLES} and doc["format"] == "openmarks"
            and type(doc["version"]) is int and doc["version"] == 1, "Expected a full schema 1 archive.")
    # Use the reader's known schema, never SQL from a supplied recovery folder.
    with closing(sqlite3.connect(":memory:")) as check:
        check.executescript((BASE / "schema.sql").read_text(encoding="utf-8"))
        # Child collection IDs may sort before their parents. Keep foreign
        # keys deferred across the metadata queries as well as all inserts.
        check.execute("BEGIN")
        check.execute("PRAGMA defer_foreign_keys=ON")
        for table in TABLES:
            require(type(doc[table]) is list, "Expected list for " + table)
            fields = {row[1]: row[2] for row in check.execute(f"PRAGMA table_info({table})")}
            insert = f"INSERT INTO {table} VALUES(" + ",".join("?" for _ in fields) + ")"
            for row in doc[table]:
                require(type(row) is dict and row.keys() == fields.keys(), "Unexpected fields in " + table)
                values = []
                for key, kind in fields.items():
                    value = row[key]
                    if kind == "BLOB":
                        require(isinstance(value, str) and re.fullmatch("[a-fA-F0-9]*", value),
                                "Invalid attachment encoding.")
                        value = bytes.fromhex(value)
                        require(isinstance(row["sha256"], str) and
                                hashlib.sha256(value).hexdigest() == row["sha256"].lower(),
                                "Attachment checksum mismatch.")
                    elif value is not None:
                        require(type(value) is int if kind == "INTEGER" else
                                isinstance(value, str) and "\x00" not in value, "Wrong field type in " + table)
                    values.append(value)
                check.execute(insert, values)
        check.commit()
        check_db(check)
    require(len(doc["library"]) == 1, "Missing library identity.")
    identity = doc["library"][0]
    revision = identity["revision"]
    require(identity["library_id"] and 0 <= revision <= 9007199254740991, "Invalid identity or revision.")
    deleted = {r["id"] for r in doc["tombstones"] if r["kind"] == "bookmark"}
    for row in doc["tombstones"] + doc["bookmarks"]:
        require(1 <= row["revision"] <= revision, "Record outside library revision.")
    for row in doc["bookmarks"]:
        require(row["id"] and row["id"] not in deleted, "Missing or permanently deleted bookmark ID.")
        url = row["original_url"]
        parts = urlsplit(url)
        require(parts.scheme in ("http", "https") and parts.hostname and parts.username is None
                and "%" not in parts.netloc and "\\" not in url and not re.search(r"[\s\x00-\x1f\x7f]", url)
                and (parts.port is None or 0 <= parts.port <= 65535), "Invalid bookmark address.")
    return paths_for(doc)


def check_identity(marker, identity):
    known = marker.get("seenLibrary", marker.get("library"))
    seen = marker.get("seenRevision", marker.get("last", 0))
    require(type(seen) is int and 0 <= seen <= identity["revision"],
            "The copy is older than the recorded revision.")
    require((known is None and not seen) or known == identity["library_id"],
            "This copy belongs to another library.")


def portable(prefs, identity, paths):
    if prefs is None:
        return None
    require(prefs.get("profileLibrary", identity) == identity, "Profiles belong to another library.")
    profiles, searches = [], []
    for row in prefs.get("profiles", []):
        require(isinstance(row, dict) and isinstance(row.get("name"), str)
                and all(isinstance(row.get(k), list) and all(isinstance(x,str) for x in row[k])
                        for k in ("folders","skip")), "Invalid profile.")
        profiles.append({k: row[k] for k in ("name", "folders", "skip")})
    for row in prefs.get("searches", []):
        require(isinstance(row, dict) and all(isinstance(row.get(k), str) for k in ("name","query","scope")),
                "Invalid saved search.")
        searches.append({k: row[k] for k in ("name","query","scope")})
    used = {key for row in profiles for key in row["folders"]}
    return {"format":"openmarks-profiles-1", "library":identity, "profiles":profiles,
            "searches":searches, "paths":{k:v for k,v in paths.items() if k in used}}


def unseal(file, purpose, password):
    try:
        from cryptography.exceptions import InvalidTag
        from read_encrypted import recover
    except ImportError as exc:
        raise ValueError("Encrypted recovery needs Python cryptography with Argon2id.") from exc
    raw = read_file(file)
    require(raw.startswith(b"OMLOCK01"), "Invalid encrypted file.")
    try:
        archive, prefs = recover(raw, password(), purpose)
    except InvalidTag as exc:
        raise ValueError("Wrong passphrase, file purpose or damaged encrypted file.") from exc
    require(isinstance(prefs, dict), "Invalid settings.")
    return decode(archive), prefs


def read_source(source, password=getpass.getpass, expected=None, minimum=0, local=False):
    source = Path(source).absolute()
    prefs, marker, manifest = None, {}, None
    if source.is_dir():
        regular(source, directory=True)
        if any(exists(source / f) for f in ("COMPLETE", "SHA256SUMS", "recover.sql", "schema.sql")):
            kind = "verified generation"
            manifest = check_files(source)
            db = source / "library.sqlite"
        else:
            # On case-insensitive filesystems a damaged generation must not
            # accidentally be treated as a working database.
            require("library.sqlite" not in {child.name for child in source.iterdir()},
                    "A recovery generation needs its completion files.")
            control = source / PREFS
            if exists(control):
                marker = decode(read_file(control, 16 * 1024 * 1024))
            sealed, db = source / "Library.omlock", source / "Library.sqlite"
            if exists(sealed) or marker.get("protected"):
                require(not exists(db) and exists(sealed), "Missing protected library or mixed working files.")
                kind = "protected profile"
                stamp = snapshot([sealed, control])
                doc, prefs = unseal(sealed, "local", password)
                require(stamp == snapshot([sealed, control]), "Protected profile changed during recovery.")
                if PREFS in stamp:
                    marker = decode(read_file(control, 16 * 1024 * 1024))
                db = None
            else:
                kind = "closed profile"
                require(exists(db), "Select a closed profile or a complete generation folder.")
                prefs = marker if exists(control) else None
        if db:
            files = [db] + [db.with_name(db.name + s) for s in SIDE]
            if not manifest:
                files.append(source / PREFS)
            with tempfile.TemporaryDirectory(prefix="om-recovery-") as temp:
                root = Path(temp).resolve()
                before = snapshot(files, root)
                require(not (db.name+"-wal" in before and db.name+"-journal" in before),
                        "Conflicting SQLite journals. Keep the complete original.")
                require(db.name+"-shm" not in before or db.name+"-wal" in before, "Missing WAL file.")
                # SQLite rebuilds the shared-memory index from the adjacent WAL.
                (root / (db.name+"-shm")).unlink(missing_ok=True)
                if not manifest and PREFS in before:
                    marker = prefs = decode(read_file(root / PREFS, 16 * 1024 * 1024))
                    require(not marker.get("protected"), "Expected the protected working file.")
                doc = extract(root / db.name)
                require(before == snapshot(files), "Source changed. Close the app and copy the full folder again.")
            if manifest:
                require(check_files(source) == manifest, "Generation changed during recovery.")
    elif source.suffix.lower() == ".omlock":
        purpose = "local" if local or source.name == "Library.omlock" else "backup"
        kind = "protected " + purpose
        doc, prefs = unseal(source, purpose, password)
    else:
        require(source.suffix.lower() == ".json", "Select a full JSON file or pass the whole profile directory.")
        kind = "full JSON"
        doc = decode(read_file(source))
    paths = validate(doc)
    identity = doc["library"][0]
    check_identity(marker, identity)
    if prefs is not None:
        check_identity(prefs, identity)
    require(expected is None or identity["library_id"] == expected, "Wrong library ID.")
    require(identity["revision"] >= minimum, "Below the minimum trusted revision.")
    return doc, portable(prefs, identity["library_id"], paths), kind


def html_view(doc):
    escape = html.escape
    paths = paths_for(doc)
    tags = {row["id"]:row["name"] for row in doc["tags"]}
    grouped = {}
    for item in sorted(doc["bookmark_tags"], key=lambda item:item["position"]):
        grouped.setdefault(item["bookmark_id"], []).append(tags[item["tag_id"]])
    files = {}
    for i, item in enumerate(doc["attachments"], 1):
        files.setdefault(item["bookmark_id"], []).append(f'{i:06}.bin · {item["filename"]}')
    yield """<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none';style-src 'unsafe-inline';base-uri 'none';form-action 'none'">
<title>OpenMarks · Recovered bookmarks</title>
<style>body{color:#163732;background:#f5f7f4;font:16px/1.5 system-ui,sans-serif;max-width:820px;margin:auto;padding:22px;overflow-wrap:anywhere}
article{background:white;margin:14px 0;border:1px solid #d8e3dd;border-radius:14px;padding:18px}
a{color:#00645d}nav a{margin-right:18px}p{white-space:pre-wrap}h3{margin:6px 0}small{color:#4b6760}
@media(prefers-color-scheme:dark){body{background:#101c1a;color:#eff8f4}article{background:#1c2a26;border-color:#324942}a{color:#72dcbe}small{color:#c1d9d3}}</style>
<h1>Recovered bookmarks</h1>"""
    yield f'<p>Revision {doc["library"][0]["revision"]} · {len(doc["bookmarks"])} bookmarks. Use Find to search this page. Opening a website contacts that site.</p>'
    groups = {"Active": [], "Archived": [], "Trash": []}
    for b in doc["bookmarks"]:
        groups["Trash" if b["trashed_at"] is not None else
               "Archived" if b["status"] == "archived" else "Active"].append(b)
    yield "<nav>" + "".join(f'<a href="#{k}">{k} ({len(v)})</a>' for k,v in groups.items()) + "</nav>"
    for label, group in groups.items():
        yield f'<h2 id="{label}">{label}</h2>'
        for b in group:
            key = b["id"]
            url = escape(b["original_url"])
            details = " · ".join([paths[b["collection_id"]],b["status"],*grouped.get(key,[])])
            yield f'<article><small>{escape(details)}</small>'
            yield '<h3>' + ("★ " if b["favorite"] else "") + escape(b["title"]) + '</h3>'
            yield f'<a href="{url}" rel="noreferrer noopener">{url}</a>'
            for field in ("description","notes_md"):
                if b[field]:
                    yield "<p>" + escape(b[field]) + "</p>"
            for name in files.get(key,[]):
                yield "<small>Attachments/" + escape(name) + "</small><br>"
            yield "</article>"
    yield "</html>"


def encode(obj):
    return (json.dumps(obj, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode()


def write_bundle(out, doc, settings, kind):
    out = Path(out)
    created = []
    out.mkdir(mode=0o700)  # Exclusive, even on a case-insensitive destination.
    try:
        digests = {}
        def put(name, data):
            path = out / name
            with path.open("xb") as f:
                created.append(path)
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            value = hashlib.sha256(data).hexdigest()
            require(checksum(path) == value, "Output verification failed.")
            digests[name] = value

        put("Library.json", encode(doc))
        if settings is not None:
            put("Profiles.json", encode(settings))
        put("Bookmarks.html", "\n".join(html_view(doc)).encode())
        if doc["attachments"]:
            (out / "Attachments").mkdir(mode=0o700)
            index = []
            for i, row in enumerate(doc["attachments"], 1):
                name = f"Attachments/{i:06}.bin"
                put(name, bytes.fromhex(row["content"]))
                require(digests[name] == row["sha256"].lower(), "Attachment verification failed.")
                index.append(dict(path=name, **{k:v for k,v in row.items() if k != "content"}))
            put("Attachments.json", encode(index))
        identity = doc["library"][0]
        put("Report.json", encode(dict(source=kind, library=identity["library_id"],
            revision=identity["revision"], counts={t:len(doc[t]) for t in TABLES},
            trash=sum(b["trashed_at"] is not None for b in doc["bookmarks"]),
            settings=settings is not None, plaintext=True)))
        put("SHA256SUMS", "".join(f"{value}  {key}\n" for key,value in digests.items()).encode())
        put("COMPLETE", digests["SHA256SUMS"].encode("ascii"))
    except BaseException:
        # We only own the directory created by this invocation.
        for path in reversed(created):
            path.unlink(missing_ok=True)
        for folder in (out / "Attachments", out):
            try:
                folder.rmdir()
            except OSError:
                pass
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path, help="Create a new private directory of plaintext files.")
    parser.add_argument("--expect-library", help="Require a trusted library ID.")
    parser.add_argument("--min-revision", default=0, type=int, help="Refuse older revisions.")
    parser.add_argument("--local", action="store_true", help="A renamed encrypted working file.")
    args = parser.parse_args()
    if args.output:
        require(not exists(args.output), "Choose a new output directory.")
        require(not args.source.is_dir() or not args.output.resolve().is_relative_to(args.source.resolve()),
                "Choose an output outside the source.")
    doc, prefs, kind = read_source(args.source, expected=args.expect_library,
                                   minimum=args.min_revision, local=args.local)
    identity = doc["library"][0]
    print(f'{kind} · library {ascii(identity["library_id"])} · revision {identity["revision"]}')
    print(f'{len(doc["bookmarks"])} bookmarks, {len(doc["attachments"])} attachments, '
          f'deletion markers {len(doc["tombstones"])}')
    if prefs is None:
        print("This source has no profile or search settings.")
    else:
        print(f'Profiles {len(prefs["profiles"])} · saved searches {len(prefs["searches"])}')
    if args.output:
        write_bundle(args.output, doc, prefs, kind)
        print("Verified plaintext recovery folder. Keep it private.")
    else:
        print("Inspection only. Check the library ID and revision against a trusted record.")


if __name__ == "__main__":
    os.umask(0o077)
    warnings.simplefilter("error", getpass.GetPassWarning)
    try:
        main()
    except (OSError, ValueError, TypeError, OverflowError, RecursionError, sqlite3.Error, KeyError,
            EOFError, KeyboardInterrupt, getpass.GetPassWarning) as exc:
        raise SystemExit(f"Recovery stopped. {exc or 'Canceled.'}")
