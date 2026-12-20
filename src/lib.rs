//! Offline OpenMarks store. No web runtime or network listener is needed.
mod db;
mod digest;
mod organize;
mod recovery;
mod transfer;

use db::Db;
use std::{fs, path::Path};
pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const SCHEMA: &str = include_str!("../storage/schema.sql");
pub struct Store(Db);

fn check(condition: bool, message: &'static str) -> Result<()> {
    if condition {
        Ok(())
    } else {
        Err(message.into())
    }
}

// Preserve historical text IDs (including synthetic-library) without accepting
// unbounded identifiers or embedded control characters from exchange files.
struct LibraryId<'a>(&'a str);
impl<'a> LibraryId<'a> {
    fn parse(value: &'a str) -> Result<Self> {
        check(
            !value.trim().is_empty() && value.len() <= 256 && !value.chars().any(char::is_control),
            "Invalid library identity",
        )?;
        Ok(Self(value))
    }
}
#[test]
fn identity_bounds() {
    assert!(LibraryId::parse("synthetic-library").is_ok());
    for bad in ["", "   ", "bad\nvalue", &"a".repeat(257)] {
        assert!(LibraryId::parse(bad).is_err());
    }
}
struct BookmarkUrl<'a> {
    value: &'a str,
    host: &'a str,
}
impl<'a> BookmarkUrl<'a> {
    fn parse(raw: &'a str) -> Result<Self> {
        let value = raw.trim_matches(' ');
        Ok(Self {
            value,
            host: check_url(value)?,
        })
    }
}
pub fn check_url(raw: &str) -> Result<&str> {
    let url = raw.trim_matches(' ');
    let (scheme, tail) = url
        .split_once("://")
        .ok_or("Enter a full HTTP or HTTPS URL")?;
    check(
        matches!(scheme.to_ascii_lowercase().as_str(), "http" | "https")
            && !url
                .chars()
                .any(|c| c.is_control() || c.is_whitespace() || c == '\\'),
        "Use HTTP or HTTPS with no spaces or control characters",
    )?;
    let authority = tail.split(['/', '?', '#']).next().unwrap_or_default();
    check(
        !authority.is_empty() && !authority.contains(['@', '%']),
        "Use a host without embedded credentials or escapes",
    )?;
    let (host, port) = if let Some(ip) = authority.strip_prefix('[') {
        let (ip, rest) = ip.split_once(']').ok_or("Invalid IPv6 address")?;
        ip.parse::<std::net::Ipv6Addr>()?;
        (
            &authority[..ip.len() + 2],
            if rest.is_empty() {
                None
            } else {
                Some(rest.strip_prefix(':').ok_or("Invalid port")?)
            },
        )
    } else {
        let mut parts = authority.splitn(2, ':');
        let host = parts.next().unwrap_or_default();
        check(
            host.len() <= 254
                && host
                    .strip_suffix('.')
                    .unwrap_or(host)
                    .split('.')
                    .all(|label| {
                        !label.is_empty()
                            && label.len() <= 63
                            && !label.starts_with('-')
                            && !label.ends_with('-')
                            && label
                                .chars()
                                .all(|c| c.is_alphanumeric() || c == '-' || c == '_')
                    }),
            "Invalid website name",
        )?;
        let bare = host.trim_end_matches('.');
        if bare
            .rsplit('.')
            .next()
            .is_some_and(|label| label.bytes().all(|b| b.is_ascii_digit()))
        {
            bare.parse::<std::net::Ipv4Addr>()?;
        }
        (host, parts.next())
    };
    if let Some(p) = port {
        check(
            p.bytes().all(|b| b.is_ascii_digit()) && p.parse::<u16>().is_ok(),
            "Invalid port number",
        )?;
    }
    Ok(host)
}

pub(crate) fn reserve(path: &Path) -> Result<fs::File> {
    let mut opt = fs::OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opt.mode(0o600);
    }
    Ok(opt.create_new(true).write(true).open(path)?)
}
// Never start a fresh database on top of orphaned SQLite support files.
// Only the working library can ask SQLite to roll back an interrupted write.
fn has_journal(path: &Path, creating: bool) -> Result<bool> {
    let mut rollback = false;
    for suffix in ["-journal", "-wal", "-shm"] {
        let mut sidecar = path.as_os_str().to_owned();
        sidecar.push(suffix);
        match fs::symlink_metadata(&sidecar) {
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => continue,
            Err(err) => return Err(err.into()),
            Ok(meta) => {
                check(
                    !creating,
                    "SQLite support files remain. Keep them intact and use a separate location.",
                )?;
                check(
                    meta.is_file(),
                    "A SQLite support file is linked or isn't a regular file.",
                )?;
                if suffix == "-journal" && meta.len() > 0 {
                    rollback = true;
                }
            }
        }
    }
    Ok(rollback)
}

impl Store {
    pub fn resume(path: &Path) -> Result<String> {
        let rollback = has_journal(path, false)?;
        let store = Self::open(path, !rollback)?;
        if rollback {
            store.validate()?;
        }
        store.inspect()
    }

    pub fn memory() -> Result<Self> {
        let db = Db::memory()?;
        db.script(SCHEMA)?;
        db.script("INSERT INTO library VALUES(1,lower(hex(randomblob(16))),0);INSERT INTO collections(id,name) VALUES('unsorted','Unsorted');")?;
        Ok(Self(db))
    }
    pub fn create(path: &Path) -> Result<Self> {
        has_journal(path, true)?;
        reserve(path)?;
        let result = (|| {
            let db = Db::open(path, false)?;
            db.transaction(true, || {
                db.script(SCHEMA)?;
                db.script(
                    "INSERT INTO library VALUES(1,lower(hex(randomblob(16))),0);
                 INSERT INTO collections(id,name) VALUES('unsorted','Unsorted');",
                )
            })?;
            Ok(Self(db))
        })();
        if result.is_err() {
            let _ = fs::remove_file(path);
        }
        result
    }
    pub fn open(path: &Path, read_only: bool) -> Result<Self> {
        let db = Db::open(path, read_only)?;
        check(
            db.one("PRAGMA user_version", &[])? == "1",
            "Unknown schema. Open a supported copy instead.",
        )?;
        let id = db.one("SELECT library_id FROM library WHERE singleton=1", &[])?;
        LibraryId::parse(&id)?;
        Ok(Self(db))
    }
    // Folder checks don't need to read or serialize the user's notes.
    pub fn identity(&self) -> Result<String> {
        self.0.one(
            "SELECT json_object('library',library_id,'revision',revision) FROM library WHERE singleton=1",
            &[],
        )
    }

    pub fn inspect(&self) -> Result<String> {
        self.0.transaction(false, || self.state(false))
    }

    // Read the header and the individual bookmark objects in the same transaction.
    // SQLite need not allocate another copy of all the notes as one JSON array.
    fn state(&self, changed_only: bool) -> Result<String> {
        let mut json = self.0.one(
            "WITH RECURSIVE paths(id,path) AS (
                SELECT id,name FROM collections WHERE parent_id IS NULL
                UNION ALL SELECT c.id,p.path||'/'||c.name FROM collections c JOIN paths p ON c.parent_id=p.id
             )
             SELECT json_object('library',library_id,'revision',revision,
                'collections',(SELECT json_group_array(path) FROM (SELECT path FROM paths ORDER BY path)),
                'folders',(SELECT json_group_array(json_object('id',id,'path',path)) FROM (SELECT id,path FROM paths ORDER BY path)))
             FROM library", &[])?;
        json.pop();
        // Edits and imports never change deletion history. Include these IDs
        // on full loads so the preview can skip conflicts before committing.
        if !changed_only {
            json.push_str(r#","deletedIDs":"#);
            json.push_str(&self.0.one(
                "SELECT json_group_array(id) FROM tombstones WHERE kind='bookmark'",
                &[],
            )?);
        }
        json.push_str(r#","bookmarks":["#);
        let subset = if changed_only { "changes" } else { "all" };
        let mut first = true;
        self.0.visit(include_str!("state.sql"), &[subset], |row| {
            if !first {
                json.push(',');
            }
            first = false;
            json.push_str(std::str::from_utf8(row[0])?);
            Ok(())
        })?;
        json.push_str("]}");
        Ok(json)
    }

    // These operations can't change note text, tags, sources or collections.
    // A batch with every bookmark selected must still omit the unchanged text.
    fn flag_changes(&self) -> Result<String> {
        self.0.one(
            "SELECT json_object('library',library_id,'revision',revision,
               'bookmarks',(SELECT json_group_array(json_object(
                 'id',b.id,'favorite',json(iif(b.favorite,'true','false')),
                 'modified',b.modified,'opened',b.last_opened,'trashed',b.trashed_at,
                 'revision',b.revision))
                 FROM bookmarks b WHERE b.revision=library.revision)) FROM library",
            &[],
        )
    }
    fn collection(&self, path: &str) -> Result<String> {
        check(
            path.split('/').count() <= 32,
            "Choose a shallower collection",
        )?;
        let mut parent = String::new();
        for part in path.split('/') {
            check(
                !part.is_empty()
                    && part.trim() == part
                    && !matches!(part, "." | "..")
                    && !part.chars().any(char::is_control),
                "Use a name for every collection level",
            )?;
            let db = &self.0;
            let key = [parent.as_str(), part];
            let ids = db.rows(
                "SELECT id FROM collections WHERE parent_id IS nullif(?1,'') AND name=?2",
                &key,
            )?;
            parent=match ids.len(){
                0=>db.one("INSERT INTO collections(id,parent_id,name) VALUES(lower(hex(randomblob(16))),nullif(?1,''),?2) RETURNING id",&key)?,
                1=>ids[0][0].clone(),
                _=>return Err("Ambiguous collection".into())
            };
        }
        Ok(parent)
    }
    fn validate_date(&self, date: &str) -> Result<()> {
        check(
            self.0.one(
                "SELECT coalesce(date(?1,'+0 days')=substr(?1,1,10) AND
                (length(?1)=10 OR (?1 GLOB '????-??-??T??:??:??*Z' AND substr(?1,12,2)<'24')),0)",
                &[date],
            )? == "1",
            "Invalid date. Use YYYY-MM-DD or a UTC timestamp.",
        )
    }
    fn save(&self, item: &str, import: bool) -> Result<()> {
        let db = &self.0;
        let values=db.rows("SELECT ?1->>'id',?1->>'url',?1->>'title',?1->>'collection',?1->>'status',?1->>'created',?1->>'opened'
            WHERE (json_type(?1,'$.id') IS NULL OR json_type(?1,'$.id')='text')
              AND json_type(?1,'$.url')='text' AND json_type(?1,'$.title')='text'
              AND json_type(?1,'$.description')='text' AND json_type(?1,'$.notes')='text'
              AND json_type(?1,'$.favorite') IN ('true','false') AND json_type(?1,'$.tags')='array'
              AND json_type(?1,'$.collection')='text' AND json_type(?1,'$.status')='text'",&[item])?;
        let v = values.first().ok_or("Incomplete bookmark")?;
        let BookmarkUrl { value: url, host } = BookmarkUrl::parse(&v[1])?;
        let title = if v[2].trim().is_empty() {
            host
        } else {
            v[2].trim()
        };
        check(
            matches!(v[4].as_str(), "read" | "unread" | "archived"),
            "Unknown reading status",
        )?;
        let edit = !import && !v[0].is_empty();
        let id = if v[0].is_empty() {
            db.one("SELECT lower(hex(randomblob(16)))", &[])?
        } else {
            v[0].clone()
        };
        check(
            id.len() <= 256 && !id.chars().any(char::is_control),
            "Invalid bookmark ID",
        )?;
        check(
            db.one(
                "SELECT count(*) FROM tombstones WHERE kind='bookmark' AND id=?",
                &[&id],
            )? == "0",
            "This ID was deleted",
        )?;
        let collection = self.collection(&v[3])?;
        if import {
            check(
                db.one(
                    "SELECT coalesce(json_type(?1,'$.original'),'null') IN ('text','null')
                AND coalesce(json_type(?1,'$.source'),'null') IN ('text','null')
                AND coalesce(json_type(?1,'$.created'),'null') IN ('text','null')
                AND coalesce(json_type(?1,'$.opened'),'null') IN ('text','null')",
                    &[item],
                )? == "1",
                "Invalid source metadata",
            )?;
            for date in &v[5..] {
                if !date.is_empty() {
                    self.validate_date(date)?;
                }
            }
        }
        let params = [item, &id, url, title, &collection];
        if edit {
            db.rows("DELETE FROM attachments WHERE media_type='image/x-openmarks-icon' AND bookmark_id=?1 AND EXISTS(SELECT 1 FROM bookmarks WHERE id=?1 AND original_url<>?2)", &[&id,url])?;
            db.one("UPDATE bookmarks SET original_url=?3,title=?4,description=?1->>'description',notes_md=?1->>'notes',
                    collection_id=?5,favorite=?1->>'favorite',status=?1->>'status',modified=strftime('%Y-%m-%dT%H:%M:%fZ','now'),
                    revision=(SELECT revision FROM library) WHERE id=?2 AND trashed_at IS NULL RETURNING id",&params)?;
            db.rows("DELETE FROM bookmark_tags WHERE bookmark_id=?", &[&id])?;
        } else {
            db.rows("INSERT INTO bookmarks(id,original_url,title,description,notes_md,collection_id,favorite,status,created,modified,
                    last_opened,source_path,source_md,revision)
                    SELECT ?2,?3,?4,?1->>'description',?1->>'notes',?5,?1->>'favorite',?1->>'status',
                    coalesce(nullif(?6->>'created',''),strftime('%Y-%m-%dT%H:%M:%fZ','now')),strftime('%Y-%m-%dT%H:%M:%fZ','now'),
                    ?6->>'opened',?6->>'source',?6->>'original',revision FROM library",
                    &[item,&id,url,title,&collection,if import{item}else{"{}"}])?;
        }
        for tag in db.rows("SELECT type,value,key FROM json_each(?,'$.tags')", &[item])? {
            check(
                tag[0] == "text"
                    && !tag[1].is_empty()
                    && tag[1].trim() == tag[1]
                    && !tag[1].chars().any(char::is_control),
                "Invalid tag",
            )?;
            db.rows("INSERT INTO tags VALUES(lower(hex(randomblob(16))),?) ON CONFLICT(name) DO NOTHING",&[&tag[1]])?;
            db.rows(
                "INSERT INTO bookmark_tags SELECT ?1,id,?3 FROM tags WHERE name=?2",
                &[&id, &tag[1], &tag[2]],
            )?;
        }
        Ok(())
    }
    // A reviewed change set is all-or-nothing. Retain sources, local usage and
    // attachments on edits. A missing ID is never a request to delete a row.
    fn merge(&self, request: &str) -> Result<()> {
        let db = &self.0;
        let items = db.rows("SELECT value, value->>'id', value->>'trashed' FROM json_each(?1,'$.items')
            WHERE json_type(?1,'$.items')='array' AND type='object'
              AND json_type(value,'$.id')='text' AND json_type(value,'$.trashed') IN ('text','null')", &[request])?;
        check(
            !items.is_empty()
                && items.len().to_string()
                    == db.one("SELECT json_array_length(?,'$.items')", &[request])?,
            "Invalid change set",
        )?;
        let mut seen = std::collections::HashSet::new();
        for item in &items {
            let id = &item[1];
            check(
                !id.is_empty() && seen.insert(id),
                "Missing or repeated bookmark ID",
            )?;
            let edit = !db
                .rows(
                    "UPDATE bookmarks SET trashed_at=NULL WHERE id=? RETURNING id",
                    &[id],
                )?
                .is_empty();
            self.save(&item[0], !edit)?;
            if !item[2].is_empty() {
                self.validate_date(&item[2])?;
                db.rows(
                    "UPDATE bookmarks SET trashed_at=?2 WHERE id=?1",
                    &[id, &item[2]],
                )?;
            }
        }
        Ok(())
    }

    pub fn trial(&self, request: &str) -> Result<String> {
        let input=self.0.one("SELECT json_set(?1,'$.library',library_id,'$.revision',revision) FROM library WHERE revision=0 AND ?1->>'op'='merge'",&[request])?;
        self.apply(&input)
    }
    pub fn apply(&self, request: &str) -> Result<String> {
        self.mutate(request, false)
    }

    pub fn apply_delta(&self, request: &str) -> Result<String> {
        self.mutate(request, true)
    }

    fn mutate(&self, request: &str, delta: bool) -> Result<String> {
        let db = &self.0;
        db.transaction(true,||{
            check(db.one("SELECT json_valid(?)",&[request])?=="1","Invalid JSON")?;
            check(db.one("SELECT count(*) FROM json_tree(?) WHERE type='text' AND instr(value,char(0))>0",&[request])?=="0","NUL characters aren't supported")?;
            let op=db.one("SELECT ?1->>'op'",&[request])?;
            let changed=db.rows("UPDATE library SET revision=revision+1 WHERE revision=?1->>'revision' AND library_id=?1->>'library' AND revision<9007199254740991 RETURNING revision",&[request])?;
            check(!changed.is_empty(),"The library changed. Reopen it before saving.")?;
            match op.as_str(){
                "merge"=>self.merge(request)?,
                "manage"=>self.organize(request)?,
                "save"=>self.save(&db.one("SELECT ?1->'item'",&[request])?,false)?,
                "import"=>{
                    let items=db.rows("SELECT value FROM json_each(?1,'$.items') WHERE json_type(?1,'$.items')='array'",&[request])?;
                    check(!items.is_empty(),"No items to import")?;
                    for item in items{self.save(&item[0],true)?;}
                }
                "favorite"|"trash"|"restore"|"opened"=>{
                    let action=match op.as_str(){
                        "favorite"=>"favorite=1-favorite",
                        "trash"=>"trashed_at=strftime('%Y-%m-%dT%H:%M:%fZ','now')",
                        "restore"=>"trashed_at=NULL",
                        _=>"last_opened=strftime('%Y-%m-%dT%H:%M:%fZ','now')"
                    };
                    let guard=if op=="restore"{"IS NOT NULL"}else{"IS NULL"};
                    let ids=db.rows("SELECT value FROM json_each(?1,'$.ids') WHERE json_type(?1,'$.ids')='array' AND type='text'",&[request])?;
                    check(!ids.is_empty() && ids.len().to_string()==db.one("SELECT json_array_length(?,'$.ids')",&[request])?,"Select bookmarks first")?;
                    let mut seen = std::collections::HashSet::new();
                    check(ids.iter().all(|row| seen.insert(&row[0])), "Select each bookmark only once")?;
                    let sql=format!("UPDATE bookmarks SET {action},modified=strftime('%Y-%m-%dT%H:%M:%fZ','now'),revision=(SELECT revision FROM library)
                            WHERE id=? AND trashed_at {guard} RETURNING id");
                    for id in ids{db.one(&sql,&[&id[0]])?;}
                }
                _=>return Err("Unsupported request".into())
            }
            if op=="manage"{self.state(false)} else if delta && !matches!(op.as_str(), "save" | "import" | "merge") {
                self.flag_changes()
            } else {
                self.state(delta)
            }
        })
    }
}
