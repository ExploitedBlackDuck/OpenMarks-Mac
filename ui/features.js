let encrypted = false,
  autoSync = false,
  retention = 0,
  savedQueries = [];
const searchIndexes = new WeakMap();
const normalizedText = new WeakMap();
function searchable(b) {
  if (!normalizedText.has(b))
    normalizedText.set(
      b,
      normalize(
        [
          b.title,
          b.url,
          b.description,
          b.notes,
          b.collection,
          ...b.tags,
          ...(b.files || []).flatMap((f) => [f.name, f.text || '']),
        ].join('\n'),
      ),
    );
  return normalizedText.get(b);
}
function indexedWords(library) {
  if (!searchIndexes.has(library)) {
    const index = new Map();
    for (const b of library.bookmarks) {
      for (const match of searchable(b).matchAll(/[\p{L}\p{M}\p{N}_]+/gu)) {
        const w = match[0];
        if (!index.has(w)) index.set(w, new Set());
        index.get(w).add(b.id);
      }
    }
    searchIndexes.set(library, index);
  }
  return searchIndexes.get(library);
}
function compileSearch(query, library) {
  const terms = query.match(/(?:[^\s"]+|"[^"]*"?)+/g) || [];
  function rule(raw) {
    const s = raw.replaceAll('"', '');
    const sep = s.indexOf(':');
    const value = s.slice(sep + 1);
    switch (sep === -1 || !value || raw.startsWith('"') ? '' : s.slice(0, sep)) {
      case 'title':
      case 'url':
      case 'notes': {
        const field = s.slice(0, sep);
        return (b) => normalize(b[field] || '').includes(value);
      }
      case 'collection':
        return (b) => normalize(b.collection) === value || normalize(b.collection).startsWith(value + '/');
      case 'added': {
        if (!/^[1-9][0-9]{0,4}d$/.test(value)) return () => false;
        const now = Date.now(), start = now - parseInt(value, 10) * 86400000;
        return (b) => Date.parse(b.created) >= start && Date.parse(b.created) <= now;
      }
      case 'health':
        return (b) => healthOf(b) === value;
      case 'domain':
        return (b) => normalize(host(b)) === value || normalize(host(b)).endsWith('.' + value);
      case 'tag':
        return (b) => b.tags.some((t) => normalize(t) === value);
      case 'before':
      case 'after': {
        const date = new Date(value + 'T00:00:00Z');
        if (
          !/^\d{4}-\d{2}-\d{2}$/.test(value) ||
          !Number.isFinite(date.valueOf()) ||
          date.toISOString().slice(0, 10) !== value
        )
          return () => false;
        return (b) =>
          s.startsWith('before:') ? b.created.slice(0, 10) < value : b.created.slice(0, 10) > value;
      }
      case 'is':
        if (value === 'youtube') return (b) => {
          const site = host(b).toLowerCase();
          return site === 'youtu.be' || site === 'youtube.com' || site.endsWith('.youtube.com');
        };
        if (value === 'untagged') return (b) => !b.tags.length;
        if (value === 'unsorted') return (b) => normalize(b.collection) === 'unsorted';
        if (value === 'unopened') return (b) => !b.opened;
        return (b) => (value === 'favorite' ? b.favorite : b.status === value);
      case 'has':
        if (value === 'notes') return (b) => !!b.notes?.trim();
        return (b) =>
          (b.files || []).some((f) =>
            value === 'snapshot' ? !!f.text : value === 'attachment' && !f.icon,
          );
      case 'text': {
        const words = [...value.matchAll(/[\p{L}\p{M}\p{N}_]+/gu)].map((m) =>
          indexedWords(library).get(m[0]),
        );
        return (b) => words.length > 0 && words.every((ids) => ids?.has(b.id));
      }
      default:
        return (b) => searchable(b).includes(s);
    }
  }
  const groups = [[]];
  for (const term of terms) {
    if (term === 'OR') {
      if (!groups.at(-1).length) return () => false;
      groups.push([]);
      continue;
    }
    const negative = term.startsWith('-') && term.length > 1;
    const check = rule(normalize(negative ? term.slice(1) : term));
    groups.at(-1).push(negative ? (b) => !check(b) : check);
  }
  if (terms.length && !groups.at(-1).length) return () => false;
  return (b) => groups.some((group) => group.every((check) => check(b)));
}
const showPanel = (index) =>
  task(async () => {
    drawer(false);
    if ($('settings').open) $('settings').close();
    $('tools').showModal();
    await switchTool(index);
  });
$('organize').onclick = $('savedMenu').onclick = showPanel(6);
$('safety').onclick = showPanel(5);
$('editBatch').onclick = showPanel(10);
function runSmart(q) {
  const exists = scopes.some(([key]) => key === q.scope) ||
    (q.scope.startsWith('c:') && db.collections.includes(q.scope.slice(2))) ||
    (q.scope.startsWith('t:') && db.bookmarks.some((b) => active(b) && b.tags.includes(q.scope.slice(2))));
  if (!exists) {
    const warning = 'This scope is unavailable. Edit the saved search and choose a new scope.';
    if ($('tools').open) tell(warning);
    else { drawer(false); notify(warning); }
    return;
  }
  $('q').value = q.query;
  if ($('tools').open) $('tools').close();
  navigate(q.scope);
}
function queriesPanel(index = -1) {
  const quick = index === -1 ? [
    ['Untagged', 'is:untagged'],
    ['Unsorted', 'is:unsorted'],
    ['Unread and never opened', 'is:unread is:unopened'],
    ['YouTube links', 'is:youtube'],
  ] : [];
  const current = savedQueries[index];
  const options = [...scopes.map(([id,label]) => [id,label]),
    ...db.collections.map((name)=>['c:'+name, name]),
    ...[...new Set(db.bookmarks.filter(active).flatMap((b)=>b.tags))].sort().map((tag)=>['t:'+tag, '#'+tag])];
  const initial = current?.scope || scope;
  toolBody.innerHTML =
    '<h3>Smart collections</h3><p>Saved searches update as bookmarks change. Combine terms, put <code>OR</code> between alternatives, or put a minus sign before a term to exclude it.</p>' +
    (quick.length ? '<h4>Organize active bookmarks</h4><div class="line">' +
      quick.map(([label, query], i) => {
        const check = compileSearch(query, db);
        const count = db.bookmarks.filter((b) => active(b) && check(b)).length;
        return btn('quick' + i, label + ' · ' + count);
      }).join('') + '</div>' : '') +
    '<label>Search within<select id="queryScope">' +
    (!options.some(([id])=>id===initial) ? '<option selected disabled value="">Choose a new scope</option>' : '') +
    options.map(([id,label])=>'<option value="'+esc(id)+'"'+(initial===id?' selected':'')+'>'+esc(label)+'</option>').join('') +
    '</select></label><label>Rules<input id="queryInput" maxlength="1024" placeholder="title:Rust url:docs has:notes"></label>' +
    '<div class="line" id="ruleExamples">' + ['is:unread','added:7d','-is:favorite','has:snapshot','is:unopened','has:notes','OR'].map((x,i)=>btn('rule'+i,x)).join('') +
    '</div><p id="ruleCount" role="status"></p><div class="line"><label>Name<input id="queryName" maxlength="80" placeholder="Research"></label>' +
    btn('testQuery', 'Run') + btn('saveQuery', current ? 'Update search' : 'Save search', true) +
    (current ? btn('cancelQuery','Cancel') : '') +
    '</div><div class="tray">' +
    savedQueries
      .map(
        (q, i) =>
          '<div class="line">' +
          btn('runQ' + i, esc(q.name)) +
          '<small>' +
          esc(q.query) +
          ' · ' +
          esc(q.scope) +
          '</small>' +
          btn('editQ' + i, 'Edit') + btn('removeQ' + i, 'Remove') +
          '</div>',
      )
      .join('') +
    '</div>';
  quick.forEach(([,query], i) => {
    $('quick' + i).onclick = () => runSmart({query, scope:'all'});
  });
  $('queryInput').value = current?.query || $('q').value;
  $('queryName').value = current?.name || '';
  const scopeValue = () => $('queryScope').value ?? initial;
  function previewRules() {
    const check = compileSearch($('queryInput').value, db);
    const total = db.bookmarks.filter((b) => matches(b, scopeValue()) && check(b)).length;
    $('ruleCount').textContent = total + ' matching bookmarks';
  }
  $('queryInput').oninput = $('queryScope').onchange = previewRules;
  for (const button of $('ruleExamples').querySelectorAll('button')) {
    button.onclick = () => {
      $('queryInput').value = ($('queryInput').value.trim() + ' ' + button.textContent).trim();
      previewRules();
      $('queryInput').focus();
    };
  }
  previewRules();
  if (current) $('cancelQuery').onclick = () => queriesPanel();
  async function update(searches) {
    await requestTool('saveSearches', { searches });
    savedQueries = searches;
    navigation();
    queriesPanel();
    tell('Saved searches updated.');
  }
  $('testQuery').onclick = () => runSmart({ query: $('queryInput').value, scope:scopeValue() });
  $('saveQuery').onclick = task(async () => {
    const name = $('queryName').value.trim(),
      query = $('queryInput').value.trim();
    if (!scopeValue()) throw Error('Choose a scope.');
    if (!name || !query) throw Error('Enter a name and search terms.');
    if (savedQueries.some((q,i) => i !== index && normalize(q.name) === normalize(name)))
      throw Error('Choose a different search name.');
    const next = [...savedQueries];
    next[current ? index : next.length] = { name, query, scope:scopeValue() };
    await update(next);
  });
  savedQueries.forEach((q, i) => {
    $('runQ' + i).onclick = () => runSmart(q);
    $('editQ' + i).onclick = () => queriesPanel(i);
    $('removeQ' + i).onclick = task(() => update(savedQueries.filter((item) => item !== q)));
  });
}
function securityPanel() {
  const keep = [0, 3, 5, 10, 25, 50]
    .map(
      (n) =>
        '<option value="' +
        n +
        '"' +
        (retention === n ? ' selected' : '') +
        '>' +
        (n ? 'Keep latest ' + n : 'Keep all copies') +
        '</option>',
    )
    .join('');
  toolBody.innerHTML =
    '<h3>' +
    (encrypted ? 'Encrypted library' : 'Protect this library') +
    '</h3>' +
    (encrypted
      ? '<p>New recovery copies, history and sync files are encrypted. Use a backup and the same passphrase to set up another Mac. Your passphrase can’t be reset.</p><div class="line">' +
        btn('saveBackup', 'Save encrypted backup', true) +
        btn('quitLocked', 'Lock and quit') +
        '</div>'
      : '<p>Set a passphrase to encrypt this library, new backups and new sync files. The verified copy replaces the working SQLite file. Keep your passphrase safe. It can’t be reset.</p><div class="line">' +
        btn('enableProtection', 'Set passphrase', true) +
        (!db.revision ? btn('restoreSecure', 'Restore encrypted backup') : '') +
        '</div>') +
    '<p>Existing copies, exports, browser inbox files, shared links and older sync data may still be readable. Review them separately.</p>' +
    '<hr><h3>Check an encrypted backup</h3>' +
    '<p>Choose a backup file to verify its contents and compare it with this library. Nothing will be restored.</p>' +
    btn('checkBackup', 'Check backup') +
    '<p id="backupReport" role="status" hidden></p>' +
    '<hr><label>Recovery and history copies per folder<select id="keepCopies">' +
    keep +
    '</select></label><p>After a new copy verifies, older verified copies of this library in the same format are deleted according to this limit.</p>' +
    '<p>Saving a bookmark never requests an icon. Choose Get icon in the bookmark details to contact that site.</p>' +
    btn('saveOptions', 'Save settings', true) +
    '<hr><h3>Portable settings</h3><p>Export profiles and searches as readable JSON without pairing codes. Import adds entries to this library.</p><div class="line">' +
    btn('saveProfiles', 'Export settings') +
    btn('importProfiles', 'Import settings') +
    '</div><hr><h3>Recover without OpenMarks</h3>' +
    '<p>Keep these tools outside the app. They can read a closed profile, a verified copy or a full export. The ZIP contains no library data. Keep a separate backup.</p>' +
    btn('saveRecoveryKit', 'Save recovery tools');
  $('checkBackup').onclick = task(async () => {
    const output = $('backupReport');
    output.hidden = true;
    output.textContent = '';
    const result = await requestTool('checkBackup');
    if (!result) return tell('Backup check canceled.');
    const explanations = {
      different: 'This backup belongs to another library.',
      older: 'This backup is older. Keep the newer local edits.',
      newer: 'This backup has a higher revision. Review both copies before restoring.',
      diverged: 'The revision matches, but the records differ. Keep both copies.',
      settings: 'The records match. Portable profiles or saved searches differ.',
      match: 'The records and portable settings match this library.',
    };
    const explanation = explanations[result.relation];
    if (!explanation) throw new Error('Unknown backup result.');
    output.textContent = explanation + ' Backup revision ' + result.revision + ' · Local revision ' +
      result.current + '. Bookmarks ' + result.count + ' (including ' + result.trash + ' in Trash) · Files ' +
      result.files + ' · Profiles ' + result.profiles + ' · Saved searches ' + result.searches + '.';
    output.hidden = false;
    tell('Backup verified. Nothing was restored.');
  });
  $('saveRecoveryKit').onclick = task(async () => {
    const saved = await requestTool('saveRecoveryKit');
    tell(saved ? 'Recovery tools verified. Extract the ZIP and open Recovery.md.' : 'Save canceled.');
  });
  for (const op of ['protect', 'restoreSecure']) {
    const trigger = $(op === 'protect' ? 'enableProtection' : op);
    if (trigger)
      trigger.onclick = task(async () => {
        const result = await requestTool(op);
        if (result) {
          accept(result);
          securityPanel();
          tell('Library encrypted. Save an encrypted backup now.');
        }
      });
  }
  if ($('quitLocked')) $('quitLocked').onclick = () => bridge({ op: 'lockAndQuit' }).catch(report);
  for (const op of ['saveBackup', 'saveProfiles']) {
    if ($(op))
      $(op).onclick = task(async () => tell((await requestTool(op)) ? 'File saved.' : 'Save canceled.'));
  }
  $('importProfiles').onclick = task(async () => {
    const result = await requestTool('importProfiles');
    if (result) {
      profiles = result.profiles;
      savedQueries = result.searches;
      navigation();
      tell('Settings imported.');
    }
  });
  $('saveOptions').onclick = task(async () => {
    const next = { retention: Number($('keepCopies').value), fetchIcons: false };
    await requestTool('safety', next);
    retention = next.retention;
    tell('Settings saved.');
  });
}
for (const op of ['unlock', 'restoreSecure']) {
  $(op === 'unlock' ? 'unlock' : 'rescueEncrypted').onclick = async () => {
    if (busy) return;
    busy = true;
    $('unlockBox').inert = true;
    $('rescueError').textContent = '';
    try {
      const result = await bridge({ op });
      if (result) {
        accept(result);
        $('unlockBox').hidden = true;
        drawer(false);
        $('q').focus();
      }
    } catch (e) {
      report(e);
    } finally {
      busy = false;
      $('unlockBox').inert = false;
    }
  };
}
function writable(b) {
  const { id, url, title, description, collection, notes, tags, status, favorite } = b;
  return { id, url, title, description, collection, notes, tags, status, favorite };
}
async function manage(action, fields) {
  accept(await requestTool('manage', { action, ...fields }));
}
function tagsPanel() {
  const tags = [...new Set(db.bookmarks.flatMap((b) => b.tags))].sort((a, b) => a.localeCompare(b));
  if (!tags.length) {
    toolBody.innerHTML = '<p>Add tags to your bookmarks to manage them here.</p>';
    return;
  }
  toolBody.innerHTML =
    '<h3>Manage tags</h3><p>Changes apply everywhere, including Archive and Trash. Enter an existing tag to combine both.</p><label>Tag<select id="oldTag">' +
    tags.map((t) => '<option>' + esc(t) + '</option>').join('') +
    '</select></label><label>New name<input id="newTag"></label><div class="line">' +
    btn('renameTag', 'Rename or merge', true) +
    btn('removeTag', 'Delete tag') +
    '</div>';
  async function update(after) {
    const before = $('oldTag').value;
    await manage('tag', { before, after });
    if (scope === 't:' + before) navigate(after ? 't:' + after : 'all');
    tagsPanel();
    tell(after ? 'Tag updated.' : 'Tag removed.');
  }
  $('renameTag').onclick = task(async () => {
    const name = $('newTag').value.trim();
    if (!name) throw Error('Enter the new tag name.');
    await update(name);
  });
  $('removeTag').onclick = () => {
    const name = $('oldTag').value;
    $('removeTag').textContent = 'Confirm removal of “' + name + '”';
    $('removeTag').onclick = task(() => update(''));
  };
  $('oldTag').onchange = tagsPanelReset;
  function tagsPanelReset() {
    const old = $('oldTag').value;
    tagsPanel();
    $('oldTag').value = old;
  }
}
function bulkPanel() {
  const rows = onPage().filter((b) => picked.has(b.id));
  const trash = scope === 'trash';
  if (!rows.length) {
    toolBody.textContent = 'Select bookmarks first.';
    return;
  }
  toolBody.innerHTML =
    '<h3>' +
    rows.length +
    ' selected</h3><div class="tray">' +
    rows.map((b) => '<div>' + esc(b.title) + '</div>').join('') +
    '</div>' +
    (trash
      ? '<label class="choice"><input id="approvePurge" type="checkbox">Delete these bookmarks and their files permanently from this library. Older backups can still contain them.</label>'
      : '<label>Move to collection<input id="newFolder" list="folders" placeholder="Leave unchanged"></label><div class="line"><label>Add tags<input id="addTags" placeholder="Comma separated"></label><label>Remove tags<input id="dropTags"></label></div><div class="line"><label>Reading status<select id="newStatus"><option value="">Leave unchanged</option><option value="read">Read</option><option value="unread">Unread</option><option value="archived">Archived</option></select></label><label>Favorite<select id="newFavorite"><option value="">Leave unchanged</option><option value="yes">Favorite</option><option value="no">Remove favorite</option></select></label></div>') +
    btn('applyBulk', trash ? 'Delete permanently' : 'Apply changes', true);
  if (!trash)
    $('folders').innerHTML = db.collections
      .map((name) => '<option value="' + esc(name) + '"></option>')
      .join('');
  $('applyBulk').onclick = task(async () => {
    if (trash) {
      if (!$('approvePurge').checked) throw Error('Confirm permanent deletion first.');
      await manage('purge', { ids: rows.map((b) => b.id) });
    } else {
      const parse = (id) =>
        $(id)
          .value.split(',')
          .map((s) => s.trim())
          .filter(Boolean);
      const add = parse('addTags'),
        remove = parse('dropTags'),
        folder = $('newFolder').value.trim(),
        status = $('newStatus').value,
        favorite = $('newFavorite').value;
      if (!folder && !add.length && !remove.length && !status && !favorite)
        throw Error('Choose at least one change.');
      if (add.some((t) => remove.includes(t))) throw Error('A tag can’t be added and removed together.');
      await manage('bulk', {
        items: rows.map((b) => ({
          ...writable(b),
          collection: folder || b.collection,
          status: status || b.status,
          favorite: favorite ? favorite === 'yes' : b.favorite,
          tags: [...new Set([...b.tags.filter((t) => !remove.includes(t)), ...add])],
        })),
      });
    }
    selecting = false;
    picked.clear();
    draw();
    $('tools').close();
    notify(rows.length + (trash ? ' permanently deleted.' : ' updated.'));
  });
}
function duplicatePanel() {
  const byURL = new Map();
  for (const b of db.bookmarks.filter((b) => !b.trashed)) {
    if (!byURL.has(b.url)) byURL.set(b.url, []);
    byURL.get(b.url).push(b);
  }
  const groups = [...byURL.values()].filter((g) => g.length > 1);
  if (!groups.length) {
    toolBody.innerHTML = '<p>No matching addresses outside Trash.</p>';
    return;
  }
  toolBody.innerHTML =
    '<h3>Compare matching addresses</h3><label>Group<select id="dupGroup">' +
    groups
      .map((g, i) => '<option value="' + i + '">' + g.length + ' · ' + esc(g[0].url) + '</option>')
      .join('') +
    '</select></label><div id="compareRows" class="tray tall"></div><p>Choose the title, collection and reading status to keep. Merge combines tags, notes, descriptions, favorites and files. Other records move to Trash.</p><div class="line">' +
    btn('combine', 'Merge group', true) +
    btn('keepSeparate', 'Keep separate') +
    '</div>';
  function group() {
    return groups[Number($('dupGroup').value) || 0];
  }
  function compare() {
    $('compareRows').innerHTML = group()
      .map(
        (b, i) =>
          '<label class="choice"><input type="radio" name="keeper" value="' +
          i +
          '"' +
          checked(!i) +
          '><span>' +
          linkLabel(b) +
          '<small>' +
          esc(
            [
              b.status,
              b.favorite ? 'Favorite' : '',
              b.tags.join(', '),
              b.description,
              b.notes,
              ...(b.files || []).map((f) => f.name),
            ]
              .filter(Boolean)
              .join(' · '),
          ) +
          '</small></span></label>',
      )
      .join('');
  }
  $('dupGroup').onchange = compare;
  compare();
  $('keepSeparate').onclick = () => {
    const box = $('dupGroup');
    if (box.selectedIndex + 1 < groups.length) {
      box.selectedIndex++;
      compare();
    } else $('tools').close();
  };
  $('combine').onclick = task(async () => {
    const g = group(),
      main = g[Number(toolBody.querySelector('input[name=keeper]:checked')?.value) || 0],
      others = g.filter((b) => b !== main);
    const merged = (key) =>
      [...new Set([main, ...others].map((b) => b[key]).filter(Boolean))].join('\n\n');
    const item = {
      ...writable(main),
      tags: [...new Set(g.flatMap((b) => b.tags))],
      favorite: g.some((b) => b.favorite),
      notes: merged('notes'),
      description: merged('description'),
    };
    await manage('combine', { items: [item], ids: others.map((b) => b.id) });
    duplicatePanel();
    tell('Merged. Other records are in Trash.');
  });
}
// Session-only observations, keyed to the exact address. Never request a URL on open.
const checkResults = new Map();
function healthOf(b) {
  return checkResults.get(b.url)?.kind || 'unchecked';
}
function linksPanel(filter = 'all') {
  const rows = found.filter((b) => !b.trashed);
  const counts = new Map();
  for (const b of rows) counts.set(b.url, (counts.get(b.url) || 0) + 1);
  const categories = [
    ['all', 'In scope'], ['missing', 'Missing'], ['redirect', 'Redirects'],
    ['inconclusive', 'Unclear'], ['available', 'Available'], ['unchecked', 'Unchecked'],
    ['duplicate', 'Repeated URLs'],
  ];
  const inGroup = (b, key) =>
    key === 'all' || (key === 'duplicate' ? counts.get(b.url) > 1 : healthOf(b) === key);
  const visible = rows.filter((b) => inGroup(b, filter));
  toolBody.innerHTML =
    '<h3>Bookmark health</h3><p>Current results outside Trash. Counts include each bookmark, even when addresses repeat. Checks last until you quit.</p>' +
    '<div id="healthStats">' + categories.map(([key,label]) =>
      '<button id="stat-' + key + '" aria-pressed="' + (filter === key) + '"><strong>' +
      rows.filter((b) => inGroup(b, key)).length + '</strong>' + label + '</button>').join('') +
    '</div><p>Check only trusted addresses. Each selected URL gets one HEAD request including its query. Redirects are shown without following them. A failed check can mean a site requires sign-in.</p>' +
    '<div id="checkRows"></div><div class="line">' + btn('runChecks', 'Check selected', true) +
    btn('stopChecks', 'Stop after current link') + btn('fixLink', 'Edit one') +
    btn('reviewDuplicates', 'Compare duplicates') + btn('clearResults', 'Clear all checks') + '</div>';
  for (const [key] of categories) $('stat-' + key).onclick = () => linksPanel(key);
  $('clearResults').onclick = () => { checkResults.clear(); draw(); linksPanel(); tell('Cleared all checks.'); };
  $('clearResults').disabled = !checkResults.size;
  $('reviewDuplicates').onclick = task(() => switchTool(7));
  const selected = selection(visible, 'checkRows', 'runChecks', {
    label: (b) => {
      const result = checkResults.get(b.url);
      return linkLabel(b) + (result ? '<small>' + esc(result.label + ' · ' + result.time) + '</small>' : '');
    },
  });
  $('fixLink').onclick = () => {
    const list = selected();
    if (list.length !== 1) return tell('Select exactly one bookmark to edit.');
    $('tools').close();
    edit(list[0]);
  };
  let stop = false;
  $('stopChecks').disabled = true;
  $('stopChecks').onclick = () => { stop = true; };
  $('runChecks').onclick = async () => {
    if (busy) return;
    const items = [...new Map(selected().map((b) => [b.url, b])).values()];
    if (!items.length) return;
    busy = true;
    const controls = ['toolTabs','checkRows','runChecks','toolsDone','healthStats','clearResults','reviewDuplicates','fixLink'];
    for (const id of controls) $(id).inert = true;
    $('stopChecks').disabled = false;
    try {
      let done = 0;
      for (const b of items) {
        if (stop) break;
        tell('Checking ' + (done + 1) + ' of ' + items.length + '…');
        let label, kind = 'inconclusive';
        try {
          const result = await requestTool('page', { kind: 'check', id: b.id });
          label = result.status + (result.location ? ' → ' + result.location : '');
          kind = result.status.split(' · ')[1].toLowerCase();
        } catch (e) {
          label = 'Inconclusive · ' + (e.message || String(e));
        }
        checkResults.set(b.url, {kind, label, time: new Date().toLocaleTimeString()});
        done++;
      }
      draw();
      tell('Checked ' + done + ' of ' + items.length + ' unique addresses.');
    } finally {
      busy = false;
      for (const id of controls) $(id).inert = false;
      linksPanel();
    }
  };
}
function siteTile(b, symbol) {
  const hex = b.files?.find((f) => f.icon)?.icon;
  if (
    !hex ||
    hex.length > 65536 ||
    !/^89504E470D0A1A0A(?:[0-9A-F]{2})+$/.test(hex) ||
    typeof btoa !== 'function'
  )
    return symbol;
  const data = btoa(
    hex
      .match(/../g)
      .map((byte) => String.fromCharCode(parseInt(byte, 16)))
      .join(''),
  );
  return '<i class="siteIcon" style="background-image:url(data:image/png;base64,' + data + ')"></i>';
}
function filePanel(b) {
  $('filesBox').hidden = !b;
  const box = $('fileRows');
  box.replaceChildren();
  if (!b) return;
  const files = b.files || [];
  $('filesLabel').textContent = 'Attachments and snapshots · ' + files.length;
  box.innerHTML =
    (b.trashed
      ? ''
      : '<div class="line">' +
        btn('attachFile', 'Add file') +
        btn('capturePage', 'Save page text') +
        btn('siteIcon', 'Get icon') +
        btn('checkPage', 'Check link') +
        '</div><small>Page actions contact this site. Files up to 16 MiB. Save edits first.</small>') +
    files
      .map(
        (f, i) =>
          '<div class="fileLine"><strong>' +
          esc(f.name) +
          '</strong> · ' +
          Math.ceil(f.size / 1024) +
          ' KB' +
          (f.text
            ? '<details><summary>Read snapshot</summary><pre>' + esc(f.text) + '</pre></details>'
            : '') +
          '<div class="line">' +
          btn('openFile' + i, 'Save and open in Quick Look') +
          btn('saveFile' + i, 'Save copy') +
          (!b.trashed ? btn('detach' + i, 'Remove') : '') +
          '</div></div>',
      )
      .join('') +
    (files.length ? '<small>Saved copies are unencrypted.</small>' : '');
  const action =
    (op, fields = {}) =>
    async () => {
      if (busy || editing !== b) return;
      if (changed()) {
        $('editMessage').textContent = 'Save your edits before using file or website actions.';
        return;
      }
      busy = true;
      $('form').inert = true;
      $('editMessage').textContent = 'Working…';
      try {
        const result = await requestTool(op, { id: b.id, ...fields });
        let message = 'Canceled.';
        if (result?.state || result?.changes) {
          accept(result);
          editing = db.bookmarks.find((item) => item.id === b.id);
          filePanel(editing);
          message = 'Bookmark files updated.';
        } else if (result?.status)
          message = result.status + (result.location ? ' → ' + result.location : '');
        else if (result === true) message = 'Copy saved.';
        $('editMessage').textContent = message;
      } catch (e) {
        report(e);
      } finally {
        busy = false;
        $('form').inert = false;
      }
    };
  if (!b.trashed) {
    $('attachFile').onclick = action('attachFile');
    $('capturePage').onclick = action('page', { kind: 'snapshot' });
    $('siteIcon').onclick = action('page', { kind: 'icon' });
    $('checkPage').onclick = action('page', { kind: 'check' });
  }
  files.forEach((f, i) => {
    const file = { file: f.id, name: f.name };
    $('saveFile' + i).onclick = action('saveAttachment', file);
    $('openFile' + i).onclick = action('saveAttachment', { ...file, open: true });
    if (!b.trashed)
      $('detach' + i).onclick = () => {
        $('detach' + i).textContent = 'Confirm removal';
        $('detach' + i).onclick = action('manage', { file: f.id, action: 'detach' });
      };
  });
}
let dragState = null;
function clearDrag() {
  $('nav').querySelector('.dropHere')?.classList.remove('dropHere');
  dragState = null;
}
$('list').ondragstart = (e) => {
  const row = e.target.closest('.row');
  const b = row && found[Number(row.dataset.index)];
  if (!b || busy || b.trashed || selecting) {
    e.preventDefault();
    return;
  }
  dragState = { id: b.id, revision: db.revision };
  e.dataTransfer.effectAllowed = 'move';
  e.dataTransfer.setData('application/x-openmarks-bookmark', b.id);
};
$('list').ondragend = clearDrag;
function dropTarget(e) {
  const target = e.target.closest('button[data-scope]');
  return dragState && !busy && dragState.revision === db.revision && /^[ct]:/.test(target?.dataset.scope)
    ? target
    : null;
}
$('nav').ondragover = (e) => {
  const node = dropTarget(e);
  $('nav').querySelector('.dropHere')?.classList.remove('dropHere');
  if (node) {
    e.preventDefault();
    node.classList.add('dropHere');
  }
};
$('nav').ondragleave = (e) => e.target.closest('.dropHere')?.classList.remove('dropHere');
$('nav').ondrop = (e) => {
  const node = dropTarget(e);
  if (!node) return;
  e.preventDefault();
  const b = db.bookmarks.find((item) => item.id === dragState.id);
  clearDrag();
  if (!b) return;
  const field = node.dataset.scope,
    value = field.slice(2),
    item = writable(b);
  if (field.startsWith('c:')) item.collection = value;
  else item.tags = [...new Set([...item.tags, value])];
  return change({ op: 'manage', action: 'bulk', items: [item] }, () => notify('Bookmark updated.'));
};
const idleLibrary = () =>
  ready && !busy && !selecting && !dragState && !document.querySelector('dialog[open]');
async function backgroundTick() {
  if (!autoSync || !idleLibrary()) return;
  busy = true;
  try {
    $('status').textContent = 'Checking sync destination…';
    const result = await requestTool('background');
    storage();
    if (result.state || result.changes) accept(result);
    if (result.syncWarning) notify(result.syncWarning);
  } catch (e) {
    autoSync = false;
    storage();
    notify('Automatic sync paused. ' + (e.message || String(e)));
  } finally {
    busy = false;
  }
}
if (window.setInterval) window.setInterval(backgroundTick, 5 * 60 * 1000);
