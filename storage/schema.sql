-- OpenMarks candidate schema 1. Each connection must enable foreign keys.
PRAGMA foreign_keys = ON;
PRAGMA user_version = 1;
CREATE TABLE library(
  singleton INTEGER PRIMARY KEY CHECK(singleton=1),
  library_id TEXT NOT NULL UNIQUE,
  revision INTEGER NOT NULL CHECK(revision>=0)
) STRICT;
CREATE TABLE collections(
  id TEXT PRIMARY KEY,
  parent_id TEXT REFERENCES collections(id) ON DELETE RESTRICT,
  name TEXT NOT NULL CHECK(length(name)>0),
  position INTEGER NOT NULL DEFAULT 0,
  CHECK(parent_id IS NULL OR parent_id<>id)
) STRICT;
CREATE TABLE bookmarks(
  id TEXT PRIMARY KEY,
  original_url TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  notes_md TEXT NOT NULL DEFAULT '',
  collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE RESTRICT,
  favorite INTEGER NOT NULL CHECK(favorite IN (0,1)),
  status TEXT NOT NULL CHECK(status IN ('unread','read','archived')),
  created TEXT NOT NULL,
  modified TEXT NOT NULL,
  last_opened TEXT,
  trashed_at TEXT,
  source_path TEXT,
  source_md TEXT,
  revision INTEGER NOT NULL CHECK(revision>0)
) STRICT;
CREATE INDEX by_url ON bookmarks(original_url);
CREATE INDEX by_collection ON bookmarks(collection_id,trashed_at,status);
CREATE TABLE tags(id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE) STRICT;
CREATE TABLE bookmark_tags(
  bookmark_id TEXT REFERENCES bookmarks(id) ON DELETE CASCADE,
  tag_id TEXT REFERENCES tags(id) ON DELETE RESTRICT,
  position INTEGER NOT NULL CHECK(position>=0),
  PRIMARY KEY(bookmark_id,tag_id), UNIQUE(bookmark_id,position)
) STRICT;
CREATE TABLE attachments(
  id TEXT PRIMARY KEY,
  bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
  filename TEXT NOT NULL,
  media_type TEXT NOT NULL,
  sha256 TEXT NOT NULL CHECK(length(sha256)=64),
  content BLOB NOT NULL
) STRICT;
CREATE TABLE tombstones(
  kind TEXT NOT NULL CHECK(kind IN ('bookmark','tag','collection','attachment')),
  id TEXT NOT NULL,
  deleted_at TEXT NOT NULL,
  revision INTEGER NOT NULL,
  PRIMARY KEY(kind,id)
) STRICT;
