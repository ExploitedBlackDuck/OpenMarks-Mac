"""Disposable proof, not a general importer. Only the bundled Markdown samples are used."""
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
from tempfile import TemporaryDirectory

import yaml

BASE = Path(__file__).resolve().parent
SENTENCE = "Offline change • déjà vu"
URL = "https://example.org/guide?q=a%2Fb#section-2"
CONTENT = "My independent copy. Café.\n".encode()
TABLES = ("library", "bookmarks", "collections", "tags", "bookmark_tags", "attachments", "tombstones")

def require(value, why):
    if not value:
        raise RuntimeError(why)

def seed(db):
    db.executescript((BASE / "schema.sql").read_text(encoding="utf-8"))
    db.execute("INSERT INTO library VALUES(1,'synthetic-library',1)")
    for ident, parent, title in [('a', None, 'Work'), ('b', 'a', 'Reference'), ('c', None, 'Personal')]:
        db.execute("INSERT INTO collections(id,parent_id,name) VALUES(?,?,?)", (ident, parent, title))
    for name in ('guide.md','review.md'):
        source = (BASE / 'examples' / name).read_text(encoding='utf-8')
        _, header, notes = source.split('---\n',2)
        f = yaml.safe_load(header)
        collection = {"Work/Reference":"b","Personal":"c"}[f['collection']]
        db.execute("INSERT INTO bookmarks VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   (f['id'], f['url'], f['title'], f.get('description',''), notes, collection,
                    f['favorite'], f['status'], f['created'], '2026-12-11T12:00:00Z',
                    f.get('last_opened'), None, name, source, 1))
        for order, tag in enumerate(f['tags']):
            tid = {"sqlite":"s","résumé":"r","later":"l"}[tag]
            db.execute("INSERT OR IGNORE INTO tags VALUES(?,?)",(tid,tag))
            db.execute("INSERT INTO bookmark_tags VALUES(?,?,?)",(f['id'],tid,order))
    db.execute("INSERT INTO attachments VALUES(?,?,?,?,?,?)",
               ('file1','bm-a','résumé.txt','text/plain',hashlib.sha256(CONTENT).hexdigest(),CONTENT))
    db.execute("INSERT INTO tombstones VALUES('bookmark','old','2026-12-11T00:00:00Z',1)")
    db.commit()

def state(db):
    result = {}
    for table in TABLES:
        rows = db.execute(f"SELECT * FROM {table} ORDER BY 1,2").fetchall()
        result[table] = [[v.hex().upper() if isinstance(v,bytes) else v for v in row] for row in rows]
    return result

def read_independently(path, expected):
    def query(sql):
        raw = subprocess.check_output(['sqlite3','-batch','-readonly','-json',str(path),sql],
                                      encoding='utf-8')
        return json.loads(raw) if raw.strip() else []
    require(query("PRAGMA integrity_check;")==[{"integrity_check":"ok"}],"structural check")
    require(not query("PRAGMA foreign_key_check;"),"foreign keys")
    require(query("PRAGMA user_version;")[0]["user_version"]==1,"schema version")
    for table in TABLES:
        projection = ("id,bookmark_id,filename,media_type,sha256,hex(content) AS content"
                      if table=="attachments" else "*")
        result = [list(row.values()) for row in query(f"SELECT {projection} FROM {table} ORDER BY 1,2;")]
        require(result==expected[table],f"table mismatch in {table}")
    marks = query("SELECT * FROM bookmarks ORDER BY id;")
    require([b['id'] for b in marks]==['bm-a','bm-b'] and all(b['original_url']==URL for b in marks),"IDs and URL")
    require('custom_label' in marks[0]['source_md'] and 'Café' in marks[0]['notes_md'],"retained source")
    require([b['collection_id'] for b in marks]==['b','c'] and
            [b['favorite'] for b in marks]==[1,0] and [b['status'] for b in marks]==['unread','read'],"record state")
    revision = expected["library"][0][2]
    require((marks[1]['notes_md'].endswith(SENTENCE))==(revision==2),"offline edit")
    names=query("SELECT t.name FROM bookmark_tags x JOIN tags t ON t.id=x.tag_id ORDER BY x.bookmark_id,x.position")
    require([n['name'] for n in names]==['sqlite','résumé','later','sqlite'],"tag order")
    item=query("SELECT sha256,hex(content) AS bytes FROM attachments")[0]
    require(bytes.fromhex(item['bytes'])==CONTENT and item['sha256']==hashlib.sha256(CONTENT).hexdigest(),"file")
    require(query("SELECT id FROM tombstones")==[{"id":"old"}],"deletion marker")

def stage(db, target, expected):
    copy = sqlite3.connect(target)
    try:
        db.backup(copy)
        copy.execute("PRAGMA journal_mode=DELETE")
    finally:
        copy.close()
    read_independently(target, expected)

def run():
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        store = root/'recovery'
        store.mkdir()
        db = sqlite3.connect(root/'working.sqlite')
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("PRAGMA wal_autocheckpoint=0")
        try:
            seed(db)
            first = state(db)
            pending = store/'staging'
            stage(db,pending,first)
            v1 = store/'rev1.sqlite'
            pending.rename(v1)
            with db:
                db.execute("UPDATE bookmarks SET notes_md=notes_md||?,modified=?,revision=2 WHERE id='bm-b'",
                           (SENTENCE,"2026-12-12T12:00:00Z"))
                db.execute("UPDATE library SET revision=2")
            second = state(db)
            stage(db,pending,second)
            # Simulate stopping after verification, before publishing the candidate.
            pending.unlink()
            require(list(store.glob('*.sqlite'))==[v1],"partial publication")
            read_independently(v1,first)
            print('PASS interrupted publication left the previous revision readable')
            stage(db,pending,second)
            v2 = store/'rev2.sqlite'
            pending.rename(v2)
        finally:
            db.close()
        portable = root/'isolated'
        portable.mkdir()
        independent = portable/'copy.sqlite'
        shutil.copyfile(v2,independent)
        read_independently(independent,second)
        subprocess.run(['sqlite3','-readonly',str(independent)],input=(BASE/'recover.sql').read_bytes(),
                       check=True,stdout=subprocess.DEVNULL)
        print('PASS standalone SQLite read recovered two matching URLs, distinct notes, offline edit, tags, collections, file bytes and deletion marker')
        try:
            read_independently(v1,second)
        except RuntimeError as err:
            require('table mismatch' in str(err),'unexpected rejection')
            print('PASS structurally valid older revision rejected as stale against known state')
        else:
            raise RuntimeError('older version passed as current')

if __name__=='__main__':
    run()
