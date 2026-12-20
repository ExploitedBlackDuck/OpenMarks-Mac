//! Lossless JSON exchange uses schema column names. No input selects SQL identifiers.
use crate::{Result, Store, check, db::Db, digest::digest};

const TABLES: &[(&str, &str)] = &[
    ("library", "singleton library_id revision"),
    ("collections", "id parent_id name position"),
    (
        "bookmarks",
        "id original_url title description notes_md collection_id favorite status created modified last_opened trashed_at source_path source_md revision",
    ),
    ("tags", "id name"),
    ("bookmark_tags", "bookmark_id tag_id position"),
    (
        "attachments",
        "id bookmark_id filename media_type sha256 content",
    ),
    ("tombstones", "kind id deleted_at revision"),
];

impl Store {
    pub(crate) fn validate(&self) -> Result<()> {
        let db = &self.0;
        check(
            db.one("PRAGMA integrity_check", &[])? == "ok"
                && db.rows("PRAGMA foreign_key_check", &[])?.is_empty(),
            "Library integrity check failed",
        )?;
        let id = db.one("SELECT library_id FROM library WHERE singleton=1", &[])?;
        crate::LibraryId::parse(&id)?;
        check(db.one("SELECT length(library_id)>0 AND revision BETWEEN 0 AND 9007199254740991 FROM library",&[])?=="1","Invalid library identity or revision")?;
        check(db.rows("SELECT 1 FROM bookmarks WHERE revision>(SELECT revision FROM library)
            OR id IN (SELECT id FROM tombstones WHERE kind='bookmark')
            UNION ALL SELECT 1 FROM tombstones WHERE revision NOT BETWEEN 1 AND (SELECT revision FROM library)
            UNION ALL SELECT 1 FROM collections GROUP BY parent_id,name HAVING count(*)>1
            UNION ALL SELECT 1 FROM collections WHERE name LIKE '%/%' OR trim(name)<>name OR length(id)=0",&[])?.is_empty(),"Invalid revision, deletion marker or collection")?;
        check(
            db.one(
                "WITH RECURSIVE tree(id,depth) AS (
          SELECT id,1 FROM collections WHERE parent_id IS NULL UNION ALL
          SELECT c.id,t.depth+1 FROM collections c JOIN tree t ON c.parent_id=t.id WHERE depth<32
        ) SELECT (SELECT count(*) FROM tree)=count(*) FROM collections",
                &[],
            )? == "1",
            "Cyclic or deeply nested collection",
        )?;
        for row in db.rows(
            "SELECT original_url,id,created,modified,last_opened,trashed_at FROM bookmarks",
            &[],
        )? {
            crate::check_url(&row[0])?;
            check(
                !row[1].is_empty() && row[1].len() <= 256 && !row[1].chars().any(char::is_control),
                "Invalid bookmark ID",
            )?;
            for date in &row[2..4] {
                self.validate_date(date)?;
            }
            for date in &row[4..] {
                if !date.is_empty() {
                    self.validate_date(date)?;
                }
            }
        }
        for row in db.rows("SELECT deleted_at FROM tombstones", &[])? {
            self.validate_date(&row[0])?;
        }
        db.visit(
            "SELECT content,lower(sha256) FROM attachments",
            &[],
            |row| {
                check(
                    digest(row[0])?.as_bytes() == row[1],
                    "An attachment failed its checksum",
                )
            },
        )
    }

    pub fn export(&self) -> Result<String> {
        self.serialize(true)
    }

    // Compare a digest for each ordered metadata row, including note text and
    // attachment checksums. Each side independently hashes its blobs in validate().
    pub(crate) fn comparison(&self) -> Result<String> {
        self.serialize(false)
    }

    fn serialize(&self, include_content: bool) -> Result<String> {
        self.0.transaction(false, || {
            self.validate()?;
            let mut json = r#"{"format":"openmarks","version":1"#.to_owned();
            for &(table, fields) in TABLES {
                let projection = fields
                    .split(' ')
                    .filter(|f| *f != "content")
                    .map(|f| format!("'{f}',{f}"))
                    .collect::<Vec<_>>()
                    .join(",");
                let blob = if include_content && table == "attachments" {
                    ",content"
                } else {
                    ""
                };
                let query = format!(
                    "SELECT json_object({projection}){blob} FROM {table} ORDER BY {}",
                    if table == "bookmark_tags" {
                        "bookmark_id,tag_id"
                    } else if table == "tombstones" {
                        "kind,id"
                    } else if table == "library" {
                        "singleton"
                    } else {
                        "id"
                    }
                );
                json.push_str(&format!(",\"{table}\":["));
                let mut first = true;
                self.0.visit(&query, &[], |row| {
                    if !first {
                        json.push(',');
                    }
                    first = false;
                    let metadata = std::str::from_utf8(row[0])?;
                    if !include_content {
                        // Avoid holding two full libraries of long notes during verification.
                        json.push('"');
                        json.push_str(&digest(metadata.as_bytes())?);
                        json.push('"');
                        return Ok(());
                    }
                    json.push_str(metadata);
                    if let Some(content) = row.get(1) {
                        json.pop();
                        json.push_str(r#","content":""#);
                        const HEX: &[u8] = b"0123456789ABCDEF";
                        json.try_reserve(2 * content.len() + 2)?;
                        for &byte in *content {
                            json.push(HEX[(byte >> 4) as usize] as char);
                            json.push(HEX[(byte & 15) as usize] as char);
                        }
                        json.push_str(r#""}"#);
                    }
                    Ok(())
                })?;
                json.push(']');
            }
            json.push('}');
            Ok(json)
        })
    }

    pub fn restore(&self, json: &str) -> Result<String> {
        self.restore_into_empty(json, false)
    }

    /// Compare canonical records, including attachment bytes, without returning them to the UI.
    pub fn archive_report(&self) -> Result<String> {
        let hash = digest(self.comparison()?.as_bytes())?;
        self.0.one(
            "SELECT json_object('library',library_id,'revision',revision,
                'count',(SELECT count(*) FROM bookmarks),
                'trash',(SELECT count(*) FROM bookmarks WHERE trashed_at IS NOT NULL),
                'files',(SELECT count(*) FROM attachments),'digest',?) FROM library",
            &[&hash],
        )
    }

    /// Restore into a disposable database and return just the preview counts.
    /// This runs all the same validation as the final restore.
    pub fn stage_restore(&self, json: &str) -> Result<String> {
        self.restore_into_empty(json, true)
    }

    fn restore_into_empty(&self, json: &str, summary: bool) -> Result<String> {
        let db = &self.0;
        const EMPTY: &str = "SELECT revision=0 AND NOT EXISTS(SELECT 1 FROM bookmarks)
            AND NOT EXISTS(SELECT 1 FROM tombstones) AND NOT EXISTS(SELECT 1 FROM tags)
            AND (SELECT count(*) FROM collections)=1 FROM library";
        // Request scalar atoms only. Retrieving each container's 'value' would
        // rebuild the entire document, then each array and every row.
        const WALK: &str = "SELECT id,parent,key,type,atom,
            CASE WHEN type='integer' THEN typeof(atom) END FROM json_tree(?)";
        const SUMMARY: &str = "SELECT json_object('library',library_id,'revision',revision,
            'count',(SELECT count(*) FROM bookmarks),
            'trash',(SELECT count(*) FROM bookmarks WHERE trashed_at IS NOT NULL)) FROM library";
        db.transaction(true, || {
            check(db.one(EMPTY, &[])? == "1", "Restore needs a new library")?;
            let mut payloads = Payloads::default();
            let compact = payloads.compact(json);
            let json = compact.as_deref().unwrap_or(json);
            check(
                !json.contains('\0') && db.one("SELECT json_valid(?)", &[json])? == "1",
                "Invalid JSON exchange file",
            )?;
            db.script(
                "PRAGMA defer_foreign_keys=ON; DELETE FROM collections; DELETE FROM library;",
            )?;
            let mut exchange = Exchange::default();
            db.visit(WALK, &[json], |row| {
                if row[3] == b"text" {
                    payloads.strings += 1;
                    if payloads
                        .saved
                        .front()
                        .is_some_and(|(pos, _)| *pos == payloads.strings)
                    {
                        check(row[4].is_empty(), "Invalid payload position")?;
                        let (_, value) = payloads.saved.pop_front().ok_or("Missing payload")?;
                        return exchange.consume(
                            db,
                            &[row[0], row[1], row[2], row[3], value.as_bytes(), row[5]],
                        );
                    }
                }
                exchange.consume(db, row)
            })?;
            check(payloads.saved.is_empty(), "Incomplete payloads")?;
            check(
                exchange.record.is_none() && exchange.seen.len() == TABLES.len() + 2,
                "Incomplete exchange document",
            )?;
            self.validate()?;
            if summary {
                db.one(SUMMARY, &[])
            } else {
                self.state(false)
            }
        })
    }
}

// Avoid copying multi-megabyte hex strings into SQLite's JSON parse tree.
// Only remove plain ASCII hex between unescaped quotes. Keep both delimiters
// so SQLite still validates the original structure. json_tree walks values in
// document order; keys aren't atoms. Never interpret a user string as a token.
#[derive(Default)]
struct Payloads<'a> {
    strings: usize,
    saved: std::collections::VecDeque<(usize, &'a str)>,
}

impl<'a> Payloads<'a> {
    fn compact(&mut self, source: &'a str) -> Option<String> {
        const MIN: usize = 1024 * 1024;
        if source.len() < MIN {
            return None;
        }
        let bytes = source.as_bytes();
        let (mut cursor, mut start, mut ordinal) = (0, 0, 0);
        let mut output = String::new();
        while cursor < bytes.len() {
            if bytes[cursor] != b'"' {
                cursor += 1;
                continue;
            }
            cursor += 1;
            let first = cursor;
            while cursor < bytes.len() && bytes[cursor] != b'"' {
                cursor += if bytes[cursor] == b'\\' { 2 } else { 1 };
            }
            if cursor >= bytes.len() {
                break;
            }
            let end = cursor;
            cursor += 1;
            while cursor < bytes.len() && bytes[cursor].is_ascii_whitespace() {
                cursor += 1;
            }
            if bytes.get(cursor) == Some(&b':') {
                continue;
            }
            ordinal += 1;
            if end - first >= MIN && bytes[first..end].iter().all(u8::is_ascii_hexdigit) {
                output.push_str(&source[start..first]);
                self.saved.push_back((ordinal, &source[first..end]));
                start = end;
            }
        }
        if start == 0 {
            return None;
        }
        output.push_str(&source[start..]);
        Some(output)
    }
}

// SQLite handles JSON syntax and string decoding. Keep one record at a time,
// linking children to their parent IDs without assuming any particular numbering.
#[derive(Default)]
struct Exchange {
    root: Option<String>,
    seen: std::collections::HashSet<String>,
    table: Option<(&'static str, &'static str)>,
    array: String,
    record: Option<String>,
    values: std::collections::HashMap<String, Option<String>>,
}

impl Exchange {
    fn consume(&mut self, db: &Db, row: &[&[u8]]) -> Result<()> {
        use std::str::from_utf8;
        let (id, parent, key, kind) = (
            from_utf8(row[0])?,
            from_utf8(row[1])?,
            from_utf8(row[2])?,
            from_utf8(row[3])?,
        );
        if parent.is_empty() {
            check(
                self.root.is_none() && kind == "object",
                "Expected an exchange object",
            )?;
            self.root = Some(id.to_owned());
        } else if self.root.as_deref() == Some(parent) {
            check(self.record.is_none(), "Incomplete exchange record")?;
            check(
                self.seen.insert(key.to_owned()),
                "Duplicate top-level field",
            )?;
            self.table = None;
            match key {
                "format" => check(
                    kind == "text" && row[4] == b"openmarks",
                    "Unknown exchange format",
                )?,
                "version" => check(
                    kind == "integer" && row[4] == b"1",
                    "Unknown exchange version",
                )?,
                _ => {
                    let table = TABLES
                        .iter()
                        .find(|t| t.0 == key)
                        .ok_or("Unknown exchange table")?;
                    check(kind == "array", "Expected an array of records")?;
                    self.table = Some(*table);
                    self.array = id.to_owned();
                }
            }
        } else if self.table.is_some() && parent == self.array {
            check(self.record.is_none(), "Incomplete exchange record")?;
            check(kind == "object", "Expected a record")?;
            self.record = Some(id.to_owned());
        } else {
            check(
                self.record.as_deref() == Some(parent),
                "Unexpected nested exchange value",
            )?;
            let (_, fields) = self.table.ok_or("Missing exchange table")?;
            check(
                fields.split(' ').any(|f| f == key) && !self.values.contains_key(key),
                "Duplicate or unknown exchange field",
            )?;
            let valid = match key {
                "revision" | "position" | "singleton" | "favorite" => {
                    kind == "integer" && row[5] == b"integer"
                }
                "parent_id" | "last_opened" | "trashed_at" | "source_path" | "source_md" => {
                    matches!(kind, "text" | "null")
                }
                _ => kind == "text",
            };
            check(valid, "Incorrect exchange field type")?;
            let value = from_utf8(row[4])?;
            check(!value.contains('\0'), "NUL characters aren't supported")?;
            let value = (kind != "null").then_some(value);
            // The exported attachment payload is the last field. Bind it
            // straight from SQLite, without cloning a large hexadecimal string.
            if self.values.len() + 1 == fields.split(' ').count() {
                self.insert(db, key, value)?;
                self.record = None;
                self.values.clear();
            } else {
                self.values.insert(key.to_owned(), value.map(str::to_owned));
            }
        }
        Ok(())
    }

    fn insert(&self, db: &Db, key: &str, last: Option<&str>) -> Result<()> {
        let (table, fields) = self.table.ok_or("Missing exchange table")?;
        let mut args = Vec::new();
        let mut slots = Vec::new();
        for field in fields.split(' ') {
            let value = if field == key {
                last
            } else {
                self.values
                    .get(field)
                    .ok_or("Missing exchange field")?
                    .as_deref()
            };
            match value {
                None => slots.push("NULL"),
                Some(value) => {
                    args.push(value);
                    slots.push(if field == "content" { "unhex(?)" } else { "?" });
                }
            }
        }
        // Identifiers come only from TABLES. Bind every input value.
        db.rows(
            &format!(
                "INSERT INTO {table} ({}) VALUES ({})",
                fields.replace(' ', ","),
                slots.join(",")
            ),
            &args,
        )?;
        Ok(())
    }
}
