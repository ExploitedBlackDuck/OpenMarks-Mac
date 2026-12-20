"""Independent process and SQLite CLI checks using synthetic records only."""
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / 'target/debug/openmarks'
URL = 'https://example.org/guide?q=a%2Fb#section-2'


def sample(i):
    name = ('guide.md', 'review.md')[i]
    original = (ROOT / 'storage/examples' / name).read_bytes().decode()
    return dict(id=('bm-a','bm-b')[i], title='A guide to backups', url=URL,
                collection=('Work/Reference','Personal')[i],
                status=('unread','read')[i], favorite=not i,
                tags=[['sqlite','résumé'],['later','sqlite']][i],
                description='' if i else 'A synthetic reading copy',
                source=name, original=original, notes=original.split('---\n',2)[-1],
                created='2026-12-11' if i else '2026-12-10',
                opened='2026-12-11T12:00:00Z' if i else None)


class StoreTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)
        self.db = self.root / "Café's library.sqlite"
        self.folder = self.root / 'recovery'
        self.folder.mkdir()
        self.state = self.call('init')

    def call(self, op, *args, payload=None, fail=False):
        cmd = [BIN, op, self.db, *args]
        r = subprocess.run(cmd, input=json.dumps(payload) if payload is not None else '',
                           text=True, capture_output=True, timeout=15)
        if fail:
            self.assertNotEqual(r.returncode,0,op)
            self.assertNotIn("panicked",r.stderr)
            return
        self.assertEqual(r.returncode,0,r.stderr)
        return Path(r.stdout.strip()) if op in ('publish','verify') else json.loads(r.stdout)

    def apply(self, op='import', fail=False, **body):
        req = dict(op=op, revision=self.state['revision'],library=self.state['library'])
        out = self.call('apply',payload={**req,**body},fail=fail)
        if not fail:
            self.state = out
        self.assertEqual(self.state,self.call('inspect'))

    def seed(self):
        self.apply(items=[sample(0),sample(1)])
        with sqlite3.connect(self.db) as conn:
            content = b'\x00\xff\x01Example'
            conn.execute('INSERT INTO attachments VALUES(?,?,?,?,?,?)',
                         ('file','bm-a','résumé.txt','text/plain',hashlib.sha256(content).hexdigest(),content))
            conn.execute("INSERT INTO tombstones VALUES('bookmark','old','2026-12-11T00:00:00Z',1)")
        self.state = self.call('inspect')

    def test_organize(self):
        self.seed()
        def rows():
            return {b['id']: b for b in self.state['bookmarks']}
        def update(action, **data):
            self.apply('manage', action=action, **data)
        updated = [{**b, 'collection':'Research/A', 'status':'read'} for b in rows().values()]
        update('bulk', items=[updated[0],{**updated[1],'url':'invalid'}], fail=True)
        update('bulk', items=updated)
        self.assertTrue(all(b['collection']=='Research/A' for b in rows().values()))
        update('tag', before='résumé', after='later')
        update('tag', before='sqlite', after='later')
        self.assertTrue(all(b['tags']==['later'] for b in rows().values()))
        update('tag', before='later', after='')
        self.assertTrue(all(not b['tags'] for b in rows().values()))
        update('purge', ids=['bm-a'], fail=True)
        update('combine', items=[rows()['bm-b']], ids=['bm-a'])
        self.assertIsNotNone(rows()['bm-a']['trashed'])
        file = rows()['bm-b']['files'][0]
        self.assertEqual(file['name'], 'résumé.txt')
        update('purge', ids=['bm-a','bm-b'], fail=True)
        update('purge', ids=['bm-a'])
        self.assertIn('bm-a',self.state['deletedIDs'])
        self.assertNotIn('bm-a',rows())
        self.assertEqual(self.call('export')['attachments'][0]['bookmark_id'], 'bm-b')
        update('detach', id='bm-b', file=file['id'])
        self.assertFalse(rows()['bm-b']['files'])

    def test_reviewed_merge(self):
        self.seed()
        folder = self.call('publish',self.folder)
        before = self.call('export')
        self.assertEqual(json.loads(subprocess.check_output([BIN,'inspect-copy',folder])),self.state)
        first = next(b for b in self.state['bookmarks'] if b['id']=='bm-a')
        self.apply('trash',ids=['bm-a'])
        self.apply('merge',items=[first,first],fail=True)
        self.apply('merge',items=[first,{**first,'id':'old'}],fail=True)
        self.apply('merge',items=[first,{**first,'id':'new','url':'file:///tmp'}],fail=True)
        self.apply('merge',items=[{**first,'notes':'Updated','collection':'Café/Study'},
                                   {**first,'id':'new','trashed':'2026-12-13'}])
        after=self.call('export')
        self.assertEqual(before['attachments'],after['attachments'])
        self.assertEqual(before['bookmarks'][0]['source_md'],after['bookmarks'][0]['source_md'])
        self.assertEqual(after['bookmarks'][0]['notes_md'],'Updated')
        self.assertIsNone(after['bookmarks'][0]['trashed_at'])
        self.assertEqual(after['bookmarks'][2]['trashed_at'],'2026-12-13')
        self.assertEqual(len(self.state['folders']),len(self.state['collections']))

    def independently(self, path, expected):
        def query(sql):
            text = subprocess.check_output(['sqlite3','-readonly','-batch','-json',path,sql],text=True)
            return json.loads(text) if text.strip() else []
        self.assertEqual(query('PRAGMA integrity_check'),[{'integrity_check':'ok'}])
        self.assertEqual(query('PRAGMA foreign_key_check'),[])
        self.assertEqual(query('PRAGMA user_version'),[{'user_version':1}])
        for table in ['library','bookmarks','tags','bookmark_tags','attachments','collections','tombstones']:
            proj = ('id,bookmark_id,filename,media_type,sha256,hex(content) AS content'
                    if table == 'attachments' else '*')
            self.assertEqual(query(f'SELECT {proj} FROM {table} ORDER BY 1,2'),expected[table])

    def test_sync_files_roll_back_with_bookmark_changes(self):
        self.apply(items=[sample(0)])
        before = self.call('export')
        item = {**self.state['bookmarks'][0], 'title': 'Revised title'}
        file = dict(id='bm-a',name='Notes.txt',type='text/plain',hex='00FF')
        for bad in [dict(name='../escape'),dict(type='image/x-openmarks-icon'),
                    dict(hex='Z1'),dict(id='missing')]:
            self.apply('manage',action='syncPatch',ids=[],items=[item],
                       incoming=[file, {**file, **bad}], fail=True)
            self.assertEqual(before,self.call('export'))
        self.apply('manage',action='syncPatch',ids=[],items=[item],incoming=[file])
        row = self.state['bookmarks'][0]
        self.assertEqual(row['title'],item['title'])
        selected = [row['files'][0]['id']]
        self.assertEqual(self.call('sync-files',payload=selected),[{'id':selected[0],'hex':'00FF'}])
        self.assertEqual(self.call('sync-files',payload=[]),[])

    def test_orphan_and_linked_support_files(self):
        existing = self.db
        missing = self.root/'missing.sqlite'
        for suffix in ('-journal', '-wal', '-shm'):
            self.db = missing
            orphan = Path(str(missing) + suffix)
            orphan.write_bytes(b'preserve')
            self.call('init', fail=True)
            self.assertFalse(missing.exists())
            self.db = existing
            linked = Path(str(existing) + suffix)
            linked.symlink_to(orphan)
            self.call('resume', fail=True)
            self.assertEqual(orphan.read_bytes(), b'preserve')
            linked.unlink()
            orphan.unlink()
        self.assertEqual(self.call('resume'), self.state)

    def test_folder_changed_before_helper_starts(self):
        before = self.folder.stat()
        identity = f'{before.st_dev}:{before.st_ino}'
        self.folder.rename(self.root/'offline')
        self.folder.mkdir()
        self.call('publish', self.folder, identity, fail=True)
        self.assertEqual(list(self.folder.iterdir()), [])
        self.folder.rmdir()
        (self.root/'offline').rename(self.folder)
        self.call('publish', self.folder, identity)
        self.call('verify', self.folder, identity)

    def test_identity_omits_bookmarks(self):
        self.seed()
        before = self.call('export')
        state = self.call('identity')
        self.assertEqual(state, dict(library=self.state['library'], revision=1))
        self.assertEqual(self.call('export'), before)
        self.apply('favorite', ids=['bm-a'])
        self.assertEqual(self.call('identity'), {**state, 'revision': 2})

    def test_small_change_replies_match_full_state(self):
        self.seed()
        with sqlite3.connect(self.db) as db:
            db.execute("UPDATE bookmarks SET notes_md=? WHERE id='bm-a'", ('Café 📝' * 50000,))
        current = self.call('inspect')
        self.assertEqual(current['deletedIDs'], ['old'])
        for op, args in [
            ('favorite',dict(ids=['bm-a'])), ('opened',dict(ids=['bm-b'])),
            ('trash',dict(ids=['bm-a','bm-b'])), ('restore',dict(ids=['bm-a','bm-b'])),
            ('save',dict(item={**sample(1),'collection':'Changed/Deep','notes':'Edited'})),
            ('import',dict(items=[{**sample(1),'id':'bm-c'}]))
        ]:
            request = dict(op=op,library=current['library'],revision=current['revision'],**args)
            delta = self.call('apply-delta',payload=request)
            self.assertLess(len(json.dumps(delta)), 4096)
            self.assertEqual(delta['revision'], current['revision'] + 1)
            rows = {b['id']:b for b in current['bookmarks']}
            for row in delta['bookmarks']:
                rows.setdefault(row['id'],{}).update(row)
            current = {**current,**delta,'bookmarks':list(rows.values())}
            self.assertEqual(current,self.call('inspect'))
            self.call('apply-delta',payload=request,fail=True)
        self.call('apply-delta',payload=dict(op='favorite',ids=['bm-a','bm-a'],
                  revision=current['revision'],library=current['library']),fail=True)
        self.assertEqual(current,self.call('inspect'))

    def test_restart_and_edit(self):
        self.seed()
        items = sorted(self.state['bookmarks'],key=lambda b:b['id'])
        for i,item in enumerate(items):
            for key,val in sample(i).items():
                if key!='original':
                    self.assertEqual(item[key],val,key)
        self.apply('save',item={**items[1],'notes':'  déjà vu\n\n', 'title':"It's okay", 'url':'  '+URL+'  '})
        marks = self.call('export')['bookmarks']
        self.assertEqual(marks[1]['notes_md'],'  déjà vu\n\n')
        self.assertEqual(marks[1]['original_url'],URL)
        self.assertRegex(marks[1]['modified'],r'T\d\d:\d\d:\d\d\.\d{3}Z$')
        for i,b in enumerate(marks):
            self.assertEqual(b['source_md'],sample(i)['original'])
        self.apply('favorite',ids=['bm-b'])
        self.apply('trash',ids=['bm-a','bm-b'])
        self.apply('restore',ids=['bm-a','bm-b'])
        self.assertEqual([b['status'] for b in self.call('export')['bookmarks']],['unread','read'])
        self.apply('opened',ids=['bm-a'])
        self.assertEqual(self.call('export')['bookmarks'][0]['status'],'unread')

    def test_rollback_invalid_urls_stale_and_collision(self):
        self.seed()
        before = self.call('export')
        for url in ['file:///tmp','javascript:alert(0)','https:////example.org','https://a:b@x/',
                    'https://@x','https://x:65536/','https://[::1]x','ftp://x','http://x\n',
                    'https://a b','https://a\\b','http://42.42.42.999','https://a/\x00foo']:
            self.apply('save',item={**sample(0),'url':url},fail=True)
        for name,val in [('tags',['x','x']),('collection','x//b'),('status','x'),('id','missing')]:
            self.apply('save',item={**sample(0),name:val},fail=True)
        self.apply(items=[{**sample(1),'id':'new'},sample(0)],fail=True)
        self.apply(items=[{**sample(1),'id':'old'}],fail=True)
        self.apply('trash',ids=['bm-a','missing'],fail=True)
        self.apply('trash',ids=['bm-a'],revision=0,fail=True)
        self.assertEqual(before,self.call('export'))

    def test_recovery_damage_missing_access_retry_move(self):
        self.seed()
        first=self.call('publish',self.folder)
        original=self.call('export')
        self.folder.chmod(0o500)
        try:
            self.apply('save',item={**sample(1),'notes':'Offline change • déjà vu'})
            self.call('publish',self.folder,fail=True)
            self.call('verify',self.folder,fail=True)
        finally:
            self.folder.chmod(0o700)
        self.independently(first/'library.sqlite',original)
        latest=self.call('publish',self.folder)
        self.assertEqual(latest,self.call('verify',self.folder))
        self.assertEqual(latest,self.call('publish',self.folder))
        self.assertNotEqual(first,latest)
        second=self.root/'new folder'
        second.mkdir()
        copy=self.call('publish',second)
        self.assertEqual(copy,self.call('verify',second))
        expected=self.call('export')
        self.independently(copy/'library.sqlite',expected)
        (latest/'COMPLETE').unlink()
        self.call('verify',self.folder,fail=True)
        retry=self.call('publish',self.folder)
        with (retry/'library.sqlite').open('ab') as f:
            f.write(b'damaged')
        self.call('verify',self.folder,fail=True)
        self.independently(first/'library.sqlite',original)
        fresh=self.root/'isolated.sqlite'
        shutil.copyfile(copy/'library.sqlite',fresh)
        self.db.unlink()
        self.independently(fresh,expected)

    def test_recovery_without_original(self):
        self.seed()
        self.apply('save', item={**sample(0), 'notes':'Last offline edit • café'})
        self.apply('trash', ids=['bm-b'])
        snapshot = self.call('publish', self.folder)
        original = self.call('export')
        self.db.unlink()
        self.db = snapshot
        self.assertEqual(self.call('read-copy'), original)
        self.independently(snapshot/'library.sqlite', original)
        for name in ['COMPLETE', 'SHA256SUMS', 'library.sqlite', 'Read-me.txt', 'schema.sql', 'recover.sql']:
            source = snapshot/name
            safe = self.root/name
            source.rename(safe)
            self.call('read-copy', fail=True)
            source.symlink_to(safe)
            self.call('read-copy', fail=True)
            source.unlink()
            source.write_bytes(safe.read_bytes() + b'changed')
            self.call('read-copy', fail=True)
            safe.replace(source)
        for suffix in ['-wal','-shm','-journal']:
            sidecar = snapshot/('library.sqlite'+suffix)
            sidecar.touch()
            self.call('read-copy', fail=True)
            sidecar.unlink()
        self.db = self.root/'new.sqlite'
        self.call('init')
        self.call('restore',payload=original)
        self.assertEqual(self.call('export'),original)

    def test_restore_rejects_implicit_conversions(self):
        self.seed()
        export=self.call('export')
        self.db=self.root/'unused.sqlite'
        before=self.call('init')
        for table,field,value in [('bookmarks','notes_md',['wrong']),
                                  ('bookmarks','description',{}),('bookmarks','favorite',True),
                                  ('bookmarks','source_md',False),('bookmarks','title',314),
                                  ('library','revision','1'),('collections','position',0.0),
                                  ('tags','name',None),('attachments','content',100)]:
            with self.subTest(table=table,field=field):
                invalid=json.loads(json.dumps(export))
                invalid[table][0][field]=value
                self.call('restore',payload=invalid,fail=True)
                self.assertEqual(self.call('inspect'),before)
        self.call('restore',payload={**export,'version':True},fail=True)
        self.assertEqual(self.call('inspect'),before)
        self.call('restore',payload=export)
        self.assertEqual(self.call('export'),export)

    def test_large_payload_order_and_rollback(self):
        self.seed()
        with sqlite3.connect(self.db) as db:
            for i in (1, 2):
                blob = bytes([i]) * (512 * 1024 + i)
                db.execute('INSERT INTO attachments VALUES(?,?,?,?,?,?)',
                           (f'big{i}', 'bm-a', f'{i}.bin', 'application/octet-stream',
                            hashlib.sha256(blob).hexdigest(), blob))
            db.execute("UPDATE bookmarks SET notes_md=? WHERE id='bm-a'",
                       ('Café "content" and backslash '+chr(92),))
        original = self.call('export')
        self.db = self.root/'payload.sqlite'
        blank = self.call('init')
        rows = [dict(reversed(row.items())) for row in original['attachments']]
        data = dict(original, attachments=rows)
        first = next(row for row in rows if len(row['content']) > 1024)
        content = first['content']
        first['content'] = '00' + content[2:]
        self.call('stage', payload=data, fail=True)
        self.assertEqual(self.call('inspect'), blank)
        first['content'] = content
        self.call('stage', payload=data)
        self.assertEqual(self.call('export'), original)

    def test_exchange_shapes_and_preview(self):
        self.seed()
        self.apply('trash', ids=['bm-b'])
        with sqlite3.connect(self.db) as db:
            db.execute("INSERT INTO attachments VALUES('empty','bm-a','empty','text/plain',?,?)",
                       (hashlib.sha256(b'').hexdigest(), b''))
            db.execute("UPDATE bookmarks SET source_path=NULL,source_md='',notes_md=? WHERE id='bm-a'",
                       ('Café\n"新しい" 📝',))
        data = self.call('export')
        raw = json.dumps(data)
        self.db = self.root/'trial.sqlite'
        blank = self.call('init')
        for bad in [raw[:-1], raw + '\0tail', '[{}]', raw.replace('"format":', '"format":1,"format":'),
                    raw.replace('"title":', '"title":"old","title":', 1),
                    raw.replace('"position": 0', '"position": 9223372036854775808', 1),
                    raw.replace('"Caf', r'"\u0000Caf', 1), raw.replace('"filename":', '"unknown":0,"filename":', 1),
                    json.dumps({**data, 'unknown': []}), json.dumps({**data, 'tags': [{}]}),
                    json.dumps({k:v for k,v in data.items() if k!='tombstones'}),
                    json.dumps({**data, 'tombstones': [[]]})]:
            with self.subTest(example=bad[:35]):
                self.assertNotEqual(bad, raw)
                result = subprocess.run([BIN, 'stage', self.db], input=bad.encode(), capture_output=True)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(self.call('inspect'), blank)
        # A valid file can list tables and fields in any order.
        flipped = {k: [dict(reversed(row.items())) for row in v] if isinstance(v,list) else v
                   for k,v in reversed(data.items())}
        self.assertEqual(self.call('stage',payload=flipped),
                         dict(library=self.state['library'], revision=2, count=2, trash=1))
        self.assertEqual(self.call('export'), data)
        self.call('stage',payload=data,fail=True)

    def test_verify_checks_blob_and_metadata_even_with_fresh_manifest(self):
        self.seed()
        folder = self.call('publish', self.folder)
        path = folder/'library.sqlite'
        original = path.read_bytes()
        for statement in ["UPDATE bookmarks SET notes_md=notes_md||'changed'",
                          "UPDATE attachments SET filename='renamed'",
                          "UPDATE attachments SET filename='résumé.txt',content=x'00ff'"]:
            path.write_bytes(original)
            with sqlite3.connect(path) as db:
                db.execute(statement)
            sums = ''.join(hashlib.sha256((folder/name).read_bytes()).hexdigest() + '  ' + name + '\n'
                           for name in ('library.sqlite','schema.sql','recover.sql','Read-me.txt'))
            (folder/'SHA256SUMS').write_text(sums)
            (folder/'COMPLETE').write_text(hashlib.sha256(sums.encode()).hexdigest())
            self.call('verify', self.folder, fail=True)
        self.db = folder
        self.call('read-copy', fail=True)

    def test_exchange(self):
        self.seed()
        self.apply('trash',ids=['bm-b'])
        data=self.call('export')
        self.call('restore',payload=data,fail=True)
        self.db=self.root/'fresh.sqlite'
        self.call('init')
        for field in ['attachments','collections','bookmarks']:
            bad=json.loads(json.dumps(data))
            if field=='attachments':
                bad[field][0]['content']='ff'
            elif field=='collections':
                bad[field][0]['parent_id']='missing'
            else:
                bad[field][0]['original_url']='javascript:alert()'
            self.call('restore',payload=bad,fail=True)
            self.assertEqual(self.call('inspect')['revision'],0)
        for field in ['modified','created']:
            bad=json.loads(json.dumps(data))
            bad['bookmarks'][0][field]='2026-02-31'
            self.call('restore',payload=bad,fail=True)
        bad=json.loads(json.dumps(data))
        del bad['bookmarks'][0]['source_md']
        self.call('restore',payload=bad,fail=True)
        self.call('restore',payload=data)
        self.assertEqual(self.call('export'),data)
        self.independently(self.db,data)

    def test_unknown_version_and_symlink(self):
        with sqlite3.connect(self.db) as conn:
            conn.execute('PRAGMA user_version=99')
        old=self.db.read_bytes()
        for op in ['init','inspect','apply','export','restore']:
            self.call(op,fail=True)
        self.assertEqual(old,self.db.read_bytes())
        path=self.db
        self.db=self.root/'link'
        self.db.symlink_to(path)
        self.call('inspect',fail=True)


if __name__=='__main__':
    unittest.main(verbosity=2)
