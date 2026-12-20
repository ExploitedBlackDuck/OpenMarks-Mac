// Never edit browser-created links. Stage a fresh tree and retain the prior folder.
function safeLink(url) {
  try {
    const u = new URL(url);
    return (
      /^https?:\/\//i.test(url) && !/[\s\\]/.test(url) && !!u.hostname && !u.username && !u.password
    );
  } catch {
    return false;
  }
}
function flatten(node, path = '', root = true) {
  if (node.url) return [{ title: node.title, url: node.url, collection: path }];
  const here = root ? '' : (path ? path + '/' : '') + node.title;
  return (node.children || []).flatMap((child) => flatten(child, here, false));
}
const linkKey = (link) => JSON.stringify([link.collection, link.title, safeLink(link.url) ? new URL(link.url).href : link.url]);
function subtract(left, right) {
  const counts = new Map();
  for (const link of right) counts.set(linkKey(link), (counts.get(linkKey(link)) || 0) + 1);
  return left.filter((link) => {
    const key = linkKey(link),
      n = counts.get(key) || 0;
    if (!n) return true;
    counts.set(key, n - 1);
    return false;
  });
}
async function reviewFolder(api, batch) {
  const { managed } = await api.storage.local.get('managed');
  const entry = managed?.find((item) => item.name === batch.name);
  if (!batch.links?.length || !batch.links.every((b) => b.collection && safeLink(b.url)))
    throw Error('Send a nonempty profile with valid links first.');
  let previous = [];
  if (entry) {
    const [root] = await api.bookmarks.getSubTree(entry.id);
    if (!root || root.url || root.title !== entry.title)
      throw Error('The managed folder moved or changed. Use a new profile name.');
    previous = flatten(root);
  }
  return {
    batch,
    entry,
    previous,
    added: subtract(batch.links, previous),
    left: subtract(previous, batch.links),
  };
}
async function updateFolder(api, plan) {
  const { batch, entry } = plan;
  const current = await reviewFolder(api, batch);
  if (JSON.stringify(current) !== JSON.stringify(plan))
    throw Error('The folder changed. Review it again.');
  const title = 'OpenMarks · ' + batch.name;
  const stage = await api.bookmarks.create({ title: title + ' (building)' });
  const ids = new Map([['', stage.id]]);
  for (const b of batch.links) {
    let path = '',
      parentId = stage.id;
    for (const name of b.collection.split('/')) {
      path += '/' + name;
      if (!ids.has(path)) ids.set(path, (await api.bookmarks.create({ parentId, title: name })).id);
      parentId = ids.get(path);
    }
    await api.bookmarks.create({ parentId, title: b.title, url: b.url });
  }
  const actual = flatten((await api.bookmarks.getSubTree(stage.id))[0]);
  if (subtract(batch.links, actual).length || actual.length !== batch.links.length)
    throw Error('Browser verification failed. The staged folder was left for review.');
  if (JSON.stringify(await reviewFolder(api, batch)) !== JSON.stringify(plan))
    throw Error('The previous folder changed. The new copy was left for review.');
  const { managed = [] } = await api.storage.local.get('managed');
  await api.bookmarks.update(stage.id, { title });
  await api.storage.local.set({
    managed: [
      ...managed.filter((r) => r.name !== batch.name),
      { name: batch.name, id: stage.id, title },
    ],
  });
  if (entry) await api.bookmarks.update(entry.id, { title: title + ' (previous)' });
}
