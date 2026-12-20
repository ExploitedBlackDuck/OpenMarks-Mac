// Run the exact reader distributed to other platforms, using Web Crypto in Node.
const { webcrypto, createHash } = require('node:crypto');
const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const path = require('node:path');
const { parseHTML } = require('node:module').createRequire(
  path.resolve(process.argv[2], 'package.json'),
)('linkedom');
const file = readFileSync(process.argv[3], 'ascii');
const html = readFileSync('reader/OpenMarks-Reader.html', 'utf8');
const { document } = parseHTML(html);
const script = document.querySelector('script').textContent;
const hash = createHash('sha256').update(script).digest('base64');
assert.ok(html.includes("script-src 'sha256-" + hash + "'"));
assert.ok(html.includes("connect-src 'none'"));
assert.doesNotMatch(
  html,
  /fetch\(|XMLHttpRequest|localStorage|sessionStorage|sendBeacon|<iframe|<script src/i,
);
let hide;
const context = vm.createContext({
  crypto: webcrypto,
  TextEncoder,
  TextDecoder,
  URL,
  document,
  atob,
  btoa,
  window: {
    addEventListener(k, cb) {
      if (k === 'pagehide') hide = cb;
    },
  },
});
const el = (id) => document.getElementById(id);
Object.defineProperty(el('folder'), 'value', { value: '', writable: true });
el('pages').checked = false;
const exec = (s) => vm.runInContext(s, context);
exec(script);
(async () => {
  const phrase = 'Café test password 7';
  const output = await context.decodeCopy(file, phrase);
  assert.equal(output.entries.length, 2);
  assert.equal(output.name, 'Café demo');
  assert.ok(output.entries[0].page.includes('local needle'));
  assert.equal(output.entries[0].notes, 'private marker');
  assert.equal(output.entries[0].url, 'https://example.org/article?q=private#frag');
  assert.equal(output.entries[1].url, output.entries[0].url);
  assert.equal(output.entries[1].page, undefined);
  assert.doesNotMatch(JSON.stringify(output), /"id":|\.bin|browser|gone|redirect|secretScript/);
  await assert.rejects(context.decodeCopy(file, 'incorrect'));
  for (let i = 0; i < 5; i++) {
    const parts = file.split('.');
    parts[i] = (parts[i][0] === 'A' ? 'B' : 'A') + parts[i].slice(1);
    await assert.rejects(context.decodeCopy(parts.join('.'), phrase));
  }
  const fake = { text: async () => file, size: file.length, name: 'trial.omread' };
  await context.openFile(fake, phrase);
  assert.equal(el('rows').children.length, 2);
  el('search').value = 'NEEDLE café';
  el('search').oninput();
  assert.equal(el('rows').children.length, 1);
  el('search').value = '';
  el('pages').checked = true;
  el('pages').onchange();
  assert.equal(el('rows').children.length, 1);
  hide();
  assert.ok(el('library').hidden && !el('rows').children.length);
  assert.equal(exec('rows.length'), 0);
  const pending = context.openFile(fake, phrase);
  hide();
  await pending;
  assert.equal(exec('rows.length'), 0);
  assert.throws(() => context.show(null));
  assert.equal(context.valid({ ...output.entries[0], url: 'javascript:void(0)' }), false);
  assert.equal(context.valid({ ...output.entries[0], url: 'https://name:pass@example.org/' }), false);
  const untrusted = {
    ...output.entries[0],
    title: '<img src=x onerror=fail()>',
    page: '<script>1</script>',
  };
  context.show({ ...output, entries: Array(53).fill(untrusted) });
  assert.equal(el('rows').children.length, 50);
  assert.equal(el('rows').querySelector('img,script'), null);
  assert.match(el('rows').textContent, /onerror/);
  exec('page=1;render()');
  assert.equal(el('rows').children.length, 3);
  console.log(
    'PASS independent Web Crypto, all five changed JWE segments rejected, search, pagination, inert text, lock and late unlock cancellation',
  );
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
