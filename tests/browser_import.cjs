const path = require('node:path'),
  fs = require('node:fs'),
  vm = require('node:vm'),
  assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const contents = process.argv[2] || 'target/OpenMarks.app/Contents';
const html = fs.readFileSync(path.join(contents, 'Resources/OpenMarks.html'), 'utf8');
// Load the parser and entity table exactly as bundled for the app.
const code = html.split('<script>')[1].split('const bridge =')[0];
const ctx = vm.createContext({ URL, document: { querySelectorAll: () => [] } });
vm.runInContext(code, ctx);
const N = 10000;
const make = (i) =>
  '<DT><A TITLE="Score > 1" HREF="https://example.org/guide?q=' +
  i +
  '&amp;b=3" ADD_DATE="1700000000" TAGS="one,Caf&eacute;">Guide ' +
  i +
  '</A>\r\n<DD>Folder <b>notes</b> ' +
  i +
  '\r\n';
const files = [
  {
    name: 'test.html',
    text:
      '<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<TITLE>Bookmarks</TITLE>\n<DL><p><DT><H3>Large</H3><DL><p>' +
      Array.from({ length: N }, (_, i) => make(i)).join('') +
      '</DL><p></DL>',
  },
];
const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'om-big-'));
const cli = path.join(contents, 'Helpers/openmarks');
const run = (op, data) =>
  JSON.parse(
    execFileSync(cli, [op, path.join(dir, 'marks.sqlite')], {
      maxBuffer: 48 * 1024 * 1024,
      input: JSON.stringify(data),
    }),
  );
try {
  const start = run('init'),
    p = ctx.planImport(files, start);
  assert.equal(p.items.length, N);
  assert.equal(p.skipped, 0);
  const saved = run('apply', { op: 'import', revision: 0, library: start.library, items: p.items });
  const after = run('inspect');
  assert.deepEqual(saved, after);
  const number = (b) => Number(b.title.split(' ')[1]);
  const sorted = after.bookmarks.sort((a, b) => number(a) - number(b));
  for (let i = 0; i < N; i++) {
    const b = sorted[i];
    assert.equal(b.url, 'https://example.org/guide?q=' + i + '&b=3');
    assert.equal(b.description, 'Folder notes ' + i);
    assert.equal(b.collection, 'Large');
    assert.deepEqual(b.tags, ['one', 'Café']);
  }
  const urls = ['Path?q=1#one','path?q=1#one','Path?q=2#one','Path?q=1#two']
    .map(x => 'https://example.org/' + x);
  const variants = [{name:'cases.html',text:'<DL>'+urls.map((u,i) =>
    '<DT><A HREF="'+u+'">Case '+i+'</A>').join('\n')+'</DL>'}];
  const distinct = ctx.planImport(variants, after);
  assert.deepEqual(Array.from(distinct.items, x=>x.url), urls);
  const combined = run('apply', {op:'import',revision:after.revision,library:start.library,items:distinct.items});
  const fresh = run('inspect');
  assert.deepEqual(combined, fresh);
  const staleItems = [{...distinct.items[0],url:'https://example.org/stale-import'}];
  const stale = require('node:child_process').spawnSync(cli,['apply',path.join(dir,'marks.sqlite')],{
    input:JSON.stringify({op:'import',revision:after.revision,library:start.library,items:staleItems}),
    maxBuffer:48*1024*1024
  });
  assert.ifError(stale.error);
  assert.equal(stale.signal,null);
  assert.notEqual(stale.status,0);
  assert.deepEqual(run('inspect'),fresh);
  console.log('PASS stale browser import refused without changing the newer library');
  assert.deepEqual(fresh.bookmarks.filter(x=>x.title.startsWith('Case ')).map(x=>x.url).sort(), [...urls].sort());
  assert.equal(ctx.planImport(variants, fresh).skipped, 4);
  const mixed = ctx.planImport([{name:'cases.html', text:
    '<DL><DT><A HREF="'+urls[0]+'">Case 0</A>\n<DT><A HREF="https://example.org/retry">New</A></DL>'}],fresh);
  assert.equal(mixed.items.length,1);
  assert.equal(mixed.skipped,1);
  const retried = run('apply',{op:'import', revision:fresh.revision, library:fresh.library, items:mixed.items});
  assert.deepEqual(run('inspect'),retried);
  assert.equal(retried.bookmarks.length,fresh.bookmarks.length+1);
  assert.equal(retried.bookmarks.filter(b=>b.url==='https://example.org/retry').length,1);
  assert.deepEqual(retried.bookmarks.find(b=>b.url===urls[0]),fresh.bookmarks.find(b=>b.url===urls[0]));
  console.log('PASS fresh preview after stale import adds only the new bookmark');
  const edited = fresh.bookmarks.find(x=>x.url===urls[0]);
  edited.url = 'https://example.org/manually-edited';
  const conflict = ctx.planImport(variants, fresh);
  assert.equal(conflict.items.length,0);
  assert.ok(conflict.warnings.some(x=>x.includes('different URL')));
  assert.equal(edited.url, 'https://example.org/manually-edited');
  console.log('PASS path case, query, fragment and conflict warning without overwriting edited destination');
  const repeat = ctx.planImport(files, after);
  assert.equal(repeat.skipped, N);
  assert.equal(repeat.items.length, 0);
  console.log(
    'PASS 10,000 browser links with tags, entities, descriptions and query strings, save, fresh read and repeat import with zero additions',
  );
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
