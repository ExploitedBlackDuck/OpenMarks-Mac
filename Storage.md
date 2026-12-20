# OpenMarks · Where the library lives

*Proposed storage contract • December 12, 2026*

**Use a local SQLite database for work. Keep independently readable snapshots in a user-selected folder.** If someone chooses only local storage, offer a location they control outside the app's private container. A second copy on the same disk doesn't protect against loss of that disk.

| What | Location and format | Recovery promise |
| --- | --- | --- |
| Live records | One local working database per device, with a stable library ID | Work offline. Never send an open database or its sidecars to file sync. |
| Independent copy | Versioned, closed SQLite files in a user-selected folder with a guide, schema and checksums | Standard SQLite tools can read the saved revision without our app. Keep the last verified generation during replacement. |
| Exchange | Versioned JSON, browser HTML, Markdown and legacy CSV | JSON should round-trip complete records before we call it lossless. Give a field-loss preview for each convenience export. |
| App preferences | Documented local JSON | Recreate view settings elsewhere. Request paths and provider access again. Never add access tokens to portable settings. |
| Derived data | Disposable local index, site icons, previews and retry timestamps | Rebuild offline where possible. Treat user-added images and saved passages as primary data. |

### What a user can take away

For example, a user chooses a folder called My Bookmarks on a local drive. The folder receives a closed file called library-000041.sqlite, its checksum, a recovery guide and a small manifest naming the last verified revision. The live database stays local. After a later change, OpenMarks writes revision 42 beside 41 and confirms it can read the new file before retiring any copy.

Keep three states distinct. **Saved here** means the local transaction committed. **Independent copy verified** means an outside reader can recover the same revision. **Synced** means the destination acknowledged it and the revision was verified. If access is lost, display “Saved here. Your independent copy is two changes behind.” Show affected records, Retry and Choose another folder. A lagging copy fails the full exit requirement until reconciled.

### The data model

The [candidate schema](storage/schema.sql) is executable. It's a reference for the local and independent files. It doesn't define a multi-device merge protocol.

| Table | Invariant |
| --- | --- |
| library | One stable ID, one monotonic local revision. Two devices can independently produce the same number. |
| collections | Stable IDs, parent ID and ordering. Reject cycles and ambiguous paths in the application. Treat Unsorted as a real collection. |
| bookmarks | Stable independent ID, exact original URL, title, description, Markdown body, one collection, favorite flag, status, dates, retained source and revision. URLs are intentionally nonunique. |
| tags and bookmark_tags | Preserve names, association and order. Keep the original spelling. Resolve case or Unicode collisions in a preview. |
| attachments | Store small user-owned files as bytes with type, original filename and digest. Avoid exporting a filename as an unchecked path. Test practical size limits. |
| tombstones | Record deleted IDs separately from reversible Trash. Retain until safe reconciliation. Keep deleted content out of markers. |

Use UTC timestamps for new edits. Preserve date-only source precision without inventing a time. Derive the domain for display. Apply SQLite foreign keys on every connection. Provide a stable field map and a forward migration for each version. Back up before an upgrade. Open a newer unknown schema read-only or decline it without touching the original.

### Migration from the plugin

The 0.2.15 source uses a YAML header and a Markdown body. The reviewed files were src/model.ts, src/storage.ts and src/import-export.ts. The example importer handles only the two synthetic fixtures. The production importer needs a preview and a reversible batch transaction.

1. Read copies of the selected notes. Treat the body as Markdown data. Preserve leading whitespace, unknown properties and relative references. Don't run scripts, follow arbitrary paths or fetch remote URLs.
2. Retain valid source IDs. Generate a new independent ID when one is absent. Map the source identifier separately. Flag conflicting IDs and offer a review. Never collapse distinct IDs on URL equality.
3. Resolve collection paths to IDs and keep ordered tag relationships. Map favorite, status, created and last_opened independently. Retain original source text as provenance. Exclude operational cache fields from the active record.
4. Report missing files, malformed dates, unknown fields, duplicates and unsupported links. Preserve the source as a separate original. Mark imported text as historical after edits. Never let old source overwrite current notes on export.
5. Compare imported counts and expected fields. A second import of unchanged material should add nothing. Offer undo by batch. Do all work on copies until the restore check succeeds.

**Privacy.** Ordinary SQLite and readable JSON expose their contents to anyone who can read those files. Notes, original source, deleted history and URLs may be sensitive. Disclose this before enabling external storage. Keep remote copies off by default. Evaluate opt-in encryption with independently documented recovery before advertising private cloud storage. Explain that original source and retained backups may preserve earlier text.

### Publication and sync

Publish one complete immutable generation at a time. Stage it in the destination. Check its schema, revision, foreign keys, content, attachments and hashes. Close and flush the file. Use a same-filesystem atomic update where available. Where a provider lacks that guarantee, publish a separate completion marker after verification and ignore incomplete generations. Keep a known good revision throughout. A checksum alone can't establish freshness or defend against someone replacing both files.

Start with a single writer. Copy the full library to change providers, verify on a clean device, then disconnect the old location. Defer concurrent editing until there are stable replica IDs, causal change records, idempotent replay, edit-versus-delete handling and stale-device recovery. Never resolve simultaneous edits by wall clock alone. Handle each provider's capabilities independently.

### Evidence and how to reproduce it

Run the following from this project directory with Python 3, PyYAML and a SQLite CLI that supports JSON output and STRICT tables. The samples were checked with Python 3.12.4, PyYAML 6.0.2 and SQLite CLI 3.54.0.

```sh
python3 storage/check_recovery.py
```

The test builds two synthetic plugin notes with the same title and URL. It adds an attachment and a deletion marker, edits one note offline, discards a staged revision before publication and verifies the old one. It then publishes the new revision and reads the isolated single file with the SQLite CLI. All tables matched. An older, structurally intact copy failed comparison to the expected latest revision. The [read-only queries](storage/recover.sql) provide an independent inspection path.

The test simulates a stopped publication. It doesn't demonstrate power-loss durability, concurrent sync, encryption or an actual operating-system switch. It doesn't connect the HTML sample to the database.

SQLite references checked December 12, 2026 include [backup snapshots](https://sqlite.org/backup.html), [write-ahead logs](https://sqlite.org/wal.html), [cross-platform files](https://sqlite.org/onefile.html), [integrity checks](https://sqlite.org/pragma.html#pragma_integrity_check), [foreign keys](https://sqlite.org/foreignkeys.html) and [STRICT tables](https://sqlite.org/stricttables.html).

### December 12 implementation note

The [development build](README.md) now uses schema 1 and a Rust helper. A generation is a new directory named with a library ID digest prefix, revision and random suffix. It contains library.sqlite, schema.sql, recover.sql, Read-me.txt, SHA256SUMS and a final COMPLETE marker with the digest of SHA256SUMS. Skip directories with missing or invalid markers. There’s no shared current pointer or automatic deletion. The results record the local folder and independent-reader trials. The earlier Python example remains a separate reference.
