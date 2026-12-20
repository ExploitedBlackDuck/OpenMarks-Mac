// Every output starts from explicit IDs and ends in a field allowlist.
const compareText = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
function sortedLinks(rows) {
  return [...rows].sort(
    (a, b) =>
      compareText(a.collection, b.collection) ||
      compareText(a.title, b.title) ||
      compareText(a.url, b.url) ||
      compareText(a.id, b.id),
  );
}
function profileRows(library, profile, showExcluded = false) {
  const ids = new Set(profile.folders);
  const paths = new Set(library.folders.filter((f) => ids.has(f.id)).map((f) => f.path));
  const skip = new Set(profile.skip);
  return sortedLinks(
    library.bookmarks.filter(
      (b) =>
        active(b) && paths.has(b.collection) && (showExcluded || !skip.has(b.id)) && validURL(b.url),
    ),
  );
}
const publicLinks = (rows) =>
  rows
    .filter((b) => active(b) && validURL(b.url))
    .map(({ title, url, collection }) => ({ title, url, collection }));
function linkDocument(rows, list = false) {
  const links = publicLinks(rows);
  if (!links.length) throw Error('Select at least one active link.');
  const tree = { children: new Map(), links: [] };
  for (const item of links) {
    let branch = tree;
    for (const name of item.collection.split('/')) {
      if (!branch.children.has(name)) branch.children.set(name, { children: new Map(), links: [] });
      branch = branch.children.get(name);
    }
    branch.links.push(item);
  }
  const lines = list
    ? [
        '<!doctype html><html lang="en"><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        '<meta name="referrer" content="no-referrer">',
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'\">",
        '<title>Reading list</title><style>body{max-width:44rem;margin:5% auto;padding:1rem;background:#fffcf7;color:#21302f;font:17px/1.6 system-ui}a{color:#00695c;overflow-wrap:anywhere}small{display:block;color:#52635f;overflow-wrap:anywhere}li{margin-bottom:1rem}h2{font-size:1.15rem;margin-top:2rem;overflow-wrap:anywhere}</style>',
        '<h1>Reading list</h1>',
      ]
    : [
        '<!DOCTYPE NETSCAPE-Bookmark-file-1>',
        '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
        '<TITLE>Bookmarks</TITLE>',
        '<H1>Bookmarks</H1>',
      ];
  function walk(node, path) {
    if (!list) lines.push('<DL><p>');
    if (list && node.links.length) lines.push('<h2>' + esc(path) + '</h2><ul>');
    for (const { title, url } of node.links) {
      const anchor =
        '<A HREF="' +
        esc(url) +
        '"' +
        (list ? ' rel="noreferrer noopener"' : '') +
        '>' +
        esc(title) +
        '</A>';
      lines.push(list ? '<li>' + anchor + '<small>' + esc(url) + '</small></li>' : '<DT>' + anchor);
    }
    if (list && node.links.length) lines.push('</ul>');
    for (const [name, child] of node.children) {
      if (!list) lines.push('<DT><H3>' + esc(name) + '</H3>');
      walk(child, path ? path + '/' + name : name);
    }
    if (!list) lines.push('</DL><p>');
  }
  walk(tree, '');
  if (list) lines.push('</html>');
  return lines.join('\n') + '\n';
}
function recommend(draft, candidates) {
  const scores = new Map(),
    related = [],
    used = new Set(draft.tags.map(normalize));
  const domain = validURL(draft.url) ? host(draft) : '';
  for (const b of candidates) {
    if (b.id === draft.id || !active(b)) continue;
    const reasons = [];
    let score = 0;
    if (domain && host(b) === domain) {
      score += 5;
      reasons.push(domain);
    }
    if (draft.collection !== 'Unsorted' && b.collection === draft.collection) {
      score += 2;
      reasons.push(b.collection);
    }
    const tag = b.tags.find((t) => used.has(normalize(t)));
    if (tag) {
      score += 3;
      reasons.push('#' + tag);
    }
    if (!score) continue;
    related.push({ b, score, reason: reasons.join(' · ') });
    for (const t of b.tags)
      if (!used.has(normalize(t)) && !t.includes(',')) scores.set(t, (scores.get(t) || 0) + score);
  }
  return {
    tags: [...scores.keys()]
      .sort((a, b) => scores.get(b) - scores.get(a) || compareText(a, b))
      .slice(0, 6),
    related: related.sort((a, b) => b.score - a.score || compareText(a.b.id, b.b.id)).slice(0, 4),
  };
}
const editFields = [
  'title',
  'url',
  'collection',
  'notes',
  'description',
  'tags',
  'status',
  'favorite',
  'trashed',
];
const differences = (before, after) =>
  !before
    ? ['new here']
    : editFields.filter((k) => JSON.stringify(before[k] ?? null) !== JSON.stringify(after[k] ?? null));

// Plain-text exchange contains exactly the same three fields as browser HTML.
function portableLinks(rows, format) {
  const links = publicLinks(rows);
  if (!links.length) throw Error('Select at least one active link.');
  if (format === 'csv') {
    const cell = (value) => {
      const guard = /^[\s\u0000-\u001f]*[=+\-@＝＋－＠]/u.test(value) || /^[\t\r\n]/.test(value);
      return '"' + (guard ? "'" : '') + value.replaceAll('"', '""') + '"';
    };
    return 'title,url,collection\r\n' + links.map((b) =>
      [b.title, b.url, b.collection].map(cell).join(',') + '\r\n').join('');
  }
  if (format !== 'markdown') throw Error('Unsupported link format.');
  const label = (s) => esc(s.replace(/[\r\n]+/g, ' ')).replace(/[\\[\]*_~|!#\x60]/g, '\\$&');
  let previous = null;
  const lines = ['# OpenMarks'];
  for (const b of links) {
    if (previous !== b.collection) {
      previous = b.collection;
      lines.push('', '## ' + label(previous), '');
    }
    lines.push('- [' + label(b.title) + '](<' + esc(b.url) + '>)');
  }
  return lines.join('\n') + '\n';
}
