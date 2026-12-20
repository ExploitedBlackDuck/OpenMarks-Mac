// Use the packaged extension files with browser doubles and an isolated
// build of the Swift native messaging executable, including the length prefix.
const assert = require('node:assert/strict');
const fs = require('node:fs'),
  path = require('node:path'),
  vm = require('node:vm');
const { execFileSync } = require('node:child_process');
const { parseHTML } = require('node:module').createRequire(
  path.resolve(process.argv[2], 'package.json'),
)('linkedom');
async function trial(edition) {
  const base = 'target/OpenMarks.app/Contents/Resources/Extensions/' + edition + '/';
  const manifest = JSON.parse(fs.readFileSync(base + 'manifest.json'));
  assert.equal(!!manifest.browser_specific_settings, edition === 'Firefox');
  assert.ok(!manifest.permissions.includes('tabs') && !manifest.permissions.includes('bookmarks'));
  assert.ok(!manifest.host_permissions && !manifest.content_scripts);
  const { document } = parseHTML(fs.readFileSync(base + 'popup.html', 'utf8'));
  const root = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'om-popup-'));
  const el = (id) => document.getElementById(id);
  let local = {},
    allowed = false;
  const mock = {
    tabs: {
      query: async (opts) =>
        [
          { url: 'https://example.test/first', title: '<b>First</b>' },
          { url: 'https://example.test/private', title: 'Private', incognito: true },
          { url: 'about:settings', title: 'Settings' },
          { url: 'https://example.test/last', title: 'Last' },
        ].slice(0, opts.active ? 1 : 4),
    },
    storage: {
      local: {
        get: async () => local,
        set: async (x) => {
          Object.assign(local, x);
        },
      },
    },
    permissions: { request: async () => allowed },
    runtime: {
      sendNativeMessage: async (name, body) => {
        assert.equal(name, 'org.offbydefault.openmarks');
        const bytes = Buffer.from(JSON.stringify(body)),
          size = Buffer.alloc(4);
        size.writeUInt32LE(bytes.length);
        const result = execFileSync('target/test-browser-host', [root], {
          input: Buffer.concat([size, bytes]),
        });
        assert.equal(result.readUInt32LE(0), result.length - 4);
        return JSON.parse(result.subarray(4));
      },
    },
  };
  const ctx = vm.createContext({ document, URL, Blob, [edition === 'Firefox' ? 'browser' : 'chrome']: mock });
  try {
    for (const script of ['folder.js', 'popup.js'])
      vm.runInContext(fs.readFileSync(base + script, 'utf8'), ctx);
    await new Promise((r) => setImmediate(r));
    assert.equal(el('items').querySelectorAll('label').length, 1);
    assert.equal(el('items').querySelector('b'), null);
    if (edition === 'Safari') {
      assert.deepEqual(manifest.permissions, ['activeTab']);
      assert.ok(el('profile').hidden && el('register').hidden);
      allowed = true;
      await el('tabs').onclick();
      assert.equal(el('items').children.length,2);
      el('items').querySelectorAll('input')[0].checked = false;
      el('name').value = 'Safari test';
      await el('send').onclick();
      assert.ok(!el('download').hidden);
      const blob = require('node:buffer').resolveObjectURL(el('download').href);
      const body = JSON.parse(await blob.text());
      assert.equal(body.name, 'Safari test');
      assert.deepEqual(body.links,[{title:'Last',url:'https://example.test/last'}]);
      assert.equal(fs.readdirSync(root).length,0);
      assert.ok((await mock.runtime.sendNativeMessage('org.offbydefault.openmarks',body)).queued);
      await el('page').onclick();
      assert.ok(el('download').hidden);
      console.log('PASS Safari selected file, no host permission, private tabs excluded, Swift inbox compatibility');
      return;
    }
    await el('register').onclick();
    assert.match(el('receiver').textContent, /Browser code/);
    assert.ok(local.target);
    await el('send').onclick();
    await el('tabs').onclick();
    assert.match(el('status').textContent, /declined/);
    assert.equal(el('items').children.length, 0);
    allowed = true;
    await el('tabs').onclick();
    assert.equal(el('items').children.length, 2);
    el('items').querySelectorAll('input')[0].checked = false;
    el('name').value = 'Study';
    await el('send').onclick();
    const inbox = path.join(root, 'Inbox');
    const batches = fs.readdirSync(inbox).map((f) => JSON.parse(fs.readFileSync(path.join(inbox, f))));
    assert.equal(batches.length, 2);
    assert.equal(batches.find((b) => b.session).links[0].title, 'Last');
    assert.equal(batches.find((b) => b.session).links.length, 1);
    assert.ok(!JSON.stringify(batches).includes('private'));
    const managed = {id:'1',name:'Study',title:'OpenMarks · Study'};
    local.managed=[managed];
    const tree = { title:managed.title, children:[
      {title:'Keep',url:'https://added.test/'}, {title:'Private',url:'https://excluded.test/'},
      {title:'Ignore',url:'file:///hidden'}] };
    mock.bookmarks={getSubTree:async()=>[tree]};
    fs.writeFileSync(path.join(root,'Browsers',local.target+'.json'),
      JSON.stringify({name:'Study',session:false,links:[{title:'Current',url:'https://current.test',collection:'Study'}]}));
    await el('returnLinks').onclick();
    assert.equal(el('items').children.length,2);
    const box=el('items').querySelector('input');
    assert.equal(box.checked,false);
    box.checked=true;
    tree.children[0].title='Changed';
    await el('send').onclick();
    assert.match(el('status').textContent,/changed/);
    assert.equal(fs.readdirSync(inbox).length,2);
    await el('returnLinks').onclick();
    el('items').querySelector('input').checked=true;
    await el('send').onclick();
    const inbound=fs.readdirSync(inbox).map(f=>JSON.parse(fs.readFileSync(path.join(inbox,f)))).find(b=>b.name==='From Study');
    assert.ok(inbound,el('status').textContent);
    assert.equal(inbound.links.length,1);
    assert.equal(inbound.links[0].title,'Changed');
    console.log(
      'PASS ' +
        edition +
        ' popup simulation through Swift host, registration, selected tabs, private and internal tabs excluded, permission refusal',
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}
trial('Firefox')
  .then(() => trial('Chromium'))
  .then(() => trial('Safari'))
  .catch((e) => {
    console.error(e);
    process.exitCode = 1;
  });
