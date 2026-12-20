const api = globalThis.browser || chrome;
const el = (id) => document.getElementById(id);
const safariFile = document.documentElement.dataset.exchange === 'file';
let downloadURL;
const info = (t) => (el('status').textContent = t);
const wrap = (fn) => async () => {
  const buttons = document.querySelectorAll('button');
  buttons.forEach((b) => (b.disabled = true));
  try {
    await fn();
  } catch (e) {
    info(e.message || String(e));
  } finally {
    buttons.forEach((b) => (b.disabled = false));
  }
};
async function send(data) {
  const reply = await api.runtime.sendNativeMessage('org.offbydefault.openmarks', data);
  if (!reply || reply.error) throw Error(reply?.error || 'Check the native host installation.');
  return reply;
}
function reset() {
  el('download').hidden = true;
  if (downloadURL) URL.revokeObjectURL(downloadURL);
  downloadURL = null;
  el('send').hidden = el('session').hidden = true;
  el('items').replaceChildren();
  info('');
}
function line(title, url, select = false) {
  const label = document.createElement('label'),
    text = document.createElement('small');
  const box = document.createElement('input');
  box.type = 'checkbox';
  box.checked = true;
  if (select) label.append(box);
  label.append(title);
  text.textContent = url;
  label.append(text);
  el('items').append(label);
  return box;
}
async function permission(name) {
  if (!(await api.permissions.request({ permissions: [name] }))) throw Error('Permission was declined.');
}
async function capture(session) {
  reset();
  if (session) await permission('tabs');
  const tabs = await api.tabs.query(
    session ? { currentWindow: true } : { active: true, currentWindow: true },
  );
  const links = tabs
    .filter((t) => !t.incognito && safeLink(t.url))
    .map((t) => ({ url: t.url, title: t.title || t.url }));
  if (!links.length) throw Error('Choose a regular HTTP or HTTPS tab outside private browsing.');
  if (safariFile) info('Choose links for a readable file. Review the full addresses before saving.');
  else info('Review full addresses for private information. Only checked links go to this Mac.');
  el('session').hidden = !session;
  const boxes = links.map((t) => line(t.title, t.url, true));
  el('send').hidden = false;
  el('send').textContent = safariFile ? 'Prepare capture file' : 'Send to inbox';
  el('send').onclick = wrap(async () => {
    const chosen = links.filter((_, i) => boxes[i].checked);
    const name = session ? el('name').value.trim() : 'Browser capture';
    if (!name || name.includes('/') || !chosen.length || chosen.length > 250)
      throw Error('Choose 1–250 links and a name without slashes.');
    const message = { op: 'capture', links: chosen, session, name };
    if (safariFile) {
      const blob = new Blob([JSON.stringify(message)], {type:'application/octet-stream'});
      if (blob.size > 800000) throw Error('Choose fewer tabs.');
      reset();
      downloadURL = URL.createObjectURL(blob);
      el('download').href = downloadURL;
      el('download').hidden = false;
      info('Save this unencrypted file. In OpenMarks choose Profiles & sync → Inbox → Open Safari capture.');
      return;
    }
    await send(message);
    reset();
    info('Sent. Open Profiles & sync in OpenMarks and review the Inbox.');
  });
}
el('returnLinks').onclick = wrap(async () => {
  reset();
  await permission('bookmarks');
  const {target} = await api.storage.local.get('target');
  if (!target) throw Error('Connect this browser first.');
  const review = async () => reviewFolder(api, await send({op:'profile',target}));
  const plan = await review();
  const rows = plan.left.filter((b) => safeLink(b.url));
  if (!rows.length) return info('No browser-only web links in this managed folder.');
  info('These links differ from the latest profile. They may include exclusions or edits. Choose only the ones you want to review as new bookmarks. No original is replaced.');
  const boxes = rows.map((b) => {
    const box = line(b.collection + ' / ' + b.title, b.url, true);
    box.checked = false;
    return box;
  });
  el('send').hidden = false;
  el('send').textContent = 'Send selected to inbox';
  el('send').onclick = wrap(async () => {
    const links = rows.filter((_,i) => boxes[i].checked).map(({title,url})=>({title,url}));
    if (!links.length || links.length > 250) throw Error('Choose 1–250 links.');
    // Native JSON object keys may arrive in a different order on each call.
    const signature = ({entry,batch,previous}) => {
      const describe = ({title,url,collection}) => [title,url,collection];
      return JSON.stringify([entry?.id, batch.name, batch.links.map(describe),previous.map(describe)]);
    };
    if (signature(plan) !== signature(await review()))
      throw Error('The folder or profile changed. Review it again.');
    await send({op:'capture', session:false, name:'From ' + plan.batch.name, links});
    reset();
    info('Review these links in the OpenMarks Inbox. Existing bookmarks are unchanged.');
  });
});
el('profile').onclick = wrap(async () => {
  reset();
  await permission('bookmarks');
  const { target } = await api.storage.local.get('target');
  if (!target) throw Error('Connect this browser first.');
  const plan = await reviewFolder(api, await send({ op: 'profile', target }));
  info(
    plan.batch.name +
      ' · ' +
      plan.added.length +
      ' added, ' +
      plan.left.length +
      ' left in the previous folder. Previous folders stay in your browser.',
  );
  for (const b of plan.left) line('Previous only · ' + b.collection + ' / ' + b.title, b.url);
  for (const b of plan.batch.links) line('New folder · ' + b.collection + ' / ' + b.title, b.url);
  el('send').hidden = !(plan.added.length || plan.left.length);
  el('send').textContent = 'Create reviewed folder';
  el('send').onclick = wrap(async () => {
    await updateFolder(api, plan);
    reset();
    info('Verified the new OpenMarks folder.');
  });
});
el('page').onclick = wrap(() => capture(false));
el('tabs').onclick = wrap(() => capture(true));
function showTarget(id) {
  el('receiver').textContent = 'Browser code · ' + id.slice(0, 8);
  el('register').hidden = true;
}
el('register').onclick = wrap(async () => {
  const { target } = await send({ op: 'register' });
  await api.storage.local.set({ target });
  showTarget(target);
  info('Choose this browser code in OpenMarks when sending a profile.');
});
if (safariFile) {
  for (const id of ['register','profile','returnLinks','receiver']) el(id).hidden = true;
} else api.storage.local.get('target').then(({ target }) => {
  if (target) showTarget(target);
});
el('page').onclick();
