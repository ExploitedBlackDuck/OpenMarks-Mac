// Parse data as text. No imported HTML, Markdown or relative path is navigated.
const byteLength = (value) => encodeURIComponent(value).replace(/%../g, 'x').length;
const control = /[\x00-\x1f\x7f-\x9f]/;
function validURL(url) {
  try {
    // URL normalizes abbreviated addresses and empty ports. Check the actual
    // authority against the Rust store's rules before offering the batch.
    const match = /^https?:\/\/([^/@%?#\s\\]+)(?:[/?#]|$)/i.exec(url);
    if (!match || /[\s\\]/.test(url) || control.test(url)) return false;
    const parsed = new URL(url);
    if (!parsed.hostname || parsed.username || parsed.password) return false;
    const authority = match[1];
    const split = authority.indexOf(':', authority.lastIndexOf(']') + 1);
    if (split !== -1 && !/^\d+$/.test(authority.slice(split + 1))) return false;
    if (authority.startsWith('[')) return true; // IPv6 validated by URL.
    const host = split === -1 ? authority : authority.slice(0, split);
    const labels = host.replace(/\.$/, '').split('.');
    if (
      byteLength(host) > 254 ||
      labels.some(
        (label) =>
          !/^[\p{Alphabetic}\p{Number}_-]+$/u.test(label) ||
          /^-|-$/.test(label) ||
          byteLength(label) > 63,
      )
    )
      return false;
    if (/^\d+$/.test(labels.at(-1)))
      return labels.length === 4 && labels.every((n) => /^(0|[1-9]\d{0,2})$/.test(n) && +n <= 255);
    return true;
  } catch {
    return false;
  }
}
const baseItem = () => ({
  title: '',
  url: '',
  description: '',
  notes: '',
  collection: 'Unsorted',
  status: 'unread',
  favorite: false,
  tags: [],
});
function markdownNote(file, warnings) {
  const source = file.text.replace(/^\uFEFF/, '');
  const split = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(source);
  if (!split) throw Error('Missing Markdown header');
  const fields = Object.create(null);
  let list = false;
  function scalar(s) {
    if (s.startsWith('"') || s.startsWith('[')) return JSON.parse(s);
    if (s.startsWith("'") && s.endsWith("'")) return s.slice(1, -1).replaceAll("''", "'");
    if (/^([&*!>|{]|#)/.test(s)) throw Error('Unsupported YAML value');
    return s;
  }
  for (const line of split[1].split(/\r?\n/)) {
    if (!line.trim() || /^\s*#/.test(line)) continue;
    if (list && /^\s*-\s+/.test(line)) {
      fields.tags.push(scalar(line.replace(/^\s*-\s+/, '')));
      continue;
    }
    const pair = /^([\w.-]+):\s*(.*)$/.exec(line);
    if (!pair || Object.hasOwn(fields, pair[1])) throw Error('Unsupported or repeated YAML field');
    const [, key, value] = pair;
    list = key === 'tags' && !value;
    fields[key] = list ? [] : scalar(value.trim());
    if (
      ![
        'type',
        'id',
        'title',
        'url',
        'created',
        'last_opened',
        'description',
        'tags',
        'collection',
        'favorite',
        'status',
      ].includes(key)
    )
      warnings.push(file.name + ' • ' + key + ' stays in the original source only.');
  }
  const f = fields;
  if (f.last_opened !== undefined && typeof f.last_opened !== 'string')
    throw Error('Expected text in last_opened');
  if (f.type && f.type !== 'bookmark') throw Error('This note isn’t a bookmark');
  if (f.favorite && !['true', 'false'].includes(f.favorite))
    throw Error('Unsupported favorite value');
  if (typeof f.tags === 'string') f.tags = [f.tags];
  if (
    f.tags &&
    (!Array.isArray(f.tags) || !f.tags.every((t) => typeof t === 'string' && !t.includes(',')))
  )
    throw Error('Use a list of tags without embedded commas');
  const item = {
    ...baseItem(),
    source: file.name,
    original: file.text,
    notes: source.slice(split[0].length),
    favorite: f.favorite === 'true',
    tags: [...new Set(f.tags || [])],
    opened: f.last_opened || null,
  };
  for (const key of ['id', 'url', 'title', 'created', 'collection', 'description', 'status'])
    if (f[key] !== undefined) {
      if (typeof f[key] !== 'string') throw Error('Expected text in ' + key);
      item[key] = f[key];
    }
  for (const date of [item.created, item.opened].filter(Boolean)) {
    if (
      !/^\d{4}-\d\d-\d\d(?:T\d\d:\d\d:\d\d(?:\.\d+)?Z)?$/.test(date) ||
      !Number.isFinite(Date.parse(date)) ||
      new Date(date).toISOString().slice(0, 10) !== date.slice(0, 10)
    )
      throw Error('Invalid date');
  }
  return item;
}
function decodeHTML(value) {
  return value.replace(/&([a-z][a-z0-9]*|#\d+|#x[\da-f]+);/gi, (raw, code) => {
    if (code[0] !== '#') return Object.hasOwn(htmlNames, code) ? htmlNames[code] : raw;
    const n = code[1].toLowerCase() === 'x' ? parseInt(code.slice(2), 16) : +code.slice(1);
    if (!n || n > 0x10ffff || (n >= 0xd800 && n <= 0xdfff)) return '\uFFFD';
    return String.fromCodePoint(n);
  });
}
// Read Netscape bookmark exports as inert text. Keep the original offsets
// so source matching doesn't depend on how a browser serializes an element.
function* browserTokens(source) {
  const tag = /<(\/?)([a-z][\w:-]*)(?=[\s/>])/iy;
  const attr = /\s*([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>\x60]+)))?/y;
  const endTag = /\s*\/?>/y;
  let i = 0;
  while (i < source.length) {
    const start = source.indexOf('<', i);
    if (start !== i) yield { text: source.slice(i, start < 0 ? source.length : start) };
    if (start < 0) return;
    if (source.startsWith('<!--', start)) {
      const end = source.indexOf('-->', start + 4);
      if (end < 0) return;
      i = end + 3;
      continue;
    }
    tag.lastIndex = start;
    const match = tag.exec(source);
    if (!match) {
      yield { text: '<' };
      i = start + 1;
      continue;
    }
    const name = match[2].toLowerCase();
    const closing = !!match[1];
    const attrs = Object.create(null);
    i = tag.lastIndex;
    let invalid = false;
    while (true) {
      endTag.lastIndex = i;
      if (endTag.test(source)) {
        i = endTag.lastIndex;
        break;
      }
      attr.lastIndex = i;
      const a = attr.exec(source);
      if (!a) {
        invalid = true;
        break;
      }
      i = attr.lastIndex;
      if (name !== 'a') continue;
      const key = a[1].toLowerCase();
      if (key === 'href' && Object.hasOwn(attrs, key)) invalid = true;
      if (key === 'href' || key === 'add_date' || key === 'tags')
        attrs[key] = decodeHTML(a[2] ?? a[3] ?? a[4] ?? '');
    }
    if (!closing && ['script', 'style', 'title', 'textarea', 'template'].includes(name)) {
      const close = new RegExp('</' + name + '\\s*>', 'ig');
      close.lastIndex = i;
      if (!close.test(source)) return;
      i = close.lastIndex;
      continue;
    }
    yield { name, closing, start, end: i, attrs, invalid };
  }
}
function browserLinks(file, warnings) {
  const stack = [],
    items = [];
  let folder = '',
    pending,
    capture;
  function finish(end, closed = false) {
    if (!capture) return;
    const { name, attrs, start, invalid, parts } = capture;
    capture = undefined;
    const text = decodeHTML(parts.join('').replace(/[ \t\r\n\f]+/g, ' ')).trim();
    if (name === 'h3') folder = text.replaceAll('/', '∕');
    if (name === 'dd' && pending) pending.description = text;
    if (name !== 'a') return;
    pending = {
      ...baseItem(),
      source: file.name,
      original: file.text.slice(start, end),
      title: text,
      url: invalid ? '' : (attrs.href || '').trim(),
      collection: stack.filter(Boolean).join('/') || 'Unsorted',
      tags: [
        ...new Set(
          (attrs.tags || '')
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean),
        ),
      ],
    };
    if (/^\d{1,10}$/.test(attrs.add_date))
      pending.created = new Date(Number(attrs.add_date) * 1000).toISOString();
    items.push(pending);
    if (!closed) warnings.push(file.name + ' • Check the title of a link without an end tag.');
  }
  for (const token of browserTokens(file.text)) {
    const { name, closing, start, end } = token;
    if (token.text !== undefined) {
      if (capture) capture.parts.push(token.text);
    } else if (name === 'br' || name === 'p') {
      if (capture) capture.parts.push(' ');
    } else if (closing && capture?.name === name) {
      finish(end, true);
      if (name === 'dd') pending = undefined;
    } else if (
      name === 'dl' ||
      name === 'dt' ||
      name === 'hr' ||
      (!closing && (name === 'a' || name === 'h3' || name === 'dd'))
    ) {
      finish(start);
      if (name !== 'dd' && !(name === 'dt' && closing)) pending = undefined;
      if (name === 'dl') {
        if (closing) stack.pop();
        else stack.push(folder);
        folder = '';
      }
      if (!closing && (name === 'a' || name === 'h3' || name === 'dt')) folder = '';
      if (!closing && (name === 'a' || name === 'h3' || (name === 'dd' && pending)))
        capture = { ...token, parts: [] };
    }
  }
  finish(file.text.length);
  if (!items.length) throw Error('No supported browser links found');
  warnings.push(
    'HTML keeps links, titles, folders, comma-separated tags, supported dates and plain descriptions. Folder slashes become ∕.',
  );
  return items;
}
function planImport(files, db) {
  const items = [],
    warnings = [],
    candidates = [],
    matches = new Set(),
    matchReasons = new Map();
  let skipped = 0;
  const ids = new Set([...db.bookmarks.map((b) => b.id), ...(db.deletedIDs || [])]);
  const links = new Map();
  for (const b of db.bookmarks) {
    const location = b.trashed ? 'Trash' : b.status === 'archived' ? 'Archive' : 'Active library';
    if (!links.has(b.url)) links.set(b.url, new Set());
    links.get(b.url).add(location);
  }
  // Match occurrences in their existing folders first. Only then use spare
  // occurrences for bookmarks the user has since moved to other folders.
  const sources = new Map();
  for (const b of db.bookmarks) {
    if (!b.sourceKey) continue;
    const key = JSON.stringify(b.sourceKey);
    if (!sources.has(key)) sources.set(key, { count: 0, folders: new Map(), urls: new Set() });
    const group = sources.get(key);
    group.urls.add(b.url);
    group.count++;
    group.folders.set(b.collection, (group.folders.get(b.collection) || 0) + 1);
  }
  function skipSource(record, group) {
    // A user edit or a link parsed by an older build may have a different
    // destination. Flag it explicitly and never rewrite the stored address.
    if (group && !group.urls.has(record.url))
      warnings.push(
        (record.title || record.source) +
          ' • Saved with a different URL. Review the bookmark. Skipped ' +
          record.url,
      );
    else warnings.push(record.source + ' • Skipped an existing source or a reserved ID.');
    skipped++;
  }
  for (const file of files) {
    try {
      let records;
      if (/\.md$/i.test(file.name)) records = [markdownNote(file, warnings)];
      else if (/\.html?$/i.test(file.name)) records = browserLinks(file, warnings);
      else throw Error('Choose Markdown or browser HTML. Restore JSON separately.');
      for (const record of records) {
        const parts = record.collection.split('/');
        const id = record.id || '';
        if (
          control.test(id) ||
          /[\ud800-\udfff]/u.test(id) ||
          byteLength(id) > 256 ||
          [...Object.values(record), ...record.tags].some(
            (v) => typeof v === 'string' && (v.includes('\0') || /[\ud800-\udfff]/u.test(v)),
          )
        ) {
          warnings.push(file.name + ' • Skipped invalid text or bookmark ID.');
          skipped++;
          continue;
        }
        if (
          parts.length > 32 ||
          parts.some((p) => !p || p !== p.trim() || p === '.' || p === '..' || control.test(p)) ||
          record.tags.some((t) => !t || t !== t.trim() || control.test(t))
        ) {
          warnings.push(file.name + ' • Skipped an invalid collection or tag.');
          skipped++;
          continue;
        }
        if (!validURL(record.url) || !['unread', 'read', 'archived'].includes(record.status)) {
          warnings.push(
            (record.title || file.name) + ' • Skipped a missing or invalid URL or reading status.',
          );
          skipped++;
          continue;
        }
        const group = !id && sources.get(JSON.stringify([record.source, record.original]));
        const exact = group && group.folders.get(record.collection);
        if ((id && ids.has(id)) || exact) {
          if (exact) {
            group.count--;
            group.folders.set(record.collection, exact - 1);
          }
          skipSource(record, group);
          continue;
        }
        if (id) ids.add(id);
        candidates.push({ record, group });
      }
    } catch (err) {
      warnings.push(file.name + ' • ' + err.message);
      skipped++;
    }
  }
  for (const { record, group } of candidates) {
    if (group && group.count > 0) {
      group.count--;
      skipSource(record, group);
      continue;
    }
    if (links.has(record.url)) {
      matches.add(record);
      matchReasons.set(record, [...links.get(record.url)].join(', '));
    } else {
      links.set(record.url, new Set(['Earlier in this import']));
    }
    items.push(record);
  }
  return { items, warnings, skipped, matches, matchReasons };
}
function sampleItems() {
  return [
    [
      'Python Documentation',
      'https://docs.python.org/3/',
      'Development',
      'Official Python documentation and standard library documentation.',
      'Python,Development,Documentation',
    ],
    [
      'MDN Web Docs',
      'https://developer.mozilla.org/',
      'Development',
      'Reference for HTML, CSS, JavaScript, and web APIs.',
      'Web,Development,Reference',
    ],
    [
      'Git Documentation',
      'https://git-scm.com/doc',
      'Development',
      'Official Git reference and learning resources.',
      'Git,Open-source,Development',
    ],
    [
      'GitHub Documentation',
      'https://docs.github.com/',
      'Development',
      'Guides for repositories, collaboration, and GitHub features.',
      'GitHub,Development,Documentation',
    ],
    [
      'TypeScript Documentation',
      'https://www.typescriptlang.org/docs/',
      'Development',
      'Official TypeScript documentation and language reference.',
      'TypeScript,Development,Documentation',
    ],
    [
      'The Rust Programming Language',
      'https://doc.rust-lang.org/book/',
      'Development',
      'Official book for learning Rust.',
      'Rust,Programming,Open-source',
    ],
    [
      'SQLite Online Backup API',
      'https://sqlite.org/backup.html',
      'Development/Databases',
      'Keeping a consistent snapshot.',
      'SQLite,Reference',
    ],
    [
      'Debian Administrator’s Handbook',
      'https://debian-handbook.info/',
      'Books & Reference',
      'A guide to running Debian.',
      'Linux,Books',
    ],
    [
      'Web Content Accessibility Guidelines',
      'https://www.w3.org/TR/WCAG22/',
      'Design',
      'Guidelines for accessible web content.',
      'Accessibility,Web',
    ],
    [
      'Library of Congress',
      'https://www.loc.gov/',
      'Culture & Museums',
      'Browse digital collections.',
      'History,Research',
    ],
    [
      'National Science Foundation',
      'https://www.nsf.gov/',
      'Science & Research',
      'Research areas and opportunities.',
      'Science',
    ],
    [
      'OpenStreetMap',
      'https://www.openstreetmap.org/',
      'Productivity & Tools',
      'Community maps.',
      'Maps,Open-source',
    ],
  ].map(([title, url, collection, description, tags], i) => ({
    ...baseItem(),
    title,
    url,
    collection,
    description,
    tags: tags.split(','),
    id: 'sample-' + i,
    created: new Date(Date.now() - i * 86400000).toISOString(),
    favorite: i % 5 === 1,
    status: i % 4 ? 'unread' : 'read',
    notes: i === 5 ? 'Revisit ownership and borrowing.' : '',
  }));
}
