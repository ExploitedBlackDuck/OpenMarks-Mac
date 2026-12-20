use crate::{Result, Store, check, digest::digest};
use std::collections::HashSet;

impl Store {
    pub fn attachment(&self, request: &str) -> Result<String> {
        self.0.one(
            "SELECT json_object('name',filename,'hex',hex(content),'sha',sha256) FROM attachments
        WHERE id=?1->>'file' AND bookmark_id=?1->>'id' AND length(content)<=16777216",
            &[request],
        )
    }

    // Export only approved blobs. Don't materialize an entire library to send one file.
    pub fn sync_files(&self, request: &str) -> Result<String> {
        let size = self.0.one(
            "SELECT coalesce(sum(length(content)),0) FROM attachments WHERE id IN
               (SELECT value FROM json_each(?1))",
            &[request],
        )?;
        check(
            size.parse::<u64>()? <= 24 * 1024 * 1024,
            "Choose fewer files for sync",
        )?;
        self.0.one(
            "SELECT json_group_array(json_object('id',id,'hex',hex(content)))
            FROM attachments WHERE id IN (SELECT value FROM json_each(?1))
            AND media_type<>'image/x-openmarks-icon'",
            &[request],
        )
    }

    pub(crate) fn organize(&self, request: &str) -> Result<()> {
        let db = &self.0;
        let kind = db.one("SELECT ?1->>'action'", &[request])?;
        let touch = "UPDATE bookmarks SET modified=strftime('%Y-%m-%dT%H:%M:%fZ','now'),revision=(SELECT revision FROM library) WHERE id=? RETURNING id";
        match kind.as_str() {
            "bulk" | "combine" => {
                let edits=db.rows("SELECT value,value->>'id' FROM json_each(?1,'$.items') WHERE type='object' AND json_type(?1,'$.items')='array'",&[request])?;
                let mut seen = HashSet::new();
                check(
                    !edits.is_empty()
                        && edits.len().to_string()
                            == db.one("SELECT json_array_length(?1,'$.items')", &[request])?,
                    "Choose bookmarks to edit",
                )?;
                for item in &edits {
                    check(
                        !item[1].is_empty() && seen.insert(&item[1]),
                        "Missing or repeated bookmark",
                    )?;
                    self.save(&item[0], false)?;
                }
                if kind == "combine" {
                    check(edits.len() == 1, "Choose a single original")?;
                    let keep = &edits[0][1];
                    let others = db.rows(
                        "SELECT value FROM json_each(?1,'$.ids') WHERE type='text'",
                        &[request],
                    )?;
                    check(!others.is_empty(), "Choose duplicate records")?;
                    for id in others {
                        check(id[0] != *keep, "Can't remove the retained item")?;
                        db.one("UPDATE bookmarks SET trashed_at=strftime('%Y-%m-%dT%H:%M:%fZ','now'),modified=strftime('%Y-%m-%dT%H:%M:%fZ','now'),revision=(SELECT revision FROM library) WHERE id=?1 AND trashed_at IS NULL AND original_url=(SELECT original_url FROM bookmarks WHERE id=?2) RETURNING id",&[&id[0],keep])?;
                        db.rows("INSERT INTO attachments SELECT lower(hex(randomblob(16))),?2,filename,media_type,sha256,content FROM attachments WHERE bookmark_id=?1 AND media_type<>'image/x-openmarks-icon' AND sha256 NOT IN (SELECT sha256 FROM attachments WHERE bookmark_id=?2)",&[&id[0],keep])?;
                    }
                }
            }
            "tag" => {
                let old = db.one("SELECT id FROM tags WHERE name=?1->>'before'", &[request])?;
                let name = db.one(
                    "SELECT ?1->>'after' WHERE json_type(?1,'$.after')='text'",
                    &[request],
                )?;
                check(
                    name.trim() == name
                        && !name.chars().any(char::is_control)
                        && !name.contains(','),
                    "Choose a simple tag name",
                )?;
                db.rows("UPDATE bookmarks SET modified=strftime('%Y-%m-%dT%H:%M:%fZ','now'),revision=(SELECT revision FROM library) WHERE id IN (SELECT bookmark_id FROM bookmark_tags WHERE tag_id=?)",&[&old])?;
                if !name.is_empty() {
                    if let Some(found) = db
                        .rows("SELECT id FROM tags WHERE name=?", &[&name])?
                        .first()
                    {
                        check(found[0] != old, "Choose a different tag")?;
                        db.rows(
                            "UPDATE OR IGNORE bookmark_tags SET tag_id=?2 WHERE tag_id=?1",
                            &[&old, &found[0]],
                        )?;
                    } else {
                        db.rows("UPDATE tags SET name=?2 WHERE id=?1", &[&old, &name])?;
                        return Ok(());
                    }
                }
                db.rows("DELETE FROM bookmark_tags WHERE tag_id=?", &[&old])?;
                db.rows("DELETE FROM tags WHERE id=?", &[&old])?;
            }
            "purge" | "syncPatch" => {
                if kind == "syncPatch"
                    && db.one("SELECT json_array_length(?1,'$.items')", &[request])? != "0"
                {
                    self.merge(request)?;
                }
                if kind == "syncPatch" {
                    // Apply files and bookmark edits in the same SQLite transaction.
                    let additions = db.rows(
                        "SELECT value FROM json_each(?1,'$.incoming') WHERE type='object'",
                        &[request],
                    )?;
                    check(
                        additions.len().to_string()
                            == db.one(
                                "SELECT coalesce(json_array_length(?1,'$.incoming'),0)",
                                &[request],
                            )?,
                        "Invalid file changes",
                    )?;
                    for file in &additions {
                        let attach=db.one("SELECT json_object('action','attach','hex',?1->>'hex','name',?1->>'name','type',?1->>'type','id',?1->>'id') WHERE ?1->>'type'<>'image/x-openmarks-icon'", &[&file[0]])?;
                        self.organize(&attach)?;
                    }
                    if !additions.is_empty()
                        && db.one("SELECT json_array_length(?1,'$.ids')", &[request])? == "0"
                    {
                        return Ok(());
                    }
                }
                let ids=db.rows("SELECT value FROM json_each(?1,'$.ids') WHERE type='text' AND json_type(?1,'$.ids')='array'",&[request])?;
                check(
                    !ids.is_empty()
                        && ids.len().to_string()
                            == db.one("SELECT json_array_length(?1,'$.ids')", &[request])?,
                    "Choose trashed bookmarks",
                )?;
                for id in ids {
                    db.one(
                        "DELETE FROM bookmarks WHERE id=? AND trashed_at IS NOT NULL RETURNING id",
                        &[&id[0]],
                    )?;
                    db.rows("INSERT INTO tombstones SELECT 'bookmark',?,strftime('%Y-%m-%dT%H:%M:%fZ','now'),revision FROM library",&[&id[0]])?;
                }
                db.script("DELETE FROM tags WHERE id NOT IN (SELECT tag_id FROM bookmark_tags)")?;
            }
            "attach" | "detach" => {
                let id = db.one(
                    "SELECT id FROM bookmarks WHERE id=?1->>'id' AND trashed_at IS NULL",
                    &[request],
                )?;
                if kind == "detach" {
                    db.one("DELETE FROM attachments WHERE id=?1->>'file' AND bookmark_id=?2 RETURNING id",&[request,&id])?;
                } else {
                    let name = db.one("SELECT ?1->>'name'", &[request])?;
                    let mime = db.one("SELECT ?1->>'type'", &[request])?;
                    check(
                        !name.is_empty()
                            && !name.contains(['/', '\\'])
                            && !name.chars().any(char::is_control)
                            && !matches!(name.as_str(), "." | ".."),
                        "Invalid filename",
                    )?;
                    let mut sha = String::new();
                    db.visit("SELECT unhex(?1->>'hex') WHERE json_type(?1,'$.hex')='text' AND length(?1->>'hex')<=33554432 AND unhex(?1->>'hex') IS NOT NULL",&[request],|row|{
                        if mime=="text/x-openmarks-snapshot" {
                            check(row[0].len()<=2_097_152 && !std::str::from_utf8(row[0])?.contains('\0'),"Invalid snapshot text")?;
                        }
                        if mime=="image/x-openmarks-icon"{check(row[0].len()<=32768,"Icon too large")?;}
                        sha=digest(row[0])?;Ok(())
                    })?;
                    check(!sha.is_empty(), "Choose a file up to 16 MiB")?;
                    if mime == "image/x-openmarks-icon" {
                        db.rows("DELETE FROM attachments WHERE bookmark_id=? AND media_type='image/x-openmarks-icon'",&[&id])?;
                    }
                    db.rows("INSERT INTO attachments VALUES(lower(hex(randomblob(16))),?1,?2,?3,?4,unhex(?5->>'hex'))",&[&id,&name,&mime,&sha,request])?;
                }
                db.one(touch, &[&id])?;
            }
            _ => return Err("Unsupported library change".into()),
        }
        Ok(())
    }
}
