// Exercise the bundled UI and a real Rust process for every transaction.
// The DOM and native panels are simulated. No browser or network is involved.
const path = require('node:path');
const { readFileSync, mkdtempSync, rmSync } = require('node:fs');
const { execFileSync } = require('node:child_process');
const { tmpdir } = require('node:os');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const { parseHTML } = require('node:module').createRequire(
  path.resolve(process.argv[2] || '.', 'package.json'),
)('linkedom');
const contents = path.resolve(process.argv[3] || 'target/OpenMarks.app/Contents');
const html = readFileSync(path.join(contents, 'Resources/OpenMarks.html'), 'utf8');
const rust = path.join(contents, 'Helpers/openmarks');
const files = ['guide.md', 'review.md'].map((name) => ({
  name,
  text: readFileSync('storage/examples/' + name, 'utf8'),
}));
const example = {
  name: 'browser.html',
  text: '<H1>Bookmarks</H1><DL><p><DT><H3>Tools</H3><DL><DT><A HREF="https://example.org/?a=1&amp;b=3" ADD_DATE="1700000000">One &amp; Two</A><DD>Read this<DT><A HREF="javascript:alert(1)">Bad</A><img src="https://example.invalid/image"></DL></DL>',
};
assert.match(html, /data:image\/png;base64,iVBOR/);
assert.ok(!html.includes('OM_BRAND_ASSET'));
assert.match(html, /connect-src 'none'/);
assert.doesNotMatch(html, /fetch\(|XMLHttpRequest|sendBeacon|<img\b|<iframe\b|<script src=/i);
async function trial(width, root) {
  const file = path.join(root, 'db-' + width);
  const call = (op, data) =>
    JSON.parse(
      execFileSync(rust, [op, file], {
        input: JSON.stringify(data),
        encoding: 'utf8',
        stdio: ['pipe', 'pipe', 'pipe'],
      }),
    );
  call('init');
  const { document } = parseHTML(html);
  const el = (id) => document.getElementById(id);
  for (const [id, value] of [
    ['view', 'list'],
    ['theme', 'teal'],
    ['order', 'new'],
    ['reading', 'unread'],
  ])
    Object.defineProperty(el(id), 'value', { value, writable: true });
  for (const dialog of document.querySelectorAll('dialog')) {
    dialog.showModal = () => (dialog.open = true);
    dialog.close = () => {
      dialog.open = false;
      dialog.onclose?.();
    };
  }
  let unavailable = false,
    missing = false,
    canceled = false;
  let copyCheck;
  let failure = false,
    prefs = {},
    downloaded,
    opened = 0,
    copied = '';
  const exportAnswers = [false, true];
  const discardAnswers = [false, true];
  let probes = 0, fileSelection, mobileSelection, backupResult;
  let locked = false,
    unlockAttempts = 0,
    autoChecks = 0;
  const handler = async (msg) => {
    switch (msg.op) {
      case 'saveRecoveryKit': return true;
      case 'checkBackup':
        if (backupResult instanceof Error) throw backupResult;
        return backupResult;
      case 'inbox': return {batches:[{name:'QA', links:['https://example.org/1','https://fresh.test','https://fresh.test'].map(url=>({title:url,url}))}]};
      case 'reviewMobile': {
        const phone = {title:'Shared <script>',url:'https://example.test',description:'<img src=x>',notes:'Mobile notes',
          status:'unread',favorite:false,tags:['hi'],collection:'Test',trashed:null};
        return {name:'<script>',token:'plan',rows:[{phone},{phone,local:{...phone,notes:'Mac notes'},conflict:true}],skipped:1};
      }
      case 'applyMobile':
        mobileSelection = msg;
        return {state:call('inspect')};
      case 'syncFolder':
        assert.ok(msg.withFiles);
        return {rows:[], fileMode:true, offers:[{upload:true, name:'x.txt',title:'Here',size:1,digest:'d'},
          {upload:false,name:'<script>',title:'There',size:2,digest:'e'}], previous:'old', location:'next',unchanged:0,trash:0};
      case 'finishSync':
        fileSelection=msg;
        return {};
      case 'saveSearches':
        return {};
      case 'page':
        assert.equal(msg.kind, 'check');
        probes++;
        if (probes===1) return {status:'404 · Missing'};
        if (probes===2) return {status:'302 · Redirect', location:'https://host.example/<script>'};
        if (probes===3) throw Error('Test timeout');
        return {status:'200 · Available'};
      case 'checkCopy':
        return copyCheck();
      case 'discard':
        return discardAnswers.shift();
      case 'unlock':
        if (!unlockAttempts++) throw Error('Incorrect passphrase');
        locked = false;
        return { state: call('inspect'), encrypted: true, automatic: true, preferences: prefs };
      case 'background':
        autoChecks++;
        throw Error('Manual review required');
      case 'load':
        if (locked) return { locked: true, missingEncrypted: false };
        if (unavailable) throw Error('The local database is revision 1. The last known revision was 2.');
        if (missing) return { missing: true, revision: 2 };
        return { state: call('inspect'), preferences: prefs };
      case 'preferences':
        prefs = msg;
        return {};
      case 'pickRecovery':
        return {
          token: 'preview1',
          library: 'synthetic-library',
          revision: 2,
          source: 'folder',
          generation: true,
          count: 2,
          trash: 1,
        };
      case 'cancelRestore':
        assert.equal(msg.token, 'preview1');
        canceled = true;
        return {};
      case 'restorePrepared':
        assert.equal(msg.token, 'preview1');
        missing = false;
        return { state: call('inspect'), preferences: prefs };
      case 'pick':
        return [...files, example];
      case 'open':
        opened++;
        return true;
      case 'copy':
        copied = msg.text;
        return true;
      case 'export':
        if (!exportAnswers.shift()) return false;
        downloaded = call('export');
        return true;
      default:
        if (failure) throw Error('No disk space');
        return { changes: call('apply-delta', msg) };
    }
  };
  const window = {
    webkit: { messageHandlers: { openmarks: { postMessage: handler } } },
    matchMedia: () => ({ matches: width <= 760, addEventListener() {} }),
    scrollTo() {},
  };
  const ctx = vm.createContext({ document, window, URL, setTimeout() {}, clearTimeout() {} });
  const exec = (s) => vm.runInContext(s, ctx);
  exec(document.querySelector('script').textContent);
  await window.readyForTests;
  const checkState = () => assert.deepEqual(JSON.parse(exec('JSON.stringify(db)')), call('inspect'));
  const count = () => el('list').querySelectorAll('.row').length;
  const click = (id) => el(id).onclick();
  const action = (a, index = 0) => {
    const target = el('list').querySelector('[data-index="' + index + '"] [data-action="' + a + '"]');
    assert.ok(target, a);
    return el('list').onclick({ target });
  };
  const query = (s) => {
    el('q').value = s;
    el('q').oninput();
  };
  const submit = () => el('form').onsubmit({ preventDefault() {} });
  const undo = () => el('toast').querySelector('button').onclick();
  el('theme').value = 'violet';
  el('theme').onchange();
  assert.equal(prefs.theme, 'violet');
  assert.ok(document.body.classList.contains('violet'));
  el('theme').value = 'teal';
  el('theme').onchange();
  assert.ok(!document.body.classList.contains('violet'));
  assert.ok(exec('ready'), el('notice').textContent);
  assert.equal(count(), 0);
  assert.equal(el('restoreFolder').hidden, false);
  await click('restoreFolder');
  assert.ok(el('preview').open);
  assert.match(el('plan').textContent, /Revision 2 .* 2 bookmarks .* 1 in Trash/);
  click('cancelImport');
  assert.equal(canceled, true);
  assert.equal(count(), 0);
  unavailable = true;
  await exec('startApp()');
  assert.ok(!exec('ready'));
  assert.ok(el('header').hidden && el('layout').hidden && el('recoveryChoices').hidden);
  assert.ok(!el('rescue').hidden && !el('retryChoice').hidden && !el('retryLoad').disabled);
  assert.match(el('rescueMessage').textContent, /last known revision was 2/);
  await click('retryLoad');
  assert.ok(!el('retryLoad').disabled);
  unavailable = false;
  await click('retryLoad');
  assert.ok(exec('ready') && el('rescue').hidden && !el('layout').hidden);
  unavailable = true;
  await exec('startApp()');
  unavailable = false;
  missing = true;
  await click('retryLoad');
  assert.ok(el('retryChoice').hidden && !el('recoveryChoices').hidden);
  assert.equal(el('rescue').hidden, false);
  assert.ok(el('layout').hidden);
  assert.match(el('rescueMessage').textContent, /revision was 2/);
  await click('rescueFolder');
  await click('commitImport');
  checkState();
  assert.equal(missing, false);
  assert.equal(el('rescue').hidden, true);
  assert.equal(el('layout').hidden, false);
  assert.equal(el('preview').open, false);
  for (const button of document.querySelectorAll('[data-icon]'))
    assert.ok(button.querySelector('svg path'), button.id);
  if (width === 390) {
    click('sidebarToggle');
    assert.equal(el('main').inert, true);
    click('closeSide');
    assert.equal(el('main').inert, false);
  }
  const chars = ctx.planImport(
    [
      {
        name: 'characters.html',
        text: '<A HREF="https://example.org/a">Caf&#XE9; &#128278;</A><A HREF="https://example.org/b">Bad &#x110000; &#55296;</A>',
      },
    ],
    { bookmarks: [] },
  );
  assert.deepEqual(
    Array.from(chars.items, (b) => b.title),
    ['Café 🔖', 'Bad � �'],
  );
  const anchor = '<DT><A HREF="https://example.org/one">One</A>';
  const folderFile = {
    name: 'dup.html',
    text: ['A', 'B'].map((k) => '<H3>' + k + '</H3><DL>' + anchor + '</DL>').join(''),
  };
  const plan = ctx.planImport([folderFile], { bookmarks: [] });
  assert.equal(plan.items.length, 2);
  assert.equal(plan.items[1].collection, 'B');
  assert.equal(
    ctx.planImport([folderFile], {
      bookmarks: plan.items.map((b) => ({ ...b, sourceKey: [b.source, b.original] })),
    }).items.length,
    0,
  );
  // Reordering a repeat export must not import a second copy in A and lose B.
  const first = { ...plan.items[0], sourceKey: ['dup.html', plan.items[0].original] };
  const reversed = {
    ...folderFile,
    text: '<H3>B</H3><DL>' + anchor + '</DL><H3>A</H3><DL>' + anchor + '</DL>',
  };
  const deltaImport = ctx.planImport([reversed], { bookmarks: [first] });
  assert.deepEqual(
    Array.from(deltaImport.items, (b) => b.collection),
    ['B'],
  );
  assert.equal(deltaImport.matches.size, 1);
  assert.equal(
    ctx.planImport([folderFile], { bookmarks: [{ ...first, collection: 'Moved' }] }).items.length,
    1,
  );
  const htmlPlan = (text) => ctx.planImport([{ name: 'links.html', text }], { bookmarks: [] });
  const raw =
    '<A TITLE="2 > 1 href=\'https://wrong.invalid\' add_date=1" HREF="https://example.org/?x=1&amp;y=2" TAGS="Caf&eacute;, B, B" ADD_DATE=1700000000>Caf&eacute; &mdash; <i>Books</i></A>';
  const youtube = ctx.compileSearch('is:youtube',exec('db'));
  const videos = htmlPlan('<DL><p><DT><H3>OpenTube</H3><DL><p><DT><A HREF="https://www.youtube.com/watch?v=Abc12345678">Title &lt;test&gt;</A></DL></DL>');
  assert.equal(videos.items[0].collection,'OpenTube');
  assert.equal(videos.items[0].title,'Title <test>');
  assert.ok(youtube(videos.items[0]));
  assert.ok(youtube({url:'https://youtu.be/Abc12345678'}));
  assert.ok(!youtube({url:'https://youtube.com.example.org/?youtube.com'}));
  assert.ok(!youtube({url:'https://notyoutube.com/'}));
  if (process.env.OT_IMPORT_FIXTURE) {
    const incoming = htmlPlan(readFileSync(process.env.OT_IMPORT_FIXTURE, 'utf8'));
    assert.deepEqual(Array.from(incoming.items, b=>b.title),['Second','Title <revised>']);
    assert.ok(incoming.items.every(b=>youtube(b) && b.collection==='OpenTube' && !b.notes));
    assert.equal(incoming.skipped,0);
    assert.equal(incoming.warnings.length,1);
    assert.match(incoming.warnings[0],/^HTML keeps links/);
    console.log('PASS actual OpenTube export in OpenMarks import preview',width);
  }
  const messy = htmlPlan(
    '<!--' +
      anchor +
      '--><script>' +
      anchor +
      '</script><style>' +
      anchor +
      '</style>' +
      '<DL><DT><H3>Research/News</H3><DD>Folder<DL><DT>' +
      raw +
      '<DD>First <b>message</b><br>end<DT><H3>Next</H3><DD>Folder info<DL><DT><A>missing URL</A><DD>Wrong' +
      '<DT><A href=https://example.org/a?x=1>Unclosed<DT><A href="https://example.net">Second</A>' +
      '<A href="https://example.net" href="https://wrong.invalid">Two links</A></DL></DL></DL>',
  );
  assert.equal(messy.skipped, 2);
  assert.deepEqual(
    Array.from(messy.items, (b) => b.title),
    ['Café \u2014 Books', 'Unclosed', 'Second'],
  );
  const imported = messy.items[0];
  assert.equal(imported.url, 'https://example.org/?x=1&y=2');
  assert.equal(imported.original, raw);
  const previousURL = ctx.planImport([{ name: 'links.html', text: raw }], {
    bookmarks: [{ ...imported, url: 'https://wrong.invalid', sourceKey: ['links.html', raw] }],
  });
  assert.equal(previousURL.items.length, 0);
  assert.match(previousURL.warnings.join(' '), /different URL.*example.org/);
  assert.equal(imported.collection, 'Research∕News');
  assert.equal(imported.description, 'First message end');
  assert.equal(imported.created, '2023-11-14T22:13:20.000Z');
  assert.deepEqual(Array.from(imported.tags), ['Café', 'B']);
  assert.equal(messy.items[1].collection, 'Research∕News/Next');
  assert.equal(messy.items[1].url, 'https://example.org/a?x=1');
  const good = ['https://[::1]:8080/q', 'https://例子.测试/a', 'https://127.0.0.1/'];
  const bad = [
    'https://127.1',
    'https://x:',
    'https://-x',
    'https://x..net',
    'https://x-.org',
    'https://' + 'é'.repeat(33) + '.org',
  ];
  const mixed = htmlPlan([...bad, ...good].map((url) => '<a href="' + url + '">X</a>').join(''));
  assert.deepEqual(
    Array.from(mixed.items, (b) => b.url),
    good,
  );
  assert.equal(mixed.skipped, bad.length);
  const bom = {
    name: 'bom.md',
    text: '\uFEFF---\r\nurl: https://example.org/notes\r\n---\r\nCafé\r\n',
  };
  const mdPlan = ctx.planImport(
    [
      bom,
      ...[
        'id: old',
        'id: ' + 'é'.repeat(129),
        'last_opened: ["2026-01-01"]',
        'collection: Bad\u007fPath',
        'description: "\\u0000"',
      ].map((line) => ({ ...bom, text: bom.text.replace('url:', line + '\r\nurl:') })),
    ],
    { bookmarks: [], deletedIDs: ['old'] },
  );
  assert.equal(mdPlan.skipped, 5);
  assert.equal(mdPlan.items[0].original, bom.text);
  assert.equal(mdPlan.items[0].notes, 'Café\r\n');
  const bulkPlan = htmlPlan(
    Array.from(
      { length: 101 },
      (_, i) => '<A href="https://test.invalid/' + i + '">Title ' + i + '</A>',
    ).join(''),
  );
  exec('preview')(bulkPlan);
  assert.equal(el('details').children.length, 50);
  assert.ok(!el('pages').hidden && el('prevPage').disabled);
  function pageKey(key,ctrlKey=false) {
    const event = new document.defaultView.Event('keydown',{bubbles:true,cancelable:true});
    Object.assign(event,{key,ctrlKey});
    el('details').dispatchEvent(event);
  }
  pageKey('ArrowLeft');
  pageKey('ArrowRight',true);
  assert.match(el('pageRange').textContent,/1–50/);
  pageKey('ArrowRight');
  assert.match(el('pageRange').textContent,/51–100/);
  pageKey('End');
  assert.match(el('pageRange').textContent,/101–/);
  pageKey('Home');
  assert.match(el('pageRange').textContent,/1–50/);
  pageKey('ArrowRight');
  const list = el('details');
  const originalFocus = list.focus;
  let focused = false;
  list.focus = () => { focused = true; };
  const active = Object.getOwnPropertyDescriptor(document,'activeElement');
  Object.defineProperty(document,'activeElement',{configurable:true,get:()=>el('nextPage')});
  click('nextPage');
  assert.ok(focused,'focus returns to preview when Next becomes disabled');
  list.focus = originalFocus;
  if (active) Object.defineProperty(document,'activeElement',active);
  else delete document.activeElement;
  pageKey('Home');
  click('nextPage');
  pageKey('ArrowRight');
  pageKey('ArrowRight');
  console.log('PASS focused preview navigation and page limits',width);
  assert.match(el('details').textContent, /Title 100/);
  assert.ok(el('nextPage').disabled);
  click('prevPage');
  assert.match(el('pageRange').textContent, /51–100/);
  click('cancelImport');
  await click('import');
  assert.match(el('plan').textContent, /3 to add · 1 skipped/);
  assert.match(el('details').textContent, /custom_label/);
  await click('commitImport');
  checkState();
  assert.equal(count(), 3);
  assert.ok(el('restoreFolder').hidden);
  assert.equal(call('export').bookmarks.find((b) => b.id === 'bm-a').source_md, files[0].text);
  await click('import');
  assert.match(el('plan').textContent, /0 to add/);
  click('cancelImport');
  await undo();
  checkState();
  assert.equal(count(), 0);
  await undo();
  checkState();
  assert.equal(count(), 3);
  query('café WORK sqlite');
  assert.equal(count(), 1);
  exec("navigate('c:Work')");
  assert.equal(count(), 1);
  query('');
  exec("navigate('all')");
  query('One & Two');
  assert.equal(count(), 1);
  await action('book');
  assert.equal(el('url').value, 'https://example.org/?a=1&b=3');
  await click('cancel');
  query('');
  click('add');
  for (const url of [
    'javascript:alert(1)',
    'file:///tmp/x',
    'http://u:p@x',
    'https:////x',
    'https://x\ny',
  ]) {
    el('url').value = url;
    await submit();
    assert.ok(el('editor').open);
    assert.ok(el('open').disabled);
  }
  el('url').value = 'https://example.org/guide?q=a%2Fb#section-2';
  el('url').oninput();
  assert.equal(el('save').textContent, 'Keep both');
  el('title').value = '<b>Test</b>';
  el('notes').value = 'Find me in a note';
  el('tags').value = 'security, café, café';
  el('description').value = 'Unique description';
  el('collection').value = 'Work/Deep/Folder';
  function saveKey(node, overrides={}) {
    const event=new document.defaultView.Event('keydown',{bubbles:true,cancelable:true});
    Object.assign(event,{key:'s',metaKey:true,...overrides});
    node.dispatchEvent(event);
    return event.defaultPrevented;
  }
  let submitted, saveCount=0;
  el('form').requestSubmit=button=>{
    assert.equal(button.id,'save');
    saveCount++;
    submitted=submit();
  };
  failure = true;
  for(const flags of [{repeat:true},{altKey:true},{shiftKey:true},{isComposing:true}])saveKey(el('notes'),flags);
  assert.equal(saveCount,0);
  const selectedField=el('notes');
  const originalActive=Object.getOwnPropertyDescriptor(document,'activeElement');
  const originalFieldFocus=selectedField.focus;
  const restoredRanges=[];
  let activeField=selectedField;
  Object.defineProperty(document,'activeElement',{configurable:true,get:()=>activeField});
  Object.assign(selectedField,{
    selectionStart:1,selectionEnd:5,selectionDirection:'backward',
    focus(){activeField=this;},
    setSelectionRange(...args){restoredRanges.push(args);}
  });
  saveKey(el('notes'));
  saveKey(el('notes'));
  activeField=document.body;
  selectedField.selectionStart=selectedField.selectionEnd=0;
  await submitted;
  assert.equal(activeField===selectedField,true);
  assert.deepEqual(restoredRanges,[[1,5,'backward']]);
  console.log('PASS failed save restores field and backward selection');
  assert.equal(saveCount,1);
  assert.match(el('editMessage').textContent, /No disk space/);
  assert.ok(el('editor').open);
  assert.equal(window.openMarksQuitStatus(),'draft');
  exec('busy=true');
  assert.equal(window.openMarksQuitStatus(),'busy');
  exec('busy=false');
  assert.equal(window.openMarksQuitStatus(),'draft');
  console.log('PASS failed bookmark save keeps draft and busy quit status separate',width);
  assert.equal(el('notes').value, 'Find me in a note');
  failure = false;
  saveKey(el('notes'),{metaKey:false,ctrlKey:true});
  await submitted;
  assert.equal(saveCount,2);
  assert.equal(restoredRanges.length,1);
  if(originalActive)Object.defineProperty(document,'activeElement',originalActive);
  else delete document.activeElement;
  selectedField.focus=originalFieldFocus;
  for(const key of ['selectionStart','selectionEnd','selectionDirection','setSelectionRange'])delete selectedField[key];
  delete el('form').requestSubmit;
  console.log('PASS bookmark shortcut guards repeated saves and supports retry',width);
  checkState();
  assert.equal(count(), 4);
  assert.equal(el('list').querySelector('.name b'), null);
  query('unique folder security');
  assert.equal(count(), 1);
  el('view').value = 'grid';
  el('view').onchange();
  assert.equal(prefs.view, 'grid');
  assert.equal(count(), 1);
  await action('favorite');
  checkState();
  assert.equal(el('list').querySelector('.star').getAttribute('aria-pressed'), 'true');
  await action('book');
  el('notes').value = 'Edited offline';
  await submit();
  await action('book');
  await click('copy');
  assert.match(copied, /guide/);
  await click('cancel');
  query('edited offline');
  assert.equal(count(), 1);
  await action('book');
  el('reading').value = 'archived';
  await submit();
  assert.equal(count(), 0);
  exec("navigate('archive')");
  assert.equal(count(), 1);
  await action('book');
  await click('trash');
  assert.equal(count(), 0);
  await undo();
  checkState();
  assert.equal(count(), 1);
  await action('book');
  el('notes').value = 'Draft';
  const leaving = click('cancel');
  assert.equal(el('form').inert,true);
  assert.equal(exec('window.openMarksQuitStatus()'),'busy');
  await click('cancel');
  await leaving;
  assert.equal(discardAnswers.length,1);
  assert.equal(el('form').inert,false);
  assert.equal(el('notes').value,'Draft');
  console.log('PASS duplicate bookmark discard ignored and draft retained', width);
  assert.equal(el('editor').open, true);
  await click('cancel');
  assert.equal(discardAnswers.length, 0);
  assert.equal(el('editor').open, false);
  await click('export');
  assert.equal(downloaded, undefined);
  await click('export');
  assert.equal(downloaded.bookmarks.length, 4);
  assert.equal(downloaded.bookmarks.find((b) => b.title === '<b>Test</b>').notes_md, 'Edited offline');
  assert.equal(opened, 0);
  exec("navigate('all')");
  query('');
  click('select');
  click('allVisible');
  await click('move');
  checkState();
  assert.equal(count(), 0);
  await undo();
  checkState();
  assert.equal(count(), 3);
  await action('book');
  await click('open');
  assert.equal(opened, 1);
  await click('cancel');
  assert.equal(el('editor').open, false);
  assert.equal(call('inspect').bookmarks.length, 4);
  const items = Array.from({ length: 96 }, (_, i) => ({
    ...exec('baseItem()'),
    title: 'Synthetic bookmark ' + i,
    url: 'https://example.org/' + i,
    collection: 'QA/' + (i % 8),
    tags: ['test' + (i % 5)],
  }));
  await exec('change')({ op: 'import', items });
  checkState();
  const previous = exec('db');
  const row = { id: 'unknown', revision: previous.revision + 1, favorite: true };
  const delta = { library: previous.library, revision: row.revision, bookmarks: [row] };
  for (const bad of [
    delta,
    { ...delta, library: 'other' },
    { ...delta, revision: previous.revision },
    { ...delta, bookmarks: [row, row] },
  ])
    assert.throws(() => ctx.mergeChanges(previous, bad), /Reopen/);
  checkState();
  assert.equal(call('inspect').bookmarks.length, 100);
  assert.equal(count(), 99);
  query('bookmark 83');
  assert.equal(count(), 1);
  query('');
  exec("navigate('c:QA')");
  assert.equal(count(), 96);
  el('view').value = 'compact';
  el('view').onchange();
  assert.equal(count(), 96);
  for (const value of ['nothingmatches123','qa','']) {
    el('navFilter').value=value; el('navFilter').oninput();
    assert.equal(!!el('nav').querySelector('[data-scope="c:QA"]'),value!=='nothingmatches123');
    assert.equal(exec('scope'),'c:QA');
  }
  assert.equal(el('nav').querySelector('[data-scope="c:QA"] small').textContent, '96');
  ctx.securityPanel();
  await el('saveRecoveryKit').onclick();
  assert.match(el('toolStatus').textContent,/Recovery tools verified/);
  const beforeBackupTest = JSON.stringify(call('inspect'));
  for (const [relation, expected] of Object.entries({
    different:/another library/, older:/older/, newer:/higher revision/,
    diverged:/records differ/, settings:/searches differ/, match:/settings match/,
  })) {
    backupResult = {relation,revision:12,current:15,count:9,trash:2,files:3,profiles:1,searches:4};
    await el('checkBackup').onclick();
    assert.match(el('backupReport').textContent, expected);
    assert.match(el('backupReport').textContent, /including 2 in Trash/);
    assert.equal(el('backupReport').hidden, false);
  }
  backupResult = new Error('Wrong passphrase');
  await el('checkBackup').onclick();
  assert.equal(el('backupReport').textContent,'');
  assert.match(el('toolStatus').textContent,/Wrong passphrase/);
  backupResult = null;
  await el('checkBackup').onclick();
  assert.ok(el('backupReport').hidden);
  assert.match(el('toolStatus').textContent,/canceled/);
  assert.equal(JSON.stringify(call('inspect')), beforeBackupTest);
  console.log('PASS recovery tools and six read-only backup outcomes in Protection', width);
  await ctx.inboxPanel();
  el('batch0').onclick();
  el('markFresh').onclick();
  assert.equal(el('selectedCount').textContent,'1 of 3 selected');
  assert.equal(exec("compileSearch('title:\"bookmark 83\" url:org/83 -has:notes', db)(db.bookmarks.find(b=>b.title==='Synthetic bookmark 83'))"), true);
  await el('reviewMobile').onclick();
  const mobileBoxes = exec("readButtons('mobilePick')");
  assert.equal(mobileBoxes.length,2);
  assert.ok(mobileBoxes.every(b=>!b.checked));
  assert.match(el('toolBody').textContent,/Conflict/);
  assert.match(el('toolBody').textContent,/Mac notes/);
  assert.equal(el('toolBody').querySelector('script, img'),null);
  mobileBoxes[1].checked=true;
  await el('applyMobile').onclick();
  assert.equal(mobileSelection,undefined);
  el('confirmMobile').checked=true;
  await el('applyMobile').onclick();
  assert.deepEqual(Array.from(mobileSelection.picks),[1]);
  assert.equal(mobileSelection.token,'plan');
  assert.equal(mobileSelection.confirmed,true);
  assert.ok(el('reviewMobile'),el('toolStatus').textContent);
  console.log('PASS mobile Inbox, escaped content, explicit selection and confirmation',width);
  ctx.syncPanel();
  el('withFiles').checked=true;
  await el('folderSync').onclick();
  assert.equal(el('enableAuto'),null);
  assert.ok(!el('comparison').querySelector('script'));
  const fileBoxes=exec("readButtons('fileOffer')");
  assert.ok(fileBoxes.every(box=>!box.checked));
  fileBoxes[1].checked=true;
  await el('applySync').onclick();
  assert.equal(fileSelection,undefined);
  el('switchOK').checked=true;
  await el('applySync').onclick();
  assert.equal(fileSelection.confirmSwitch,true);
  assert.equal(fileSelection.auto,false);
  assert.deepEqual(Array.from(fileSelection.selectedFiles),[1]);
  console.log('PASS manual sync opt-in, destination confirmation and selected file index',width);
  ctx.queriesPanel();
  assert.equal(el('quick0').textContent,'Untagged · '+exec('db.bookmarks.filter(b=>active(b)&&!b.tags.length).length'));
  assert.ok(exec("compileSearch('is:unsorted is:untagged',db)({collection:'Unsorted',tags:[]})"));
  assert.ok(!exec("compileSearch('is:unsorted',db)({collection:'Unsorted/Other'})"));
  assert.ok(el('quick3').textContent.includes('YouTube links'));
  el('quick2').onclick();
  assert.equal(el('q').value,'is:unread is:unopened');
  assert.equal(exec('scope'),'all');
  el('q').value='';
  ctx.navigate('c:QA');
  ctx.queriesPanel();
  el('queryInput').value = 'collection:qa "bookmark 83" OR "bookmark 84"';
  el('queryInput').oninput();
  assert.equal(el('ruleCount').textContent, '2 matching bookmarks');
  el('queryName').value='Saved QA';
  await el('saveQuery').onclick();
  assert.equal(el('nav').querySelector('[data-scope="s:0"] small').textContent,'2');
  el('editQ0').onclick();
  el('queryInput').value='collection:qa "bookmark 83" -"bookmark 84"';
  await el('saveQuery').onclick();
  assert.equal(exec('savedQueries.length'),1);
  el('nav').onclick({target:el('nav').querySelector('[data-scope="s:0"]')});
  assert.equal(count(),1);
  assert.equal(exec('scope'),'c:QA');
  query('');
  await el('removeQ0').onclick();
  assert.equal(el('smartNav'),null);
  assert.equal(ctx.compileSearch('added:7d -is:favorite',exec('db'))({created:new Date(Date.now()-60000).toISOString()}),true);
  assert.equal(ctx.compileSearch('added:7d',exec('db'))({created:'2000-01-01'}),false);
  assert.equal(ctx.compileSearch('OR',exec('db'))({}),false);
  console.log('PASS smart collection scope, rules, live counts, edit, run and removal',width);
  ctx.linksPanel();
  assert.equal(probes,0);
  assert.ok(el('runChecks').disabled);
  const boxes = exec("readButtons('pickOne')");
  for (const box of boxes.slice(0,4)) { box.checked=true; box.onchange(); }
  await el('runChecks').onclick();
  assert.equal(probes,4);
  assert.equal(el('checkRows').querySelector('script'),null);
  assert.ok(el('checkRows').textContent.includes('Test timeout'));
  for (const key of ['missing','redirect','inconclusive','available']) {
    el('stat-'+key).onclick();
    assert.equal(exec("readButtons('pickOne').length"),1);
    assert.equal(exec("found.filter(compileSearch('health:"+key+"',db)).length"),1);
  }
  el('clearResults').onclick();
  assert.equal(exec('checkResults.size'),0);
  assert.equal(probes,4);
  console.log('PASS opt-in health filters, redirect escaping, timeout and clearing',width);
  const matchFile = [{name:'locations.html', text:raw+raw}];
  const reusedURL = ctx.planImport(matchFile, {bookmarks:[]}).items[0].url;
  const mixedLocations = ctx.planImport(matchFile, {bookmarks:[
    {url:reusedURL,trashed:true},{url:reusedURL,status:'archived'},{url:reusedURL}
  ]});
  assert.equal(mixedLocations.matches.size,2);
  assert.equal(mixedLocations.matchReasons.get(mixedLocations.items[0]),'Trash, Archive, Active library');
  const directional = {title:'Invoice\u202Etxt',collection:'\u2066QA',url:'https://example.org/\u200F'};
  exec('preview')({items:[directional],warnings:['\u061CNote'],skipped:0,matches:new Set()});
  assert.match(el('details').textContent,/\[U\+061C\]Note.*Invoice\[U\+202E\]txt.*\[U\+2066\]QA.*\[U\+200F\]/);
  assert.equal(directional.title,'Invoice\u202Etxt');
  el('cancelImport').onclick();
  console.log('PASS OM-01 directional controls visible without changing original',width);
  const longList = Array.from({length:105},(_,i)=>({...directional,title:'Bookmark '+i}));
  exec('preview')({items:longList,warnings:['Warning'],skipped:0,matches:new Set([longList[49],longList[104]])});
  for(const [n,name] of [[1,49],[2,104],[1,49]]) {
    el('nextMatch').onclick();
    assert.equal(el('matchPosition').textContent,'Match '+n+' of 2');
    assert.ok(el('details').querySelector('[aria-current="true"]').textContent.startsWith('Bookmark '+name+' '));
    assert.equal(exec('importing.items.length'),105);
  }
  el('skipMatches').checked=true;
  el('skipMatches').onchange();
  assert.ok(el('matchNav').hidden);
  assert.equal(exec('importing.items.length'),103);
  el('cancelImport').onclick();
  console.log('PASS match navigation crosses pages, wraps, respects warnings and leaves the import unchanged',width);
  // Linkedom has no layout or tab traversal. Supply visibility and focus only.
  exec('preview')(mixedLocations);
  const previewDialog=el('preview');
  previewDialog.setAttribute('open','');
  const previousActive=Object.getOwnPropertyDescriptor(document,'activeElement');
  let current=el('skipMatches');
  Object.defineProperty(document,'activeElement',{configurable:true,get:()=>current});
  const restoreControls=[];
  for(const control of previewDialog.querySelectorAll('button, input, select, textarea, summary, #details')){
    const {focus,getClientRects}=control;
    control.focus=()=>{ current=control; };
    control.getClientRects=()=>control.closest('[hidden]')?[]:[{}];
    restoreControls.push(()=>Object.assign(control,{focus,getClientRects}));
  }
  function tabTo(id,shiftKey=false){
    const event=new document.defaultView.Event('keydown',{bubbles:true,cancelable:true});
    Object.assign(event,{key:'Tab',shiftKey});
    current.dispatchEvent(event);
    assert.equal(current.id,id);
  }
  tabTo('nextMatch');
  el('nextMatch').onclick();
  assert.equal(current.id,'nextMatch');
  tabTo('details');
  tabTo('nextMatch',true);
  tabTo('skipMatches',true);
  el('skipMatches').checked=true;
  el('skipMatches').onchange();
  tabTo('details');
  tabTo('skipMatches',true);
  restoreControls.forEach(reset=>reset());
  if(previousActive)Object.defineProperty(document,'activeElement',previousActive);
  else delete document.activeElement;
  previewDialog.removeAttribute('open');
  el('cancelImport').onclick();
  console.log('PASS Tab and Shift+Tab include visible matching URL navigation only',width);
  const previewPlan = ctx.planImport([{ name: 'review.html', text: raw + raw + anchor }], exec('db'));
  exec('preview')(previewPlan);
  assert.equal(el('matchOption').hidden, false);
  assert.equal(el('matchCount').textContent, '1');
  assert.match(el('details').textContent,/Matching URL · Earlier in this import/);
  assert.match(el('details').textContent, /https:\/\/example.org\/\?x=1&y=2/);
  assert.ok(!el('details').querySelector('a'));
  function toggle() {
    el('skipMatches').checked = !el('skipMatches').checked;
    el('skipMatches').onchange();
  }
  toggle();
  assert.match(el('plan').textContent, /2 to add · 1 skipped/);
  toggle();
  assert.match(el('plan').textContent, /3 to add · 0 skipped/);
  toggle();
  failure = true;
  await click('commitImport');
  assert.match(el('importError').textContent, /No disk space/);
  assert.ok(!el('skipMatches').disabled && !el('cancelImport').disabled);
  checkState();
  failure = false;
  await click('commitImport');
  checkState();
  assert.equal(call('inspect').bookmarks.length, 102);
  const savedLink = call('inspect').bookmarks.find((b) => b.url === imported.url);
  assert.deepEqual(savedLink.tags, ['Café', 'B']);
  assert.equal(savedLink.sourceKey[1], raw);
  await undo();
  checkState();
  assert.equal(count(), 99);
  exec('preview')(ctx.planImport([{ name: 'other.htm', text: raw }], exec('db')));
  assert.equal(el('skipMatches').checked, false);
  toggle();
  assert.ok(el('commitImport').disabled);
  assert.match(el('plan').textContent, /0 to add · 1 skipped/);
  assert.match(el('plan').textContent,/All URLs match/);
  assert.match(el('details').textContent,/HTML keeps links/);
  assert.ok(el('pages').hidden);
  toggle();
  assert.ok(!el('commitImport').disabled);
  assert.doesNotMatch(el('plan').textContent,/All URLs match/);
  assert.match(el('details').textContent,/Matching URL/);
  toggle();
  assert.ok(el('commitImport').disabled);
  console.log('PASS all matching URLs explained and reversible',width);
  click('cancelImport');
  // Filtering a group of selected rows must not apply Trash to hidden rows.
  exec("navigate('c:QA')");
  click('select');
  click('allVisible');
  assert.equal(el('picked').textContent, '96 selected');
  query('bookmark 83');
  assert.equal(count(), 1);
  assert.equal(el('picked').textContent, '1 selected');
  await click('move');
  checkState();
  assert.deepEqual(
    call('inspect')
      .bookmarks.filter((b) => b.collection.startsWith('QA/') && b.trashed)
      .map((b) => b.title),
    ['Synthetic bookmark 83'],
  );
  await undo();
  query('');
  click('select');
  click('allVisible');
  exec("navigate('archive')");
  assert.ok(el('move').disabled);
  assert.equal(exec('picked.size'), 0);
  click('select');

  const pages = Array.from({ length: 205 }, (_, i) => ({
    ...exec('baseItem()'),
    title: 'Page test ' + i,
    url: 'https://example.net/page/' + i,
    collection: 'Bench',
    created: '2025-06-23T10:00:00Z',
  }));
  pages.at(-1).created = '2025-06-23T10:00:00.500Z';
  await exec('change')({ op: 'import', items: pages });
  exec("navigate('c:Bench')");
  const [top, bottom] = document.querySelectorAll('.resultPages');
  assert.ok(!top.hidden && !bottom.hidden);
  assert.equal(count(), 100);
  assert.equal(exec('found[0].title'), 'Page test 204');
  assert.match(top.textContent, /1–100 of 205/);
  const second = exec('found[1].id');
  await action('favorite', 1);
  assert.equal(exec('found[1].id'), second);
  assert.ok(exec('found[1].favorite'));
  click('select');
  click('allVisible');
  assert.equal(el('picked').textContent, '100 selected');
  bottom.lastElementChild.onclick();
  assert.equal(el('picked').textContent, '0 selected');
  assert.ok(el('move').disabled);
  assert.equal(count(), 100);
  await action('book', 100);
  assert.equal(el('picked').textContent, '1 selected');
  el('view').value = 'grid';
  el('view').onchange();
  assert.equal(el('picked').textContent, '1 selected');
  assert.equal(
    el('list').querySelector('[data-index="100"] .book').getAttribute('aria-pressed'),
    'true',
  );
  top.lastElementChild.onclick();
  assert.equal(count(), 5);
  assert.ok(top.lastElementChild.disabled && bottom.lastElementChild.disabled);
  click('allVisible');
  await click('move');
  assert.equal(count(), 100);
  assert.match(top.textContent, /101–200 of 200/);
  assert.equal(call('inspect').bookmarks.filter((b) => b.trashed && b.collection === 'Bench').length, 5);
  await undo();
  checkState();
  bottom.firstElementChild.onclick();
  assert.ok(top.firstElementChild.disabled);
  top.lastElementChild.onclick();
  const beyond = exec('found[204].url');
  query(beyond);
  assert.equal(count(), 1);
  assert.ok(top.hidden && bottom.hidden);
  await action('book');
  assert.equal(el('url').value, beyond);
  await click('cancel');
  query('');
  assert.match(top.textContent, /1–100 of 205/);
  top.lastElementChild.onclick();
  el('order').value = 'title';
  el('order').onchange();
  assert.match(top.textContent, /1–100 of 205/);
  const identity = call('identity');
  const oldState = exec('db');
  const verified = { folder: 'Offline test', last: identity.revision, verified: identity.revision };
  ctx.accept({ identity, copy: verified });
  assert.throws(() => ctx.accept({ identity: { ...identity, revision: 0 } }), /Reopen/);
  let resolveCheck;
  copyCheck = () =>
    new Promise((resolve) => {
      resolveCheck = resolve;
    });
  const pendingCheck = click('storage');
  assert.ok(el('retry').disabled);
  assert.match(el('revision').textContent, /Checking/);
  resolveCheck({
    identity,
    copy: { folder: 'Offline test', last: identity.revision, error: 'Disconnected' },
  });
  await pendingCheck;
  assert.ok(!el('retry').disabled && !el('notice').hidden);
  assert.match(el('pending').textContent, /Disconnected/);
  assert.match(el('status').textContent, /unverified/);
  click('done');
  copyCheck = () => ({ identity, copy: verified });
  await click('storage');
  assert.ok(el('notice').hidden);
  assert.equal(el('pending').textContent, '');
  assert.equal(exec('db'), oldState);
  click('done');
  copyCheck = () => {
    throw Error('Folder failed');
  };
  await click('storage');
  assert.match(el('pending').textContent, /Folder failed/);
  assert.equal(el('retry').disabled, false);
  click('done');
  copyCheck = () =>
    new Promise((resolve) => {
      resolveCheck = resolve;
    });
  const late = click('storage');
  click('done');
  ctx.accept({
    identity,
    copy: { folder: 'New folder', last: identity.revision, verified: identity.revision },
  });
  resolveCheck({ identity, copy: verified });
  await late;
  assert.equal(el('location').textContent, 'New folder');
  checkState();
  locked = true;
  await ctx.startApp();
  assert.ok(el('layout').hidden && !el('unlockBox').hidden && el('rescueEncrypted').hidden);
  await click('unlock');
  assert.match(el('rescueError').textContent, /Incorrect passphrase/);
  assert.ok(el('layout').hidden);
  await click('unlock');
  assert.ok(!el('layout').hidden && el('rescue').hidden);
  assert.match(el('location').textContent, /encrypted/);
  assert.ok(exec('autoSync'));
  exec('selecting=true');
  await ctx.backgroundTick();
  assert.equal(autoChecks, 0);
  exec('selecting=false');
  await ctx.backgroundTick();
  assert.equal(autoChecks, 1);
  assert.ok(!exec('autoSync'));
  checkState();
  console.log('PASS locked UI, failed unlock, retry, idle sync guard and pause', width);

  console.log(
    'PASS page boundaries, scoped selection, filtered Trash, page Undo, date ties, read-only recovery refresh, stale replies',
    width,
  );
  console.log(
    'PASS bundled DOM + Rust at simulated width',
    width,
    'incremental updates vs full reads, restore preview, cancel, blocked library, retry, missing library screen, themes, import, HTML entities, dedup, failure, drafts, search, archive, trash, undo, export cancel and save, selection, explicit open, 100 records, malformed exports, folder matching, URL selection, paged preview and retry',
  );
}
(async () => {
  const root = mkdtempSync(path.join(tmpdir(), 'om-ui-'));
  try {
    for (const width of [390, 810, 1240]) await trial(width, root);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
})().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
