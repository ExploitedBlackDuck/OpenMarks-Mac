const fs = require('node:fs'),
  path = require('node:path'),
  vm = require('node:vm');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const dir = (process.argv[2] || 'target/OpenMarks.app/Contents/Resources') + '/';
const html = fs.readFileSync(dir + 'OpenMarks.html', 'utf8');
const code = html.split('<script>')[1].split('const bridge =')[0];
const ctx = vm.createContext({ URL, document: { querySelectorAll: () => [] } });
const model = fs.readFileSync('ui/sharing.js', 'utf8');
assert.ok(html.includes(model));
vm.runInContext(
  code +
    '\nconst active=b=>!b.trashed && b.status!=="archived"; const normalize=s=>s.toLowerCase(); const host=b=>new URL(b.url).hostname;\n' +
    model,
  ctx,
);
const sample = {
  collection: 'Work/研究',
  title: 'Café & <B> "x"',
  id: '1',
  url: 'https://example.org/?q=1&b=2#section',
  tags: ['Guide'],
  description: 'secret',
  status: 'read',
  notes: 'secret',
  source: 'secret.md',
};
const hidden = { ...sample, id: '2', title: 'Client', tags: ['Clients'] };
const library = {
  folders: [
    { id: 'stable', path: 'Work/研究' },
    { id: 'other', path: 'Work/研究/Client' },
  ],
  bookmarks: [
    sample,
    hidden,
    { ...hidden, id: '3', collection: 'Work/研究/Client' },
    { ...hidden, id: '4', trashed: 'today' },
    { ...hidden, id: '5', status: 'archived' },
    { ...sample, id: '6', title: 'Duplicate' },
  ],
};
const profile = { skip: ['2'], folders: ['stable'] };
assert.equal(ctx.profileRows(library, { folders: [], skip: [] }).length, 0);
const links = ctx.profileRows(library, profile);
const csv = ctx.portableLinks(links,'csv'), markdown = ctx.portableLinks(links,'markdown');
assert.match(csv, /"Café & <B> ""x""","https:\/\/example.org\/\?q=1&b=2#section","Work\/研究"/);
assert.equal(csv.split('\r\n').length,4);
assert.match(markdown, /## Work\/研究/);
assert.match(markdown, /&amp;b=2#section/);
assert.doesNotMatch(csv + markdown,/secret|Client|Guide/);
assert.match(ctx.portableLinks([{...sample,title:' =1+2'}],'csv'), /"' =1\+2"/);
assert.match(ctx.portableLinks([{...sample,title:'[a]'}],'markdown'), /\\\[a\\\]/);
assert.throws(()=>ctx.portableLinks([], 'csv'));
console.log('PASS reviewed CSV and Markdown exports, formula prefix, query, exclusions and duplicates');
assert.equal(links.length, 2);
for (const list of [true, false]) {
  const file = ctx.linkDocument(links, list);
  assert.doesNotMatch(file, /secret|Client|\.md|<B>|<script/);
  assert.equal(
    file,
    ctx.linkDocument(
      ctx.profileRows({ ...library, bookmarks: [...library.bookmarks].reverse() }, profile),
      list,
    ),
  );
  if (!list) {
    const plan = ctx.planImport([{ name: 'bookmarks.html', text: file }], { bookmarks: [] });
    assert.equal(plan.items.length, 2);
    for (const item of plan.items) {
      assert.equal(item.collection, sample.collection);
      assert.equal(item.url, sample.url);
    }
    assert.equal(plan.items[0].title, sample.title);
  }
}
const hints = ctx.recommend({ ...sample, id: 'new', tags: [] }, links);
assert.equal(hints.tags.join(','), 'Guide');
assert.equal(hints.related.length, 2);
assert.throws(() => ctx.linkDocument([{ ...sample, url: 'javascript:alert(1)' }]));
library.folders[0].path = 'Moved';
const previousPath = sample.collection;
for (const row of library.bookmarks) if (row.collection === previousPath) row.collection = 'Moved';
assert.equal(ctx.profileRows(library, profile).length, 2);
console.log(
  'PASS selected HTML round trip, separate IDs, Unicode and escaping, reading list privacy, suggestions, moved folder and exclusions',
);

const folderCode = fs.readFileSync(dir + 'Extensions/Chromium/folder.js', 'utf8');
vm.runInContext(folderCode, ctx);
async function browser() {
  let state = {},
    serial = 0;
  const nodes = new Map();
  const api = {
    storage: {
      local: {
        get: async () => state,
        set: async (x) => {
          state = x;
        },
      },
    },
    bookmarks: {
      create: async (b) => {
        const row = { ...b, id: String(++serial), children: [] };
        nodes.set(row.id, row);
        if (b.parentId) nodes.get(b.parentId).children.push(row);
        return row;
      },
      update: async (id, props) => Object.assign(nodes.get(id), props),
      getSubTree: async (id) => [structuredClone(nodes.get(id))],
    },
  };
  const batch = { name: 'Study', links: vm.runInContext('publicLinks', ctx)(links) };
  const plan = await ctx.reviewFolder(api, batch);
  assert.equal(plan.added.length, 2);
  await ctx.updateFolder(api, plan);
  const old = state.managed[0].id;
  const update = { ...batch, links: [batch.links[0]] };
  const preview = await ctx.reviewFolder(api, update);
  assert.equal(preview.left.length, 1);
  await api.bookmarks.create({ parentId: old, url: 'https://new.example', title: 'local' });
  await assert.rejects(ctx.updateFolder(api, preview));
  await ctx.updateFolder(api, await ctx.reviewFolder(api, update));
  assert.equal(ctx.flatten(nodes.get(old)).length, 3);
  assert.equal(ctx.flatten(nodes.get(state.managed[0].id)).length, 1);
  assert.equal((await ctx.reviewFolder(api, update)).added.length, 0);
  await assert.rejects(ctx.reviewFolder(api, { ...batch, links: [] }));
  console.log(
    'PASS simulated browser folder diffs, concurrent user edit, previous links retained and empty input rejected',
  );
}
function host() {
  const root = fs.mkdtempSync(path.join(require('os').tmpdir(), 'openmarks-native-'));
  try {
    function send(data) {
      const json = Buffer.from(JSON.stringify(data)),
        n = Buffer.alloc(4);
      n.writeUInt32LE(json.length);
      const answer = execFileSync(process.argv[3] || 'target/test-browser-host', [root], {
        input: Buffer.concat([n, json]),
      });
      assert.equal(answer.readUInt32LE(0), answer.length - 4);
      return JSON.parse(answer.subarray(4));
    }
    const target = send({ op: 'register' }).target;
    assert.match(target, /^[A-F0-9-]{36}$/);
    assert.ok(send({ op: 'profile', target }).error);
    assert.ok(
      send({
        op: 'capture',
        links: [{ url: 'file:///tmp/', title: 'unsafe' }],
        session: false,
        name: 'test',
      }).error,
    );
    const marker = 'PRIVATE_CAPTURE_FIXTURE';
    const annotated = links.map(link=>({...link, collection:marker, notes:marker, description:marker,
      tags:[marker], source:marker, privateData:{text:marker}}));
    const reply = send({op:'capture',links:annotated,session:true,name:'Study',privateData:marker});
    assert.deepEqual(reply,{queued:true});
    const inbox = path.join(root, 'Inbox');
    const captured = JSON.parse(fs.readFileSync(path.join(inbox, fs.readdirSync(inbox)[0])));
    assert.equal(captured.links.length, 2);
    assert.notEqual(captured.links[0].id, links[0].id);
    assert.deepEqual(Object.keys(captured).sort(),['links','name','session']);
    assert.ok(!JSON.stringify(captured).includes(marker));
    captured.links.forEach((link,index)=>{
      assert.deepEqual(Object.keys(link).sort(),['id','title','url']);
      assert.equal(link.title,links[index].title);
      assert.equal(link.url,links[index].url);
    });
    console.log('PASS browser capture excludes private annotations from inbox and response');
    console.log(
      'PASS native message framing and private inbox, hostile URL refused, capture metadata stripped',
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}
host();
browser().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
