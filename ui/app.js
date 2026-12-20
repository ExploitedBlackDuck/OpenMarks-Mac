let demoMode = false;
const bridge = (message) => window.webkit.messageHandlers.openmarks.postMessage(message);
let profiles = [],
  suggestionScope = -1;
const scopes = [
  ['all', 'All bookmarks', 'all'],
  ['favorites', 'Favorites', 'star'],
  ['unread', 'Unread', 'unread'],
  ['recent', 'Recently added', 'clock'],
  ['opened', 'Recently opened', 'clock'],
  ['archive', 'Archive', 'archive'],
  ['trash', 'Trash', 'trash'],
];
const hosts = new WeakMap();
const host = (b) => {
  try {
    if (!hosts.has(b)) hosts.set(b, new URL(b.url).hostname);
    return hosts.get(b);
  } catch {
    return 'Invalid address';
  }
};
const active = (b) => !b.trashed && b.status !== 'archived';
const normalize = (s) => s.normalize('NFC').toLowerCase();
let db = { library: '', bookmarks: [], collections: [], revision: 0 },
  recovery = {},
  scope = 'all',
  found = [],
  editing,
  draft,
  selecting = false,
  busy = false,
  focusBefore,
  timer,
  importing,
  ready = false;
const picked = new Set(),
  media = window.matchMedia('(max-width:760px)');
const narrow = () => media.matches;
function notify(text, undo) {
  const box = $('toast');
  clearTimeout(timer);
  box.hidden = false;
  box.textContent = text;
  if (undo) {
    const b = document.createElement('button');
    b.textContent = 'Undo';
    b.onclick = () => {
      box.hidden = true;
      return undo();
    };
    box.append(b);
  }
  timer = setTimeout(() => (box.hidden = true), undo ? 12000 : 4500);
}
function storage() {
  const { folder, verified, last } = recovery;
  const current = folder && verified === db.revision;
  const lag = Number.isInteger(last) && last < db.revision ? db.revision - last : 0;
  const summary = !folder
    ? 'Local only'
    : current
      ? 'Copy verified'
      : lag
        ? 'Copy ' + lag + ' change' + (lag > 1 ? 's' : '') + ' behind'
        : 'Copy unverified';
  $('status').textContent = 'Saved here · ' + db.revision + ' · ' + summary;
  $('storage').classList.toggle('lag', !!folder && !current);
  $('revision').textContent = 'Saved here at revision ' + db.revision + '. ' + summary + '.';
  $('location').textContent =
    folder ||
    (encrypted
      ? 'Choose a folder for separate encrypted copies.'
      : 'Choose a folder to keep a separate, readable SQLite copy.');
  const pending = [];
  if (folder && !current) {
    for (const b of db.bookmarks) {
      if (b.revision > (last ?? -1)) pending.push(b.title);
      if (pending.length === 4) break;
    }
  }
  $('pending').textContent =
    folder && !current
      ? (recovery.error || 'Check the folder and retry.') +
        (pending.length ? ' Pending bookmarks include ' + pending.join(', ') + '.' : '')
      : '';
  $('retry').hidden = $('stop').hidden = !folder;
  $('notice').hidden = !folder || current;
  $('notice').textContent = '';
  if (!$('notice').hidden) {
    $('notice').textContent = 'Saved on this device. ' + summary + '. ';
    const action = document.createElement('button');
    action.textContent = 'Review recovery';
    action.onclick = showSettings;
    $('notice').append(action);
  }
}
// Only combine consecutive revisions from one library. New rows arrive in
// full. Flag changes intentionally omit unchanged fields such as notes.
function mergeChanges(current, changes) {
  const invalid = () => {
    throw Error('The library changed. Reopen OpenMarks to refresh it.');
  };
  if (changes.library !== current.library || changes.revision !== current.revision + 1) invalid();
  const updated = new Map();
  for (const b of changes.bookmarks) {
    if (b.revision !== changes.revision || updated.has(b.id)) invalid();
    updated.set(b.id, b);
  }
  if (!updated.size) invalid();
  const bookmarks = current.bookmarks.map((b) => {
    const row = updated.get(b.id);
    if (!row) return b;
    updated.delete(b.id);
    return { ...b, ...row };
  });
  for (const row of updated.values()) {
    if (typeof row.notes !== 'string' || !Array.isArray(row.tags)) invalid();
    bookmarks.push(row);
  }
  return { ...current, ...changes, bookmarks };
}
function accept(result) {
  if (result.demo) {
    demoMode = true;
    document.body.classList.add('demo');
    $('demoBar').hidden = false;
  }
  if (result.encrypted !== undefined) encrypted = result.encrypted;
  if (result.automatic !== undefined) autoSync = result.automatic;
  if (result.retention !== undefined) retention = result.retention;
  if (result.searches) savedQueries = result.searches;
  $('copyPrivacy').textContent = encrypted
    ? 'New copies are encrypted. Keep your passphrase safe. Older plaintext files may still exist.'
    : 'Copies are unencrypted. Anyone with access can read notes, sources, attachments and Trash.';
  $('safety').textContent = encrypted ? 'Encrypted · Manage protection' : 'Encryption and retention';
  if (result.identity) {
    if (result.identity.library !== db.library || result.identity.revision !== db.revision)
      throw Error('The library changed. Reopen OpenMarks to refresh it.');
  } else db = result.changes ? mergeChanges(db, result.changes) : result.state;
  recovery = result.copy || {};
  ready = true;
  $('rescue').hidden = true;
  $('layout').hidden = $('header').hidden = false;
  if (result.profiles) profiles = result.profiles;
  if (result.preferences) {
    for (const key of ['view', 'order'])
      if (result.preferences[key]) $(key).value = result.preferences[key];
    $('theme').value = result.preferences.theme === 'violet' ? 'violet' : 'teal';
    document.body.classList.toggle('violet', $('theme').value === 'violet');
    scope = result.preferences.scope || 'all';
    document.body.classList.toggle('collapsed', !!result.preferences.collapsed);
  }
  storage();
  if (result.warning) {
    $('notice').hidden = false;
    $('notice').append(' ' + result.warning);
  }
  if (!result.identity) draw();
}
function remember() {
  if (!ready) return;
  bridge({
    op: 'preferences',
    theme: $('theme').value,
    view: $('view').value,
    order: $('order').value,
    scope,
    collapsed: document.body.classList.contains('collapsed'),
  }).catch(() => notify('Couldn’t save view preferences.'));
}
function report(err) {
  const message = err.message || String(err);
  if ($('editor').open) $('editMessage').textContent = message + ' Your draft is still here.';
  else if ($('preview').open) $('importError').textContent = message;
  else if (!$('rescue').hidden) $('rescueError').textContent = message;
  else if ($('settings').open) $('pending').textContent = message;
  else notify(message);
}
// Remember positions only. Never copy the field value into a focus snapshot.
function rememberEditorFocus(container) {
  const field = document.activeElement;
  if (!field || !container.contains(field)) return null;
  const start = field.selectionStart, end = field.selectionEnd, direction = field.selectionDirection;
  return () => {
    if (!field.isConnected || !container.contains(field) || field.disabled ||
        field.closest('[hidden], [inert]')) return;
    const current = document.activeElement;
    if (current && current !== field && current !== container && container.contains(current)) return;
    field.focus({ preventScroll: true });
    if (Number.isInteger(start) && Number.isInteger(end) && typeof field.setSelectionRange === 'function')
      field.setSelectionRange(start, end, direction || 'none');
  };
}
async function change(request, after) {
  if (busy || (!ready && request.op !== 'restorePrepared')) return;
  busy = true;
  if (request.op === 'restorePrepared') $('commitImport').textContent = 'Restoring…';
  if ($('preview').open) $('skipMatches').disabled = $('cancelImport').disabled = true;
  const lock = $('editor').open && request.op === 'save';
  const restoreFocus = lock && rememberEditorFocus($('form'));
  if (lock) $('form').inert = true;
  $('save').disabled = true;
  $('commitImport').disabled = true;
  try {
    const result = await bridge({ library: db.library, revision: db.revision, ...request });
    if (result) {
      accept(result);
      after?.();
    }
  } catch (err) {
    report(err);
  } finally {
    if (lock) $('form').inert = false;
    busy = false;
    $('save').disabled = false;
    if (lock && $('editor').open) restoreFocus?.();
    if (request.op === 'restorePrepared') $('commitImport').textContent = 'Restore';
    $('skipMatches').disabled = $('cancelImport').disabled = false;
    $('commitImport').disabled = false;
  }
}
function matches(b, key) {
  if (key === 'trash') return !!b.trashed;
  if (key === 'archive') return !b.trashed && b.status === 'archived';
  if (!active(b)) return false;
  if (key === 'all') return true;
  if (key === 'favorites') return b.favorite;
  if (key === 'unread') return b.status === 'unread';
  if (key === 'recent') return Date.parse(b.created) >= Date.now() - 7 * 86400000;
  if (key === 'opened') return !!b.opened;
  if (key.startsWith('c:'))
    return b.collection === key.slice(2) || b.collection.startsWith(key.slice(2) + '/');
  return key.startsWith('t:') && b.tags.includes(key.slice(2));
}
$('navFilter').oninput = () => navigation();
function navigation() {
  const counts = new Map();
  const count = (key) => counts.set(key, (counts.get(key) || 0) + 1);
  for (const b of db.bookmarks) {
    for (const [key] of scopes) if (matches(b, key)) count(key);
    if (!active(b)) continue;
    for (const tag of b.tags) count('t:' + tag);
    let path = '';
    for (const name of b.collection.split('/')) {
      path = path ? path + '/' + name : name;
      count('c:' + path);
    }
  }
  const nav = $('nav'),
    y = nav.scrollTop;
  const tags = [...new Set(db.bookmarks.filter(active).flatMap((b) => b.tags))].sort();
  const folders = db.collections.map((c) => ['c:' + c, c, 'folder']);
  const groups = [...scopes, ...folders, ...tags.map((t) => ['t:' + t, t, ''])];
  const current = groups.find((g) => g[0] === scope) || groups[0];
  scope = current[0];
  function button([key, label, symbol]) {
    const n = counts.get(key) || 0;
    const child = key.startsWith('c:') && label.includes('/');
    const caption = child ? label.split('/').at(-1) : label;
    return (
      '<button data-scope="' +
      esc(key) +
      '"' +
      (child
        ? ' class="child" aria-label="' + esc(label + ' ' + n) + '" title="' + esc(label) + '"'
        : '') +
      (key === scope ? ' aria-current="page"' : '') +
      '>' +
      (symbol ? icon(symbol) : '#') +
      '<span>' +
      esc(caption) +
      '</span><small>' +
      n +
      '</small></button>'
    );
  }
  const filter = normalize($('navFilter').value.trim());
  const visible = (text) => !filter || normalize(text).includes(filter);
  function group(id, label, links) {
    const filtered = links.filter(([, name]) => visible(name));
    if (filter && !filtered.length) return '';
    const isOpen = $(id) ? $(id).hasAttribute('open') : true;
    return (
      '<details id="' +
      id +
      '" ' +
      (filter || isOpen ? 'open' : '') +
      '><summary>' +
      label +
      '</summary>' +
      filtered.map(button).join('') +
      '</details>'
    );
  }
  const smart = savedQueries.map((q,i) => {
    const key = 's:' + i;
    if (visible(q.name)) {
      const check = compileSearch(q.query, db);
      counts.set(key, db.bookmarks.filter((b) => matches(b,q.scope) && check(b)).length);
    }
    return [key, q.name, 'search'];
  });
  nav.innerHTML =
    '<h2>Library</h2>' +
    button(scopes[0]) +
    '<h2>Smart collections</h2>' +
    scopes.slice(1).map(button).join('') +
    (smart.length ? group('smartNav','Saved searches',smart) : '') +
    group('collectionsNav', 'Collections', folders) +
    group('tagsNav', 'Tags', groups.slice(scopes.length + folders.length));
  if (filter && !nav.querySelector('details')) nav.insertAdjacentHTML('beforeend', '<p role="status">No matching collections, tags or searches</p>');
  nav.scrollTop = filter ? 0 : y;
  $('chips').innerHTML = scopes
    .slice(0, 4)
    .map(
      ([key, label]) =>
        '<button data-scope="' + key + '" aria-pressed="' + (scope === key) + '">' + label + '</button>',
    )
    .join('');
  $('total').textContent = db.bookmarks.filter((b) => !b.trashed).length + ' saved';
  return current[1];
}
const dateLabel = new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric' });
function row(b, index) {
  // Use a stable local color per site, even after sorting or renaming a bookmark.
  const color = [...host(b)].reduce(
    (h, c) => Math.imul(h ^ c.codePointAt(0), 16777619) >>> 0,
    2166136261,
  );
  const [paint, tint] = palettes[color % palettes.length];
  const date = new Date(b.created.length === 10 ? b.created + 'T12:00:00' : b.created);
  const label = Number.isFinite(date.valueOf()) ? dateLabel.format(date) : '';
  const unread = b.status === 'unread',
    title = esc(b.title);
  const preview =
    '<span class="words"><span class="name">' +
    title +
    (unread ? '<span class="unread"></span>' : '') +
    '</span>' +
    '<span class="meta">' +
    esc(host(b)) +
    '<span class="crumb">' +
    esc(b.collection) +
    '</span></span>' +
    '<span class="description">' +
    esc(b.description) +
    '</span><span class="tags">' +
    b.tags.map((t) => '<span class="tag">' + esc(t) + '</span>').join('') +
    '</span></span>';
  const actions = b.trashed
    ? '<button class="restore" data-action="restore" aria-label="Restore ' + title + '">Restore</button>'
    : '<button class="star" data-action="favorite" aria-label="Favorite ' +
      title +
      '" aria-pressed="' +
      b.favorite +
      '">' +
      icon('star') +
      '</button>' +
      '<button data-action="details" aria-label="Edit ' +
      title +
      '">' +
      icon('more') +
      '</button>';
  const selected = selecting ? ' aria-pressed="' + picked.has(b.id) + '"' : '';
  const symbol = selecting
    ? picked.has(b.id)
      ? '✓'
      : '○'
    : esc([...b.title].slice(0, 2).join('').toUpperCase());
  return (
    '<div class="row" draggable="' +
    !b.trashed +
    '" data-index="' +
    index +
    '"><button class="book" data-action="book"' +
    selected +
    ' aria-label="' +
    (selecting ? 'Select ' : b.trashed ? 'View trashed bookmark ' : 'Details for ') +
    title +
    (unread ? ', unread' : '') +
    '">' +
    '<span class="tile" style="--paint:' +
    paint +
    ';--bg:' +
    tint +
    '">' +
    (selecting ? symbol : siteTile(b, symbol)) +
    '</span>' +
    preview +
    '<span class="folder">' +
    esc(b.collection) +
    '</span><time>' +
    label +
    '</time></button>' +
    (selecting ? '' : '<div class="actions">' + actions + '</div>') +
    '</div>'
  );
}
let heading = '';
const pageSize = 100;
let pageStart = 0;
const onPage = () => found.slice(pageStart, pageStart + pageSize);
const pageBars = [...document.querySelectorAll('.resultPages')];
for (const bar of pageBars) {
  bar.innerHTML = '<button>Previous</button><span></span><button>Next</button>';
  if (bar === pageBars[0]) bar.querySelector('span').setAttribute('role', 'status');
  bar.firstElementChild.onclick = () => turnPage(-1);
  bar.lastElementChild.onclick = () => turnPage(1);
}
function turnPage(direction) {
  const start = pageStart + direction * pageSize;
  if (start < 0 || start >= found.length || busy) return;
  pageStart = start;
  renderRows();
  focusRow(found[pageStart].id);
  window.scrollTo(0, 0);
}
function renderRows() {
  pageStart = Math.max(0, Math.min(pageStart, Math.floor((found.length - 1) / pageSize) * pageSize));
  const rows = onPage();
  // Never leave a hidden selection armed after filtering or changing pages.
  if (picked.size) {
    const visible = new Set(rows.map((b) => b.id));
    for (const id of picked) if (!visible.has(id)) picked.delete(id);
  }
  const paged = found.length > pageSize;
  const range = pageStart + 1 + '–' + (pageStart + rows.length) + ' of ' + found.length;
  for (const bar of pageBars) {
    bar.hidden = !paged;
    bar.firstElementChild.disabled = !pageStart;
    bar.lastElementChild.disabled = pageStart + rows.length >= found.length;
    bar.querySelector('span').textContent = paged ? range : '';
  }
  $('summary').textContent = paged ? heading : heading + ' · ' + found.length;
  $('list').className = $('view').value;
  $('list').innerHTML = rows.map((b, i) => row(b, pageStart + i)).join('');
  $('bulk').hidden = !selecting;
  $('select').textContent = selecting ? 'Done' : 'Select';
  $('select').setAttribute('aria-pressed', String(selecting));
  $('allVisible').textContent = paged ? 'Select this page' : 'Select all visible';
  $('allVisible').disabled = !rows.length;
  $('picked').textContent = picked.size + ' selected';
  $('editBatch').disabled = !picked.size;
  $('editBatch').textContent = scope === 'trash' ? 'Delete permanently' : 'Edit selected';
  $('move').disabled = !picked.size;
  $('move').textContent = scope === 'trash' ? 'Restore' : 'Move to Trash';
}
function draw(updateNavigation = true) {
  if (updateNavigation) heading = navigation();
  const q = [$('q').value.trim()];
  const matchQuery = compileSearch(q[0], db);
  found = db.bookmarks.filter((b) => matches(b, scope) && matchQuery(b));
  const sort = $('order').value;
  found.sort((a, b) => {
    if (sort === 'title') return a.title.localeCompare(b.title);
    if (sort === 'host') return host(a).localeCompare(host(b));
    if (sort === 'opened')
      return (
        (b.opened ? Date.parse(b.opened) : -Infinity) - (a.opened ? Date.parse(a.opened) : -Infinity)
      );
    // Editing a flag mustn't promote a bookmark with the same creation date.
    return Date.parse(b.created) - Date.parse(a.created);
  });
  renderRows();
  $('empty').hidden = !!found.length;
  const first = !db.bookmarks.length && !q[0] && scope === 'all';
  $('emptyTitle').textContent = first
    ? 'Save your first bookmark'
    : q[0]
      ? 'No matching bookmarks'
      : 'Nothing here yet';
  $('emptyText').textContent = first
    ? 'Start with a link, import a file, or explore the demo.'
    : q[0]
      ? 'Try different words or broaden the search.'
      : 'Choose a different collection or add a bookmark.';
  if (first && demoMode) $('emptyText').textContent = 'Add a bookmark or reopen the demo to start over.';
  $('demoIntro').hidden = !first || demoMode;
  $('loadFile').hidden = $('sample').hidden = !first || demoMode;
  $('restoreFolder').hidden = !first || db.revision !== 0;
  $('reset').hidden = first;
  $('reset').textContent = scope === 'all' ? 'Clear search' : 'Search all bookmarks';
  $('start').hidden = !first && !!q[0];
}
function drawer(on) {
  $('q').placeholder = narrow() ? 'Search bookmarks…' : 'Search bookmarks, collections, tags, or notes…';
  document.body.classList.toggle('drawer', on);
  $('toast').inert = on;
  $('main').inert = $('header').inert = on;
  $('shade').hidden = !on;
  $('sidebarToggle').setAttribute(
    'aria-expanded',
    String(narrow() ? on : !document.body.classList.contains('collapsed')),
  );
  if (on) $('closeSide').focus();
  else if (narrow()) $('sidebarToggle').focus();
}
function navigate(next) {
  pageStart = 0;
  scope = next;
  drawer(false);
  draw();
  remember();
  window.scrollTo(0, 0);
  if (!narrow()) $('nav').querySelector('[aria-current]')?.focus({ preventScroll: true });
}
$('nav').onclick = $('chips').onclick = (e) => {
  const btn = e.target.closest('[data-scope]');
  if (!btn) return;
  if (btn.dataset.scope.startsWith('s:')) return runSmart(savedQueries[Number(btn.dataset.scope.slice(2))]);
  if (btn.dataset.scope === 'opened') $('order').value = 'opened';
  navigate(btn.dataset.scope);
};
$('sidebarToggle').onclick = () => {
  if (narrow()) drawer(true);
  else {
    document.body.classList.toggle('collapsed');
    drawer(false);
    remember();
  }
};
$('shade').onclick = $('closeSide').onclick = () => drawer(false);
media.addEventListener('change', () => {
  if (!ready) return;
  drawer(false);
  draw();
});
$('q').oninput = () => {
  pageStart = 0;
  draw(false);
};
$('order').onchange = () => {
  pageStart = 0;
  draw(false);
  remember();
};
$('view').onchange = () => {
  renderRows();
  remember();
};
$('reset').onclick = () => {
  if (scope === 'all') $('q').value = '';
  navigate('all');
  $('q').focus();
};
$('select').onclick = () => {
  selecting = !selecting;
  picked.clear();
  renderRows();
};
$('allVisible').onclick = () => {
  onPage().forEach((b) => picked.add(b.id));
  renderRows();
};
function focusRow(id, action = 'book') {
  const i = found.findIndex((b) => b.id === id);
  if (i >= 0 && (i < pageStart || i >= pageStart + pageSize)) {
    pageStart = Math.floor(i / pageSize) * pageSize;
    renderRows();
  }
  const target = $('list').querySelector('[data-index="' + i + '"] [data-action="' + action + '"]');
  (target || $('q')).focus();
}
async function move(ids, restore = false) {
  const op = restore ? 'restore' : 'trash';
  return change({ op, ids }, () => {
    if ($('editor').open) $('editor').close();
    selecting = false;
    picked.clear();
    draw();
    $('q').focus({ preventScroll: true });
    notify(restore ? 'Restored' : 'Moved to Trash', () => move(ids, !restore));
  });
}
$('move').onclick = () => {
  const ids = onPage()
    .filter((b) => picked.has(b.id))
    .map((b) => b.id);
  if (selecting && ids.length) return move(ids, scope === 'trash');
};
$('list').onclick = (e) => {
  const btn = e.target.closest('[data-action]');
  if (!btn || busy) return;
  const item = found[Number(btn.closest('.row').dataset.index)];
  const action = btn.dataset.action;
  if (selecting) {
    if (picked.has(item.id)) picked.delete(item.id);
    else picked.add(item.id);
    renderRows();
    focusRow(item.id);
    return;
  }
  if (action === 'restore') return move([item.id], true);
  if (action === 'favorite')
    return change({ op: 'favorite', ids: [item.id] }, () => focusRow(item.id, 'favorite'));
  edit(item);
};
function readDraft() {
  // Keep the exact original line endings and tag names when other fields change.
  const text = (id) => {
    const value = $(id).value;
    const old = editing?.[id];
    return old != null && old.replace(/\r\n?/g, '\n') === value ? old : value;
  };
  return {
    id: editing?.id || '',
    url: $('url').value.replace(/^ +| +$/g, ''),
    title: $('title').value.trim(),
    description: text('description'),
    collection: $('collection').value.trim() || 'Unsorted',
    notes: text('notes'),
    tags:
      editing && $('tags').value === editing.tags.join(', ')
        ? editing.tags
        : [
            ...new Set(
              $('tags')
                .value.split(',')
                .map((t) => t.trim())
                .filter(Boolean),
            ),
          ],
    favorite: editing?.favorite ?? scope === 'favorites',
    status: $('reading').value,
  };
}
function changed() {
  return draft !== JSON.stringify(readDraft());
}
function validate() {
  const { url } = readDraft(),
    valid = validURL(url);
  refreshHints();
  const other = valid && db.bookmarks.find((b) => b.id !== editing?.id && b.url === url);
  $('duplicate').hidden = !other;
  $('dupText').textContent = other
    ? 'Already saved in ' + (other.trashed ? 'Trash' : other.collection) + ' as “' + other.title + '”.'
    : '';
  $('existing').onclick = async () => {
    if (await canLeave()) edit(other);
  };
  $('save').textContent = other && !editing ? 'Keep both' : 'Save';
  $('open').disabled = !valid || !!editing?.trashed;
  for (const id of ['copy', 'markdown', 'quote']) $(id).disabled = !valid;
  return valid;
}
function edit(b) {
  if (busy || !ready) return;
  if (!$('editor').open) focusBefore = document.activeElement;
  editing = b || null;
  const item = b || {
    ...baseItem(),
    collection: scope.startsWith('c:') ? scope.slice(2) : 'Unsorted',
    tags: scope.startsWith('t:') ? [scope.slice(2)] : [],
  };
  $('editTitle').textContent = b ? (b.trashed ? 'In Trash' : 'Bookmark details') : 'Add bookmark';
  $('folders').innerHTML = db.collections
    .map((c) => '<option value="' + esc(c) + '"></option>')
    .join('');
  for (const id of ['url', 'title', 'description', 'notes', 'collection', 'tags', 'reading']) {
    $(id).value = id === 'tags' ? item.tags.join(', ') : id === 'reading' ? item.status : item[id];
    $(id).disabled = !!item.trashed;
  }
  $('trash').hidden = !b;
  $('trash').textContent = b?.trashed ? 'Restore' : 'Move to Trash';
  $('save').hidden = !!b?.trashed;
  $('editMessage').textContent = '';
  $('filesBox').open = false;
  filePanel(b);
  draft = JSON.stringify(readDraft());
  validate();
  if (!$('editor').open) $('editor').showModal();
  $(b?.trashed ? 'trash' : b ? 'title' : 'url').focus();
}
async function canLeave() {
  if (busy) return false;
  if (!changed()) return true;
  const form = $('form');
  const restoreFocus = rememberEditorFocus(form);
  const original = JSON.stringify(readDraft());
  busy = true;
  form.inert = true;
  try {
    const approved = await bridge({ op: 'discard' });
    return approved === true && $('editor').open && original === JSON.stringify(readDraft());
  } catch (err) {
    report(err);
    return false;
  } finally {
    busy = false;
    form.inert = false;
    if ($('editor').open) restoreFocus?.();
  }
}
$('cancel').onclick = $('dismiss').onclick = async () => {
  if (await canLeave()) $('editor').close();
};
$('editor').oncancel = (e) => {
  e.preventDefault();
  $('cancel').onclick();
};
$('editor').onclose = () => {
  if (focusBefore?.isConnected) focusBefore.focus({ preventScroll: true });
  else if (editing) focusRow(editing.id, focusBefore?.dataset?.action || 'book');
  else $('add').focus();
};
$('add').onclick = $('start').onclick = () => edit();
$('url').oninput = validate;
$('trash').onclick = async () => {
  if (await canLeave()) return move([editing.id], !!editing.trashed);
};
$('form').onsubmit = (e) => {
  e.preventDefault();
  if (editing?.trashed) return;
  if (!validate()) {
    $('editMessage').textContent = 'Enter a full HTTP or HTTPS URL without a login or spaces.';
    $('url').focus();
    return;
  }
  const item = readDraft();
  return change({ op: 'save', item }, () => {
    $('editor').close();
    if (!editing) {
      selecting = false;
      picked.clear();
      $('q').value = '';
      pageStart = 0;
      const saved = db.bookmarks.find((b) => b.revision === db.revision);
      if (!saved || !matches(saved, scope)) scope = item.status === 'archived' ? 'archive' : 'all';
    }
    draw();
    remember();
    notify('Saved here');
  });
};
async function openWebsite(item) {
  if (!validURL(item.url) || item.trashed) return;
  try {
    await bridge({ op: 'open', url: item.url });
    if (item.id && item.url === db.bookmarks.find((b) => b.id === item.id)?.url)
      await change({ op: 'opened', ids: [item.id] });
  } catch (err) {
    report(err);
  }
}
$('open').onclick = () => openWebsite(readDraft());
for (const key of ['copy', 'markdown', 'quote'])
  $(key).onclick = async () => {
    const b = readDraft();
    const label = (b.title || host(b)).replace(/[\\[\]]/g, '\\$&');
    const link = '[' + label + '](<' + b.url.replaceAll('>', '%3E').replaceAll('<', '%3C') + '>)';
    const notes = $('notes'),
      passage = notes.value.slice(notes.selectionStart, notes.selectionEnd) || b.notes;
    const text =
      key === 'copy'
        ? b.url
        : key === 'markdown'
          ? link
          : passage
              .split('\n')
              .map((line) => '> ' + line)
              .join('\n') +
            '\n\n' +
            link;
    try {
      await bridge({ op: 'copy', text });
      $('editMessage').textContent = 'Copied.';
    } catch (err) {
      report(err);
    }
  };
let checkNumber = 0;
async function showSettings() {
  if (busy) return;
  drawer(false);
  storage();
  $('settings').showModal();
  $('done').focus();
  if (!recovery.folder) return;
  // Opening settings must never publish. Don't let a delayed reply undo a
  // more recent save, a folder switch, or another check.
  const before = recovery;
  const number = ++checkNumber;
  const current = () => number === checkNumber && recovery === before;
  $('revision').textContent = 'Checking the recovery copy for revision ' + db.revision + '…';
  $('pending').textContent = '';
  for (const id of ['choose', 'retry', 'stop']) $(id).disabled = true;
  try {
    const result = await bridge({ op: 'checkCopy', library: db.library, revision: db.revision });
    if (current()) accept(result);
  } catch (err) {
    if (current()) {
      recovery = { ...before, verified: undefined, error: err.message || String(err) };
      storage();
    }
  } finally {
    if (number === checkNumber) for (const id of ['choose', 'retry', 'stop']) $(id).disabled = false;
  }
}
$('storage').onclick = showSettings;
$('theme').onchange = () => {
  document.body.classList.toggle('violet', $('theme').value === 'violet');
  remember();
};
$('done').onclick = () => $('settings').close();
for (const op of ['choose', 'retry', 'stop']) $(op).onclick = () => change({ op });
const previewPageSize = 50;
// Reveal directional formatting in untrusted previews without changing stored text.
function previewText(value) {
  return String(value).replace(/[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/gu,
    c => '[U+' + c.codePointAt(0).toString(16).toUpperCase().padStart(4, '0') + ']');
}
function showPreviewPage(page) {
  const { warnings, items, matches } = importing;
  const start = previewPageSize * page;
  const total = warnings.length + items.length;
  const stop = Math.min(start + previewPageSize, total);
  const details = $('details');
  details.textContent = '';
  for (let i = start; i < stop; i++) {
    const row = document.createElement('li');
    if (i < warnings.length) row.textContent = previewText(warnings[i]);
    else {
      const b = items[i - warnings.length];
      row.textContent = previewText(b.title || host(b)) + ' · ' + previewText(b.collection);
      const address = document.createElement('bdi');
      address.dir = 'ltr';
      address.textContent = previewText(b.url);
      row.append(address);
      if (matches?.has(b)) {
        const badge = document.createElement('strong');
        const reason = importing.matchReasons?.get(b);
        badge.textContent = reason ? 'Matching URL · ' + reason : 'Matching URL';
        row.append(badge);
      }
    }
    details.append(row);
  }
  details.scrollTop = 0;
  importing.page = page;
  importing.matchCursor = -1;
  $('matchPosition').textContent = '';
  $('pages').hidden = total <= previewPageSize;
  $('pageRange').textContent = total ? start + 1 + '–' + stop + ' of ' + total : '';
  const active = document.activeElement;
  $('prevPage').disabled = !page;
  $('nextPage').disabled = stop >= total;
  if ((active === $('prevPage') || active === $('nextPage')) && active.disabled)
    details.focus({ preventScroll: true });
}
$('prevPage').onclick = () => showPreviewPage(importing.page - 1);
$('nextPage').onclick = () => showPreviewPage(importing.page + 1);
$('nextMatch').onclick = () => {
  if (busy || !importing || $('matchNav').hidden) return;
  const { matchRows, matchCursor, page } = importing;
  let cursor = matchCursor + 1;
  if (matchCursor < 0) cursor = matchRows.findIndex(i => i >= page * previewPageSize);
  if (cursor < 0 || cursor >= matchRows.length) cursor = 0;
  const index = matchRows[cursor];
  showPreviewPage(Math.floor(index / previewPageSize));
  importing.matchCursor = cursor;
  const row = $('details').children[index % previewPageSize];
  row.setAttribute('aria-current', 'true');
  row.scrollIntoView?.({block:'nearest'});
  $('matchPosition').textContent = 'Match ' + (cursor + 1) + ' of ' + matchRows.length;
};
function updatePreview() {
  const plan = importing;
  plan.items = $('skipMatches').checked ? plan.all.filter((b) => !plan.matches.has(b)) : plan.all;
  plan.matchRows = [];
  if (plan.matches?.size && !$('skipMatches').checked) {
    plan.items.forEach((item,i) => {
      if (plan.matches.has(item)) plan.matchRows.push(plan.warnings.length + i);
    });
  }
  $('matchNav').hidden = !plan.matchRows.length;
  const skipped = plan.skipped + plan.all.length - plan.items.length;
  $('plan').textContent = plan.token
    ? 'Revision ' +
      plan.revision +
      ' · ' +
      plan.count +
      ' bookmark' +
      (plan.count === 1 ? '' : 's') +
      ' · ' +
      plan.trash +
      ' in Trash'
    : plan.items.length + ' to add · ' + skipped + ' skipped. Undo moves the imported batch to Trash.';
  $('importError').textContent = '';
  if (!plan.token && plan.all.length && !plan.items.length && $('skipMatches').checked) {
    $('plan').textContent = 'All URLs match. Clear “Skip matching URLs” to review them. ' +
      plan.items.length + ' to add · ' + skipped + ' skipped.';
  }
  $('commitImport').disabled = !plan.token && !plan.items.length;
  showPreviewPage(0);
}
$('skipMatches').onchange = updatePreview;
function preview(plan) {
  importing = { ...plan, all: plan.items };
  $('previewTitle').textContent = plan.token ? 'Review recovery copy' : 'Import preview';
  $('matchOption').hidden = !plan.matches?.size;
  $('skipMatches').checked = false;
  $('matchCount').textContent = String(plan.matches?.size || 0);
  $('commitImport').textContent = plan.token ? 'Restore' : 'Import';
  updatePreview();
  $('preview').showModal();
  $('cancelImport').focus();
}
$('openDemo').onclick = () => bridge({ op: 'openDemo' }).catch(report);
$('closeDemo').onclick = () => bridge({ op: 'closeDemo' }).catch(report);
$('sample').onclick = () =>
  preview({
    items: sampleItems(),
    warnings: ['These examples will be saved in your library.'],
    skipped: 0,
  });
async function chooseImport(generation = false) {
  if (busy) return;
  if (ready) drawer(false);
  $('rescueError').textContent = '';
  busy = true;
  $('checking').hidden = false;
  const surface = ready ? [$('layout'), $('header')] : [$('rescue')];
  for (const node of surface) node.inert = true;
  let selected;
  try {
    selected = await bridge({ op: generation ? 'pickRecovery' : 'pick', jsonOnly: !ready });
  } catch (err) {
    report(err);
    return;
  } finally {
    busy = false;
    $('checking').hidden = true;
    for (const node of surface) node.inert = false;
  }
  if (!selected) return;
  if (selected.token) {
    return preview({
      ...selected,
      items: [],
      warnings: [
        selected.source,
        'Library ID · ' + selected.library,
        selected.generation
          ? 'Folder checksums and library contents passed verification.'
          : 'The JSON file passed a test restore.',
        'Check the revision against your own records. Restore includes notes, attachments, Trash and deletion history.',
      ],
    });
  }
  if (selected.length) preview(planImport(selected, db));
}
$('import').onclick =
  $('loadFile').onclick =
  $('importSmall').onclick =
  $('rescueJSON').onclick =
    () => chooseImport();
$('restoreFolder').onclick = $('rescueFolder').onclick = () => chooseImport(true);
function cancelPreview() {
  if (busy) return;
  if (importing?.token) bridge({ op: 'cancelRestore', token: importing.token }).catch(report);
  importing = undefined;
  $('preview').close();
}
$('preview').oncancel = (e) => {
  e.preventDefault();
  cancelPreview();
};
$('cancelImport').onclick = cancelPreview;
$('commitImport').onclick = () => {
  const previous = new Set(db.bookmarks.map((b) => b.id));
  const msg = importing.token
    ? { op: 'restorePrepared', token: importing.token }
    : { op: 'import', items: importing.items };
  return change(msg, () => {
    $('preview').close();
    selecting = false;
    picked.clear();
    $('q').value = '';
    scope = 'all';
    pageStart = 0;
    draw();
    remember();
    const ids = db.bookmarks.filter((b) => !previous.has(b.id)).map((b) => b.id);
    importing = undefined;
    if (msg.op === 'restorePrepared') {
      notify('Library restored');
      $('q').focus();
    } else
      notify('Imported ' + ids.length + (ids.length === 1 ? ' bookmark' : ' bookmarks'), () =>
        move(ids),
      );
  });
};
$('export').onclick = $('exportSmall').onclick = async () => {
  drawer(false);
  try {
    const status = await bridge({ op: 'export' });
    if (status === 'large') {
      $('notice').hidden = false;
      $('notice').textContent =
        'JSON exported. This file exceeds the 128 MiB picker limit. Use the command-line restore or a recovery folder.';
    } else if (status) notify('JSON exported');
  } catch (err) {
    report(err);
  }
};
document.addEventListener('keydown', (e) => {
  if (!e.defaultPrevented && !e.isComposing && !e.altKey && !e.shiftKey &&
      (e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's' && $('editor').open && !$('save').hidden) {
    e.preventDefault();
    if (!e.repeat && !busy && !$('save').disabled) $('form').requestSubmit($('save'));
    return;
  }
  if ($('preview').open && e.target === $('details') && !busy && !e.altKey &&
      !e.ctrlKey && !e.metaKey && !e.shiftKey && !e.isComposing &&
      ['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) {
    if ($('pages').hidden) return;
    if (e.key === 'Home' || e.key === 'End') {
      e.preventDefault();
      const total = importing.warnings.length + importing.items.length;
      showPreviewPage(e.key === 'Home' ? 0 : Math.floor((total - 1) / previewPageSize));
      return;
    }
    const button = $(e.key === 'ArrowRight' ? 'nextPage' : 'prevPage');
    if (!button.disabled) {
      e.preventDefault();
      button.click();
    }
    return;
  }
  // Keep buttons reachable even with macOS keyboard navigation turned off.
  if (e.key === 'Tab') {
    const layer =
      document.querySelector('dialog[open]') ||
      (document.body.classList.contains('drawer') ? $('sidebar') : null);
    if (layer) {
      const controls = [
        ...layer.querySelectorAll('button, input, select, textarea, summary, #details'),
      ].filter((node) => !node.disabled && node.getClientRects().length > 0);
      if (controls.length) {
        const i = controls.indexOf(document.activeElement);
        const next =
          i < 0
            ? e.shiftKey
              ? controls.length - 1
              : 0
            : (i + (e.shiftKey ? -1 : 1) + controls.length) % controls.length;
        e.preventDefault();
        controls[next].focus();
      }
    }
  }
  if (['settings', 'preview', 'editor', 'tools'].some((id) => $(id).open)) return;
  if (!ready || busy) return;
  const key = e.key.toLowerCase(),
    cmd = e.metaKey || e.ctrlKey;
  if (cmd && ['f', 'n'].includes(key)) {
    e.preventDefault();
    drawer(false);
    if (key === 'f') $('q').focus();
    else edit();
    return;
  }
  if (key === 'escape') {
    if (document.body.classList.contains('drawer')) drawer(false);
    else if (selecting) $('select').onclick();
    else if ($('q').value) {
      $('q').value = '';
      $('q').oninput();
    }
    return;
  }
  if (e.target === $('q') && key === 'arrowdown' && found.length && !e.isComposing) {
    e.preventDefault();
    focusRow(found[pageStart].id);
    return;
  }
  const row = e.target.closest?.('.row');
  if (!row) return;
  const i = Number(row.dataset.index);
  if (['arrowdown', 'arrowup'].includes(key)) {
    e.preventDefault();
    const next = found[i + (key === 'arrowdown' ? 1 : -1)];
    if (next) {
      focusRow(next.id);
      document.activeElement?.scrollIntoView({ block: 'nearest' });
    } else if (i === 0 && key === 'arrowup') $('q').focus();
  }
  if (key === 'enter' && cmd) {
    e.preventDefault();
    openWebsite(found[i]);
  }
});
window.openMarksHasDraft = () => busy || ($('editor').open && changed());
window.openMarksQuitStatus = () => busy ? 'busy' : window.openMarksHasDraft() ? 'draft' : 'ready';
function showRecovery(missing, message) {
  ready = false;
  $('header').hidden = $('layout').hidden = true;
  $('rescue').hidden = false;
  $('rescueTitle').textContent = missing ? 'Restore your library' : 'Couldn’t open your library';
  $('rescueMessage').textContent = message;
  $('rescueError').textContent = '';
  $('recoveryChoices').hidden = !missing;
  $('retryChoice').hidden = missing;
  $(missing ? 'rescueFolder' : 'retryLoad').focus();
}
async function startApp() {
  $('retryLoad').disabled = true;
  try {
    const result = await bridge({ op: 'load' });
    if (result.locked) {
      showRecovery(
        false,
        result.missingEncrypted
          ? 'The encrypted file is missing. Choose your backup.'
          : 'Enter your passphrase to open your bookmarks.',
      );
      $('rescueTitle').textContent = 'Library locked';
      $('retryChoice').hidden = true;
      $('unlockBox').hidden = false;
      $('unlock').hidden = result.missingEncrypted;
      $('rescueEncrypted').hidden = !result.missingEncrypted;
      $(result.missingEncrypted ? 'rescueEncrypted' : 'unlock').focus();
      return;
    }
    if (result.missing) {
      showRecovery(
        true,
        'OpenMarks couldn’t find the local database.' +
          (result.revision ? ' The last known revision was ' + result.revision + '.' : ''),
      );
      return;
    }
    accept(result);
    drawer(false);
  } catch (err) {
    $('retryLoad').disabled = false;
    showRecovery(false, err.message || String(err));
  }
}
$('retryLoad').onclick = startApp;
window.readyForTests = startApp();
