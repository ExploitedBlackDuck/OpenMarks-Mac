WITH RECURSIVE paths(id,path) AS (
  SELECT id,name FROM collections WHERE parent_id IS NULL
  UNION ALL
  SELECT c.id,p.path||'/'||c.name FROM collections c JOIN paths p ON c.parent_id=p.id
)
SELECT json_object(
    'id',b.id,'url',b.original_url,'title',b.title,'description',b.description,
    'notes',b.notes_md,'collection',p.path,'favorite',json(iif(b.favorite,'true','false')),
    'status',b.status,'created',b.created,'modified',b.modified,'opened',b.last_opened,
    'trashed',b.trashed_at,'source',b.source_path,'sourceKey',CASE WHEN b.source_md IS NOT NULL THEN json_array(b.source_path,b.source_md) END,'revision',b.revision,
    'files',(SELECT json_group_array(json_object('id',a.id,'name',a.filename,'type',a.media_type,'size',length(a.content),'sha',a.sha256,
        'text',CASE WHEN a.media_type='text/x-openmarks-snapshot' THEN cast(a.content AS TEXT) END,
        'icon',CASE WHEN a.media_type='image/x-openmarks-icon' AND length(a.content)<=32768 THEN hex(a.content) END))
        FROM attachments a WHERE a.bookmark_id=b.id ORDER BY a.id),
    'tags',(SELECT json_group_array(name) FROM (
       SELECT t.name FROM bookmark_tags bt JOIN tags t ON t.id=bt.tag_id
       WHERE bt.bookmark_id=b.id ORDER BY bt.position))
) FROM bookmarks b JOIN paths p ON b.collection_id=p.id
WHERE ?1='all' OR b.revision=(SELECT revision FROM library)
