-- Run against a separate, closed snapshot with the SQLite CLI.
PRAGMA query_only=ON;
PRAGMA integrity_check;
PRAGMA foreign_key_check;
SELECT library_id,revision FROM library;
SELECT b.id,b.title,b.original_url,b.notes_md,b.status,b.favorite,
       b.trashed_at,c.name AS collection,c.parent_id
FROM bookmarks b JOIN collections c ON c.id=b.collection_id ORDER BY b.id;
SELECT bt.bookmark_id,bt.position,t.name FROM bookmark_tags bt
JOIN tags t ON t.id=bt.tag_id ORDER BY bt.bookmark_id,bt.position;
SELECT bookmark_id,filename,length(content) AS bytes,sha256 FROM attachments;
SELECT kind,id,deleted_at,revision FROM tombstones ORDER BY kind,id;
