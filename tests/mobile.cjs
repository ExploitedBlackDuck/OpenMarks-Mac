// Exercise the same single-file editor used by the two native apps.
const {webcrypto,createHash} = require('node:crypto');
const {readFileSync,writeFileSync} = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const {parseHTML} = require('node:module').createRequire(path.resolve(process.argv[2],'package.json'))('linkedom');
const html = readFileSync('reader/OpenMarks-Mobile.html','utf8');
const {document} = parseHTML(html);
const script = document.querySelector('script').textContent;
assert.ok(html.includes("script-src 'sha256-"+createHash('sha256').update(script).digest('base64')+"'"));
assert.ok(html.includes("connect-src 'none'"));
assert.doesNotMatch(html,/fetch\(|XMLHttpRequest|sendBeacon|<iframe|<script src/i);
const cache = new Map();
let hidden;
const context = vm.createContext({
  crypto:webcrypto,TextDecoder,TextEncoder,URL,atob,btoa,document,confirm:()=>true,
  window:{scrollTo(){},addEventListener(name,fn){if(name==='pagehide') hidden=fn;}},
  localStorage:{setItem:(k,v)=>cache.set(k,v),getItem:k=>cache.get(k),removeItem:k=>cache.delete(k)}
});
const run = s => vm.runInContext(s,context);
const el = id => document.getElementById(id);
for (const id of ['folder','filter','status']) Object.defineProperty(el(id),'value',{value:'',writable:true});
const click = id => el(id).onclick();
const set = (id,value) => el(id).value=value;
const pass = 'OpenMarks demo 2026';
run(script);
(async()=>{
  await Promise.resolve();
  await click('create');
  set('password','weak');set('repeat','weak');
  await click('open');
  assert.equal(run('book'),null);
  set('password',pass); set('repeat',pass);
  await click('open');
  assert.ok(run('book'),el('notice').textContent);
  await click('add');
  for (const u of ['file:///etc','https://user:pw@example.org','javascript:alert(1)','http://','https://bad host']) {
    set('url',u);
    await click('save');
    assert.equal(run('book.entries.length'),0);
  }
  set('url','https://example.org/a?b=2#x');
  set('title','<img src=x>');set('tags','One\nOne\nA,B');
  set('notes','Private needle');set('collection','A/B');
  await click('save');
  assert.equal(run('book.entries.length'),1,el('notice').textContent);
  assert.equal(el('cards').querySelector('img'),null);
  assert.equal(run('book.entries[0].tags.length'),2);
  assert.equal(cache.size,1);
  const token = [...cache.values()][0];
  assert.ok(!token.includes('needle') && !token.includes(pass));
  const original = await context.decodeCopy(token,pass);
  assert.equal(original.library,'');
  const changed = token.split('.');
  changed[3] = (changed[3][0] === 'x'?'y':'x')+changed[3].slice(1);
  await assert.rejects(context.decodeCopy(changed.join('.'),pass));
  await assert.rejects(context.decodeCopy(token,'wrong password'));
  await assert.rejects(context.decodeCopy('a.b.c.d.e',pass));
  assert.notEqual(await context.encryptBook(original,pass),token);
  run('edit(0)');await click('trash');
  assert.equal(el('cards').children.length,0);
  set('filter','trashed');el('filter').onchange();
  assert.equal(el('cards').children.length,1);
  run('edit(0)');await click('trash');
  assert.equal(run('book.entries[0].trashed'),false);
  run('edit(0)');
  hidden();
  assert.equal(run('book'),null);assert.equal(run('phrase'),'');
  assert.equal(el('notes').value,'');assert.equal(el('cards').children.length,0);
  set('password',pass);
  const pending = click('open');hidden();await pending;
  assert.equal(run('book'),null);
  set('password',pass);await click('open');
  set('search','private needle');el('search').oninput();
  assert.equal(el('cards').children.length,1);
  set('search','absent');el('search').oninput();
  assert.equal(el('cards').children.length,0);
  hidden();
  console.log('PASS mobile creation, URL checks, tags, safe rendering, encrypted cache, tampering, Trash, restore, filtering, lock and late unlock');
  for (const kind of ['apple','android']) {
    const doc = parseHTML(html).document;
    const field = id=>doc.getElementById(id);
    for (const id of ['folder','filter','status']) Object.defineProperty(field(id),'value',{value:'',writable:true});
    let staged = [{id:'2d0165dc-396d-4040-a481-7f634d057407',url:'https://example.test/share'}];
    let copy = '',exported = '';
    const dispatch = ({op,value}) => {
      switch (op) {
        case 'open': native.lock(); return token;
        case 'resume': return copy;
        case 'remember': copy=value; return true;
        case 'inbox': return staged;
        case 'remove': assert.equal(value,staged[0].id); staged=[]; return true;
        case 'export': exported=value; return true;
        case 'forget': copy='';return true;
        default: throw Error('Unknown op');
      }
    };
    const bridge = kind==='apple' ? {webkit:{messageHandlers:{mobile:{postMessage:async p=>dispatch(p)}}}} :
      {OpenMarksHost:{request:(id,op,value)=>native.receiveMobile(id,dispatch({op,value}),null)}};
    const native = vm.createContext({crypto:webcrypto,TextDecoder,TextEncoder,URL,atob,btoa,document:doc,confirm:()=>true,
      window:{scrollTo(){},addEventListener(){}},...bridge});
    vm.runInContext(script,native);
    await new Promise(resolve=>setImmediate(resolve));
    await field('pick').onclick();
    field('password').value=pass;
    await field('open').onclick();
    await native.refreshShares();
    assert.equal(field('inbox').hidden,false);
    field('shares').querySelector('button').onclick();
    assert.equal(field('url').value,staged[0].url);
    field('title').value='Shared from browser';
    await field('save').onclick();
    assert.equal(staged.length,0,field('notice').textContent);
    await field('export').onclick();
    assert.ok(copy && exported===copy);
    assert.equal((await native.decodeCopy(copy,pass)).entries.length,2);
    native.lock();
    await field('forget').onclick();
    assert.equal(copy,'');
    console.log('PASS simulated '+kind+' picker interruption, staged share, encrypted save, export and forget');
  }
  if (!process.argv[3]) return;
  const native = readFileSync(process.argv[3],'ascii');
  const data = await context.decodeCopy(native,pass);
  assert.equal(data.entries.length,5);
  assert.ok(!JSON.stringify(data).includes('private.md'));
  assert.ok(data.entries.every(b=>b.base.length===64));
  context.input = native;
  run('picked=input');
  set('password',pass);await click('open');
  assert.equal(el('cards').children.length,5,el('notice').textContent);
  run('edit(0)');set('notes','Mobile notes 👍');set('title','Updated title');set('description','Updated description');
  set('collection','Study/Reference');set('tags','News\nBooks');set('status','read');el('favorite').checked=false;
  await click('save');
  run('edit(1)');set('notes','Also changed');await click('save');
  run('edit(2)');await click('trash');
  run('edit(3)');set('status','archived');await click('save');
  await click('add');set('url',data.entries[0].url);set('title','Second purpose');await click('save');
  assert.equal(run('book.entries.length'),6);
  writeFileSync(process.argv[4],run('encrypted'));
  writeFileSync(process.argv[5],token);
  console.log('PASS decrypted Swift export, changed four records and returned encrypted edits plus a new collection');
})().catch(e=>{console.error(e);process.exitCode=1;});
