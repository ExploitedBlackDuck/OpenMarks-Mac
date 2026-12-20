const toolBody = $('toolBody'),
  toolStatus = $('toolStatus');

const btn = (id, text, main = false) =>
  '<button type="button" id="' + id + '"' + (main ? ' class="primary"' : '') + '>' + text + '</button>';
const checked = (yes) => (yes ? ' checked' : '');
const choose = (klass, index, html, yes = false) =>
  '<label class="choice"><input type="checkbox" class="' +
  klass +
  '" data-n="' +
  index +
  '"' +
  checked(yes) +
  '><span>' +
  html +
  '</span></label>';
const linkLabel = (b) =>
  '<strong>' +
  esc(b.title) +
  '</strong> · ' +
  esc(b.collection) +
  '<small dir="ltr">' +
  esc(b.url) +
  '</small>' +
  (/[?#]/.test(b.url) ? '<em>Review query or fragment</em>' : '');
const tell = (text) => {
  toolStatus.textContent = text;
};
const readButtons = (name) => [...toolBody.querySelectorAll('.' + name)];
const requestTool = (op, data = {}) =>
  bridge({ op, library: db.library, revision: db.revision, ...data });
const task =
  (fn) =>
  async (...args) => {
    if (busy) return;
    busy = true;
    $('tools').inert = true;
    tell('Working…');
    try {
      await fn(...args);
      if (toolStatus.textContent === 'Working…') tell('');
    } catch (e) {
      tell(e.message || String(e));
    } finally {
      busy = false;
      $('tools').inert = false;
    }
  };
function refreshHints() {
  const box = $('hints');
  if (editing?.trashed) {
    box.replaceChildren();
    return;
  }
  const profile = profiles[suggestionScope];
  const hints = recommend(readDraft(), profile ? profileRows(db, profile) : db.bookmarks);
  box.innerHTML =
    (profiles.length
      ? '<label>Suggest from <select id="hintScope"><option value="-1">All active bookmarks</option>' +
        profiles
          .map(
            (p, i) =>
              '<option value="' +
              i +
              '"' +
              (i === suggestionScope ? ' selected' : '') +
              '>' +
              esc(p.name) +
              '</option>',
          )
          .join('') +
        '</select></label>'
      : '') +
    (hints.tags.length
      ? '<div class="line">Suggested tags ' +
        hints.tags.map((t, i) => btn('suggest' + i, '+ ' + esc(t))).join('') +
        '</div>'
      : '') +
    (hints.related.length
      ? '<details><summary>Related bookmarks · ' +
        hints.related.length +
        '</summary>' +
        hints.related
          .map(({ b, reason }, i) => btn('related' + i, esc(b.title) + ' · ' + esc(reason)))
          .join('') +
        '</details>'
      : '');
  if ($('hintScope'))
    $('hintScope').onchange = (e) => {
      suggestionScope = Number(e.target.value);
      refreshHints();
    };
  hints.tags.forEach(
    (t, i) =>
      ($('suggest' + i).onclick = () => {
        $('tags').value = [...readDraft().tags, t].join(', ');
        refreshHints();
        $('tags').focus();
      }),
  );
  hints.related.forEach(
    ({ b }, i) =>
      ($('related' + i).onclick = async () => {
        if (await canLeave()) edit(b);
      }),
  );
}
$('collection').oninput = $('tags').oninput = refreshHints;

function exportLinks(rows, list = false) {
  return requestTool('saveLinks', { list, text: linkDocument(rows, list) }).then((ok) => {
    tell(ok ? 'Saved ' + rows.length + ' links.' : 'Save canceled.');
  });
}
let receivers = [];
function profilePanel(index = profiles.length ? 0 : -1) {
  const current = profiles[index];
  const draft = {
    target: current?.target || '',
    name: current?.name || '',
    folders: [...(current?.folders || [])],
    skip: [...(current?.skip || [])],
  };
  const folders = db.folders || [];
  toolBody.innerHTML =
    '<div class="line tabset">' +
    profiles.map((p, i) => btn('prof' + i, esc(p.name), i === index)).join('') +
    btn('newProfile', '+ New profile', index < 0) +
    '</div>' +
    '<label>Profile name<input id="profileName" maxlength="80" value="' +
    esc(draft.name) +
    '" placeholder="Study"></label>' +
    '<p>Select collections individually. New subfolders stay out until you select them.</p>' +
    '<div class="tray">' +
    folders.map((f, i) => choose('scopePick', i, esc(f.path), draft.folders.includes(f.id))).join('') +
    '</div>' +
    '<div class="line">' +
    btn('persistProfile', 'Save profile', true) +
    (current ? btn('removeProfile', 'Remove profile') : '') +
    '</div>' +
    '<h3 id="outCount"></h3><p>Select the links to include. HTML, Markdown and CSV contain titles, addresses and collection paths in plain text. They omit notes, files, tags and reading history. Check each URL for private information.</p>' +
    '<div class="tray" id="outRows"></div><div class="line">' +
    btn('browserFile', 'Browser HTML', true) +
    btn('readingFile', 'Reading list') +
    btn('markdownFile', 'Markdown') + btn('csvFile', 'CSV') +
    btn('sendBrowser', 'Send to extension') +
    '</div>' +
    '<details class="readerOptions"><summary>Encrypted copy for phone or tablet</summary>' +
    '<p>Open a read-only copy in OpenMarks Reader. Only checked links, their titles, collection paths and the profile name are included by default.</p>' +
    '<label class="choice"><input type="checkbox" id="readerTags">Include tags</label>' +
    '<label class="choice"><input type="checkbox" id="readerNotes">Include notes</label>' +
    '<label class="choice"><input type="checkbox" id="readerPages">Include the latest saved text for each current address</label>' +
    '<div class="line">' +
    btn('saveReader', 'Save encrypted reader file', true) +
    '</div><small>The file won’t sync changes. It can’t restore a library.</small></details>' +
    '<details class="readerOptions"><summary>Edit on a phone or tablet</summary>' +
    '<p>Include all fields for checked links, including private notes, tags and descriptions. Files, page text and history stay on this Mac. Return edits through Inbox.</p>' +
    btn('saveMobile', 'Save editable copy (.omedit)') + '</details>' +
    '<label>Browser destination<select id="targetCode"><option value="">Choose a browser code</option>' +
    receivers
      .map(
        (id) =>
          '<option value="' +
          esc(id) +
          '"' +
          (draft.target === id ? ' selected' : '') +
          '>' +
          esc(id.slice(0, 8)) +
          '</option>',
      )
      .join('') +
    '</select></label>' +
    '<p>Pair a browser in Inbox, then choose Connect this browser in the extension. Sending replaces its snapshot. Clear the snapshot separately when removing a profile.</p>' +
    btn('clearBrowser', 'Clear extension snapshot');
  $('targetCode').onchange = () => {
    draft.target = $('targetCode').value;
  };
  function target() {
    if (!draft.target || !receivers.includes(draft.target))
      throw Error('Choose the code displayed in your browser extension first.');
    return draft.target;
  }
  const links = () => profileRows(db, draft);
  function count() {
    const n = links().length;
    $('outCount').textContent = 'Preview · ' + n + ' links';
    for (const id of ['browserFile', 'readingFile', 'markdownFile', 'csvFile', 'sendBrowser', 'saveReader', 'saveMobile']) $(id).disabled = !n;
  }
  function show() {
    const rows = profileRows(db, draft, true);
    const skipped = new Set(draft.skip);
    $('outRows').innerHTML =
      rows.map((b, i) => choose('linkPick', i, linkLabel(b), !skipped.has(b.id))).join('') ||
      '<p>No active links selected.</p>';
    for (const box of readButtons('linkPick'))
      box.onchange = () => {
        const id = rows[box.dataset.n].id;
        if (box.checked) skipped.delete(id);
        else skipped.add(id);
        draft.skip = [...skipped];
        count();
      };
    count();
  }
  show();
  for (const el of readButtons('scopePick'))
    el.onchange = () => {
      draft.folders = readButtons('scopePick')
        .filter((b) => b.checked)
        .map((b) => folders[b.dataset.n].id);
      show();
    };
  profiles.forEach((_, i) => ($('prof' + i).onclick = () => profilePanel(i)));
  $('newProfile').onclick = () => profilePanel(-1);
  function readName() {
    draft.name = $('profileName').value.trim();
    if (
      !draft.name ||
      control.test(draft.name) ||
      profiles.some((p, i) => i !== index && normalize(p.name) === normalize(draft.name))
    )
      throw Error('Give this profile a unique name.');
  }
  async function saveProfiles(remove) {
    const next = [...profiles];
    const pos = index < 0 ? next.length : index;
    if (remove) next.splice(pos, 1);
    else {
      readName();
      next[pos] = draft;
    }
    await requestTool('profiles', { profiles: next });
    profiles = next;
    suggestionScope = -1;
    profilePanel(remove ? undefined : pos);
    tell(remove ? 'Removed profile. Bookmarks are unchanged.' : 'Saved profile on this Mac.');
  }
  $('persistProfile').onclick = task(() => saveProfiles(false));
  if (current) $('removeProfile').onclick = task(() => saveProfiles(true));
  for (const format of ['markdown', 'csv']) {
    $(format + 'File').onclick = task(async () => {
      const text = portableLinks(links(), format);
      tell(await requestTool('saveLinks', { format, text }) ? 'Verified portable export.' : 'Save canceled.');
    });
  }
  $('browserFile').onclick = task(() => exportLinks(links()));
  $('readingFile').onclick = task(() => exportLinks(links(), true));
  $('saveMobile').onclick = task(async () => {
    const name = $('profileName').value.trim();
    const ids = links().map((b) => b.id);
    if (!name || control.test(name)) throw Error('Enter a profile name first.');
    if (!ids.length || ids.length > 5000) throw Error('Select 1 to 5,000 links.');
    const saved = await requestTool('saveMobile', { name, ids });
    tell(saved ? 'Saved and verified ' + saved + ' editable links. Open the .omedit file in OpenMarks Mobile.' : 'Save canceled.');
  });
  $('saveReader').onclick = task(async () => {
    const name = $('profileName').value.trim();
    if (!name || control.test(name)) throw Error('Enter a profile name first.');
    const ids = links().map((b) => b.id);
    if (!ids.length || ids.length > 5000) throw Error('Select 1 to 5,000 links for the reader.');
    const saved = await requestTool('saveReader', {
      name,
      ids,
      tags: $('readerTags').checked,
      notes: $('readerNotes').checked,
      pages: $('readerPages').checked,
    });
    tell(
      saved
        ? 'Saved and verified ' + saved + ' links. Open the .omread file in OpenMarks Reader.'
        : 'Save canceled.',
    );
  });
  $('sendBrowser').onclick = task(async () => {
    readName();
    await requestTool('publishLinks', {
      target: target(),
      name: draft.name,
      links: publicLinks(links()),
    });
    tell('Open the extension and choose Review browser folder.');
  });
  $('clearBrowser').onclick = task(async () => {
    await requestTool('clearLinks', { target: target() });
    tell('Extension snapshot cleared.');
  });
}

function selection(rows, container, action, options = {}) {
  const marks = new Set();
  const label = options.label || linkLabel;
  const refresh = () => {
    $(action).disabled = !marks.size;
    $('selectedCount').textContent = marks.size + ' of ' + rows.length + ' selected';
    if (options.extra) $(options.extra).disabled = !marks.size;
  };
  $(container).innerHTML =
    '<div class="line">' +
    btn('markAll', 'Select all') +
    btn('markNone', 'Clear') +
    (options.fresh ? btn('markFresh', 'Select new URLs') : '') +
    '<small id="selectedCount"></small></div><div class="tray tall">' +
    rows.map((b, i) => choose('pickOne', i, label(b))).join('') +
    '</div>';
  const boxes = readButtons('pickOne');
  for (const box of boxes)
    box.onchange = () => {
      const i = Number(box.dataset.n);
      if (box.checked) marks.add(i);
      else marks.delete(i);
      refresh();
    };
  function mark(all) {
    marks.clear();
    boxes.forEach((b, i) => {
      b.checked = all === true || (all === null && options.fresh.has(i));
      if (b.checked) marks.add(i);
    });
    refresh();
  }
  $('markAll').onclick = () => mark(true);
  $('markNone').onclick = () => mark(false);
  if (options.fresh) $('markFresh').onclick = () => mark(null);
  refresh();
  return () => rows.filter((_, i) => marks.has(i));
}
function previewChanges(b, other) {
  const fields = differences(other, b);
  return (
    linkLabel(b) +
    '<small>' +
    (fields.length ? esc(fields.join(', ')) : 'Unchanged') +
    '</small>' +
    (other
      ? fields
          .map(
            (k) =>
              '<small>' +
              esc(k) +
              ' · ' +
              esc(JSON.stringify(other[k] ?? null)) +
              ' → ' +
              esc(JSON.stringify(b[k] ?? null)) +
              '</small>',
          )
          .join('')
      : '')
  );
}
async function historyPanel() {
  const { copies, warning } = await requestTool('history');
  toolBody.innerHTML =
    '<p>Take a local snapshot or choose a revision from local history or your recovery folder. Each copy is verified before opening.</p>' +
    '<div class="line">' +
    btn('checkpoint', 'Save revision', true) +
    '</div><div class="tray">' +
    (copies.map((c, i) => btn('revision' + i, esc(c.label))).join('') || '<p>No revisions yet.</p>') +
    '</div><div id="historyReview"></div>';
  if (warning) tell(warning);
  $('checkpoint').onclick = task(async () => {
    await requestTool('checkpoint');
    await historyPanel();
    tell('Verified revision ' + db.revision + '.');
  });
  copies.forEach(
    (copy, i) =>
      ($('revision' + i).onclick = task(async () => {
        const old = await requestTool('readHistory', { key: copy.key });
        $('historyReview').innerHTML =
          '<h3>Revision ' +
          old.revision +
          '</h3>' +
          '<label>Compare with<select id="compareWith"><option value="">Current library · ' +
          db.revision +
          '</option>' +
          copies
            .map((c, n) => (n === i ? '' : '<option value="' + n + '">' + esc(c.label) + '</option>'))
            .join('') +
          '</select></label>' +
          '<label>Collection and subfolders<select id="historyPath"><option value="">All collections</option>' +
          old.collections.map((c, n) => '<option value="' + n + '">' + esc(c) + '</option>').join('') +
          '</select></label><div id="pastRows"></div>';
        let comparison = db;
        function display() {
          const path = old.collections[Number($('historyPath').value)] || '';
          const include = (b) =>
            !$('historyPath').value || b.collection === path || b.collection.startsWith(path + '/');
          const local = new Map(comparison.bookmarks.map((b) => [b.id, b]));
          const ids = new Set(old.bookmarks.map((b) => b.id));
          const later = comparison.bookmarks.filter((b) => include(b) && !ids.has(b.id));
          const rows = sortedLinks(old.bookmarks.filter(include));
          const changed = new Set(rows.filter((b) => differences(local.get(b.id), b).length));
          $('pastRows').innerHTML =
            '<p>' +
            changed.size +
            ' changed or missing in the comparison. ' +
            later.length +
            ' only in the comparison. Those stay untouched.</p><div id="historyRows"></div>' +
            (comparison === db
              ? '<p>Restore replaces selected bookmark fields, including Trash status. OpenMarks saves the current revision first. Reopen it to undo edits. Export includes active links only.</p>'
              : '<p>Compare with the current library to restore bookmarks.</p>') +
            '<div class="line">' +
            btn('recoverRows', 'Restore selected', true) +
            btn('pastExport', 'Export active links') +
            '</div>';
          $('recoverRows').hidden = comparison !== db;
          const selected = selection(rows, 'historyRows', 'recoverRows', {
            extra: 'pastExport',
            label: (b) => previewChanges(b, local.get(b.id)),
          });
          $('pastExport').onclick = task(() => exportLinks(publicLinks(selected())));
          $('recoverRows').onclick = task(async () => {
            if (comparison !== db) return;
            const items = selected().filter((b) => changed.has(b));
            if (!items.length) throw Error('Choose a changed bookmark.');
            const previous = db.revision;
            accept(await requestTool('recoverRows', { key: copy.key, ids: items.map((b) => b.id) }));
            await historyPanel();
            tell(
              'Restored ' +
                items.length +
                ' bookmarks. Revision ' +
                previous +
                ' is available to undo edits.',
            );
          });
        }
        $('historyPath').onchange = display;
        $('compareWith').onchange = task(async () => {
          $('pastRows').replaceChildren();
          const n = $('compareWith').value;
          comparison =
            n === '' ? db : await requestTool('readHistory', { key: copies[n].key, comparison: true });
          display();
        });
        display();
      })),
  );
}

let mobileOpen = false;
async function reviewMobile() {
  const plan = await requestTool('reviewMobile');
  if (!plan) return tell('Open canceled.');
  mobileOpen = plan.rows.length > 0;
  const fields = ['title', 'url', 'collection', 'status', 'favorite', 'tags', 'description', 'notes', 'trashed'];
  const value = (b, key) => key === 'trashed' ? (b.trashed ? 'In Trash' : 'Keep') :
    Array.isArray(b[key]) ? JSON.stringify(b[key]) : String(b[key]);
  toolBody.innerHTML = '<h3>' + esc(plan.name) + ' · ' + plan.rows.length + ' changes</h3>' +
    (plan.skipped ? '<p>Skipped ' + plan.skipped + ' missing, deleted or phone-only trashed bookmarks.</p>' : '') +
    '<p>Keep this Mac’s version unless checked. A conflict means the Mac also changed or there’s no common version. Each check takes the entire mobile version. Review expires in 10 minutes.</p>' +
    '<div class="tray tall">' + plan.rows.map(({ local, phone, conflict }, i) => {
      const action = !local ? 'Add' : phone.trashed && !local.trashed ? 'Move to Trash' :
        local.trashed && !phone.trashed ? 'Restore' : 'Update';
      return choose('mobilePick', i, (conflict ? '<strong>Conflict</strong> · ' : '') + action + ' · ' +
        linkLabel(phone) + fields.filter(k => !local || value(local,k) !== value(phone,k)).map(k =>
          '<small style="white-space:pre-wrap;overflow-wrap:anywhere"><b>' + k + '</b>' +
          (local ? ' · Mac ' + esc(value(local,k) || '(empty)') : '') +
          ' · Mobile ' + esc(value(phone,k) || '(empty)') + '</small>').join(''));
    }).join('') + '</div>' +
    (mobileOpen ? '<label class="choice"><input type="checkbox" id="confirmMobile">I reviewed the selected changes.</label>' +
      btn('applyMobile', 'Apply selected changes', true) : '<p>No edits to apply.</p>') + btn('leaveMobile', 'Back to Inbox');
  tell('');
  $('leaveMobile').onclick = task(async () => { await cancelMobile(); await inboxPanel(); });
  if (!mobileOpen) return;
  $('applyMobile').onclick = task(async () => {
    const picks = readButtons('mobilePick').filter(b => b.checked).map(b => Number(b.dataset.n));
    if (!picks.length || !$('confirmMobile').checked) throw Error('Select and confirm the changes first.');
    accept(await requestTool('applyMobile', { picks, token: plan.token, confirmed: true }));
    mobileOpen = false;
    await inboxPanel();
    tell('Applied ' + picks.length + ' changes. Export a fresh copy before editing again.');
  });
}
async function cancelMobile() {
  if (mobileOpen) {
    mobileOpen = false;
    await requestTool('cancelMobile');
  }
}

async function inboxPanel() {
  const { batches } = await requestTool('inbox');
  toolBody.innerHTML =
    '<p>Use Save to OpenMarks in the browser extension. Review captures here before adding them to the library.</p>' +
    '<div class="line">' +
    btn('reviewMobile', 'Review mobile edits') +
    btn('inboxRefresh', 'Refresh') +
    btn('safariCapture', 'Open Safari capture') +
    btn('extensionFiles', 'Show extensions') +
    btn('pairExtension', 'Pair browser') +
    '</div>' +
    '<div class="tray">' +
    (batches.map((p, i) => btn('batch' + i, esc(p.name) + ' · ' + p.links.length)).join('') ||
      '<p>Your inbox is empty.</p>') +
    '</div><div id="batchReview"></div>';
  $('reviewMobile').onclick = task(reviewMobile);
  $('safariCapture').onclick = task(async () => {
    if (!(await requestTool('safariCapture'))) return tell('Open canceled.');
    await inboxPanel();
    tell('Capture ready for review. Your original file stays on disk.');
  });
  $('extensionFiles').onclick = task(async () => {
    if (!(await bridge({ op: 'extensions' }))) throw Error('Couldn’t open the extensions folder.');
    tell('Pair Firefox or Chromium after loading the extension. Safari uses a capture file and needs no pairing.');
  });
  $('pairExtension').onclick = task(async () => {
    if (await bridge({ op: 'pairBrowser' })) tell('Browser paired. Open the extension to select links.');
  });
  $('inboxRefresh').onclick = task(inboxPanel);
  batches.forEach(
    (p, i) =>
      ($('batch' + i).onclick = () => {
        $('batchReview').innerHTML =
          '<label>Collection<input id="captureFolder" value="' +
          esc(p.session ? 'Sessions/' + p.name : 'Unsorted') +
          '"></label>' +
          '<div id="incoming"></div><p>Adding closes this batch and discards unselected captures.</p><div class="line">' +
          btn('addBatch', 'Add selected', true) +
          btn('forgetBatch', 'Discard batch') +
          '</div>';
        const saved = new Set(db.bookmarks.map((b) => b.url));
        const seen = new Set(), fresh = new Set();
        p.links.forEach(({ url }, index) => {
          if (!saved.has(url) && !seen.has(url)) fresh.add(index);
          seen.add(url);
        });
        const selected = selection(p.links, 'incoming', 'addBatch', {
          fresh,
          label: (b) =>
            linkLabel({
              ...b,
              collection: saved.has(b.url) ? 'Already saved' : 'New',
            }),
        });
        $('markAll').onclick();
        $('forgetBatch').onclick = task(async () => {
          await requestTool('discardBatch', { key: p.key });
          await inboxPanel();
        });
        $('addBatch').onclick = task(async () => {
          const collection = $('captureFolder').value.trim() || 'Unsorted';
          const items = selected().map((b) => ({
            ...baseItem(),
            url: b.url,
            title: b.title,
            id: b.id,
            collection,
          }));
          accept(await requestTool('import', { items }));
          await requestTool('discardBatch', { key: p.key });
          await inboxPanel();
          tell('Saved ' + items.length + ' bookmarks in ' + collection + '.');
        });
      }),
  );
}
function sessionsPanel() {
  const groups = db.collections.filter(
    (c) => c.startsWith('Sessions/') && db.bookmarks.some((b) => active(b) && b.collection === c),
  );
  toolBody.innerHTML =
    '<p>Save a group of links here or capture a window in the extension. Sessions are ordinary collections and travel with bookmark sync.</p>' +
    '<div class="line">' +
    btn('makeSession', '+ New session') +
    groups.map((c, i) => btn('session' + i, esc(c.slice(9)))).join('') +
    '</div><div id="sessionBody"></div>';
  function show(name) {
    const links = sortedLinks(db.bookmarks.filter((b) => active(b) && (!name || b.collection === name)));
    $('sessionBody').innerHTML =
      (name
        ? '<h3>' + esc(name) + '</h3>'
        : '<label>Session name<input id="sessionName" placeholder="ZPA lab"></label>') +
      '<div id="sessionRows"></div>' +
      btn('sessionAction', name ? 'Open selected links' : 'Save selected links', true);
    const selected = selection(links, 'sessionRows', 'sessionAction');
    $('sessionAction').onclick = task(async () => {
      if (name) {
        const rows = selected();
        if (rows.length > 25) throw Error('Open up to 25 links at a time.');
        for (const b of rows) await bridge({ op: 'open', url: b.url });
        tell('Opened ' + rows.length + ' links in the default browser.');
      } else {
        const value = $('sessionName').value.trim();
        if (!value || value.includes('/') || groups.includes('Sessions/' + value))
          throw Error('Choose a unique session name without slashes.');
        const items = selected().map((b) => ({
          ...baseItem(),
          title: b.title,
          url: b.url,
          collection: 'Sessions/' + value,
        }));
        accept(await requestTool('import', { items }));
        sessionsPanel();
        tell('Saved ' + value + '.');
      }
    });
  }
  $('makeSession').onclick = () => show('');
  groups.forEach((c, i) => ($('session' + i).onclick = () => show(c)));
  show(groups[0] || '');
}

let syncOpen = false;
async function cancelSync() {
  if (syncOpen) {
    syncOpen = false;
    await requestTool('cancelSync');
  }
}
function syncPanel() {
  toolBody.innerHTML =
    '<h3>Compare two copies</h3><p>' +
    (encrypted
      ? 'Start the other device from an encrypted backup. Use OpenMarks.sync.omlock with WebDAV.'
      : 'Start the other device from a full JSON export. This sync file is unencrypted.') +
    '</p>' +
    '<p><strong>Sync includes all bookmarks, notes, tags, descriptions, collections, archive and Trash.</strong> Profiles only limit browser exports. Original source files, icons, visit times and profile settings stay here.</p>' +
    '<p>OpenMarks reads the destination first. Apply writes a verified local checkpoint before changes. Only use one device at a time with a cloud drive folder.</p>' +
    '<div class="line">' +
    '<label class="choice"><input type="checkbox" id="withFiles">Review attachments and saved page text</label></div>' +
    '<p>Files require manual sync and a current version on both devices. Choose another folder or WebDAV address to switch. The previous destination stays intact.</p><div class="line">' +
    btn('folderSync', 'Compare folder', true) +
    btn('davSync', 'Compare WebDAV') +
    (autoSync ? btn('stopBackground', 'Stop automatic sync') : '') +
    '</div><div id="comparison"></div>';
  if ($('stopBackground'))
    $('stopBackground').onclick = task(async () => {
      await requestTool('stopAuto');
      autoSync = false;
      syncPanel();
      tell('Automatic sync stopped.');
    });
  async function review(op) {
    await cancelSync();
    $('comparison').replaceChildren();
    $('withFiles').disabled = false;
    const plan = await requestTool(op, {withFiles: $('withFiles').checked});
    if (!plan) return;
    syncOpen = true;
    const { rows, offers = [] } = plan;
    const conflicts = rows.filter((r) => r.preference === 'conflict').length;
    function choice(row, i) {
      const { local: a, peer: b, preference: p } = row;
      const desc =
        p === 'purge'
          ? 'Remove permanently after review'
          : !a
            ? 'Add here'
            : !b
              ? 'Add to destination'
              : p === 'conflict'
                ? 'Conflict'
                : p === 'local'
                  ? 'Update destination'
                  : 'Update here';
      const details = (label, item) =>
        '<details><summary>' +
        label +
        ' · ' +
        esc(item.title) +
        (item.trashed ? ' · Trash' : '') +
        '</summary>' +
        editFields
          .map((k) => '<small>' + esc(k) + ' · ' + esc(JSON.stringify(item[k] ?? null)) + '</small>')
          .join('') +
        '</details>';
      return (
        '<div class="diffRow"><strong>' +
        desc +
        '</strong> · ' +
        esc((a || b).collection) +
        (a && b ? '<small>Changed fields · ' + esc(differences(a, b).join(', ')) + '</small>' : '') +
        (a ? details('This Mac', a) : '') +
        (b ? details('Destination', b) : '') +
        (a && b && p !== 'purge'
          ? '<label>Keep <select id="decision' +
            i +
            '">' +
            (p === 'conflict' ? '<option value="">Choose a version…</option>' : '') +
            '<option value="local"' +
            (p === 'local' ? ' selected' : '') +
            '>This Mac</option><option value="peer"' +
            (p === 'peer' ? ' selected' : '') +
            '>Destination</option></select></label>'
          : '') +
        '</div>'
      );
    }
    $('withFiles').disabled = true;
    $('comparison').innerHTML =
      '<h3>' +
      (plan.creating ? 'Create' : 'Review') +
      ' · ' +
      esc(plan.location) +
      '</h3>' +
      '<p>' +
      (plan.previous ? 'Previous destination · ' + esc(plan.previous) +
        '</p><label class="choice"><input type="checkbox" id="switchOK">Switch to the reviewed destination. The old copy will stay where it is.</label><p>' : '') +
      rows.length +
      ' differences · ' +
      conflicts +
      ' conflicts · ' +
      plan.trash +
      ' Trash changes · ' +
      plan.unchanged +
      ' unchanged</p>' +
      (rows.length
        ? '<div class="tray tall">' + rows.map(choice).join('') + '</div>'
        : '<p>Bookmark fields match.</p>') +
      (plan.fileMode ? '<h3>File review · ' + offers.length + ' differences</h3>' +
        '<p>Check each file you want to copy. Files with different contents stay separate. Unchecked files stay on their original side. Removing an attachment on one side won’t delete the other copy. Permanent bookmark deletion also removes its shared files.</p>' +
        (offers.length ? '<div class="tray tall">' + offers.map((f,i) =>
          choose('fileOffer',i,'<strong>' + (f.upload ? 'Send' : 'Receive') + ' · ' + esc(f.name) +
          '</strong><small>' + esc(f.title) + ' · ' + f.size.toLocaleString() + ' bytes · ' +
          (f.snapshot ? 'Saved text' : 'Attachment') + ' · SHA-256 ' + esc(f.digest) + '</small>')).join('') + '</div>' : '') : '') +
      (plan.check
        ? '<label class="choice"><input id="approveChanges" type="checkbox">I reviewed the Trash and bulk changes.</label>'
        : '') +
      '<div class="line">' +
      (plan.fileMode ? '' : '<label class="choice"><input id="enableAuto" type="checkbox">Sync this destination every five minutes while OpenMarks is running. Pause for conflicts, Trash or large batches. WebDAV credentials stay in memory for this session.</label>') +
      btn('applySync', rows.length || offers.length || plan.previous ? 'Apply and verify' : 'Remember match', true) +
      btn('cancelComparison', 'Cancel') +
      '</div>';
    $('cancelComparison').onclick = task(async () => {
      await cancelSync();
      syncPanel();
      tell('No changes made.');
    });
    $('applySync').onclick = task(async () => {
      const choices = rows.map((r, i) => $('decision' + i)?.value ?? r.preference);
      if (choices.includes('')) throw Error('Choose a version for each conflict.');
      const confirmed = !!$('approveChanges')?.checked;
      if (plan.check && !confirmed) throw Error('Review and confirm the changes first.');
      const confirmSwitch = !!$('switchOK')?.checked;
      if (plan.previous && !confirmSwitch) throw Error('Review and confirm the destination switch.');
      const selectedFiles = readButtons('fileOffer').filter(b=>b.checked).map(b=>Number(b.dataset.n));
      const result = await requestTool('finishSync', {
        selectedFiles,
        confirmSwitch,
        token: plan.token,
        choices,
        confirmed,
        auto: !!$('enableAuto')?.checked,
      });
      syncOpen = false;
      autoSync = !!result.automatic;
      if (result.changes || result.state) accept(result);
      syncPanel();
      tell(result.syncWarning || 'Verified both copies. Your local checkpoint is in History.');
    });
  }
  $('folderSync').onclick = task(() => review('syncFolder'));
  $('davSync').onclick = task(() => review('syncDAV'));
}
const toolTabs = [
  ['Profiles', profilePanel],
  ['History', historyPanel],
  ['Inbox', inboxPanel],
  ['Sessions', sessionsPanel],
  ['Sync', syncPanel],
  ['Protection', securityPanel],
  ['Searches', queriesPanel],
  ['Duplicates', duplicatePanel],
  ['Tags', tagsPanel],
  ['Health', linksPanel],
  ['Bulk edit', bulkPanel],
];
async function switchTool(index) {
  await cancelMobile();
  await cancelSync();
  toolBody.replaceChildren();
  tell('');
  for (let i = 0; i < toolTabs.length; i++) {
    $('tool' + i).hidden = index < 6 !== i < 6 || (i === 10 && index !== 10);
    $('tool' + i).classList.toggle('primary', i === index);
    $('tool' + i).setAttribute('aria-pressed', String(i === index));
  }
  if (index === 0) receivers = (await requestTool('receivers')).ids;
  $('toolsTitle').textContent = index < 6 ? 'Library tools' : 'Organize';
  await toolTabs[index][1]();
  $('tools').scrollTop = 0;
}
$('toolTabs').innerHTML = toolTabs.map(([title], i) => btn('tool' + i, title)).join('');
toolTabs.forEach((_, i) => ($('tool' + i).onclick = task(() => switchTool(i))));
$('workspace').onclick = task(async () => {
  drawer(false);
  $('tools').showModal();
  await switchTool(0);
});
$('toolsDone').onclick = () => {
  if (!busy) $('tools').close();
};
$('tools').oncancel = (e) => {
  if (busy) e.preventDefault();
};
$('tools').onclose = () => {
  cancelSync().catch(report);
  cancelMobile().catch(report);
  toolBody.replaceChildren();
};
