//! Each generation has its own directory. Readers ignore incomplete stages.
use crate::{Result, SCHEMA, Store, check, digest::digest, reserve};
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
};

const FILES: &[(&str, &str)] = &[
    ("schema.sql", SCHEMA),
    ("recover.sql", include_str!("../storage/recover.sql")),
    ("Read-me.txt", include_str!("../storage/Read-me.txt")),
];
fn write_new(path: &Path, data: &str) -> Result<()> {
    let mut f = reserve(path)?;
    f.write_all(data.as_bytes())?;
    f.sync_all()?;
    Ok(())
}
fn manifest(dir: &Path) -> Result<String> {
    let mut sums = String::new();
    for name in ["library.sqlite", "schema.sql", "recover.sql", "Read-me.txt"] {
        let path = dir.join(name);
        check(
            path.symlink_metadata()?.is_file(),
            "Expected a regular file in recovery folder",
        )?;
        let checksum = crate::digest::file_digest(&path)?;
        sums.push_str(&format!("{checksum}  {name}\n"));
    }
    Ok(sums)
}
impl Store {
    fn prefix(&self) -> Result<String> {
        let id = self.0.one("SELECT library_id FROM library", &[])?;
        let rev = self.0.one("SELECT revision FROM library", &[])?;
        Ok(format!(
            "OpenMarks-{}-{rev:0>8}-",
            &digest(crate::LibraryId::parse(&id)?.0.as_bytes())?[..16]
        ))
    }
    /// Verify a complete generation without needing the original database.
    /// Ignore filenames supplied by the manifest. Only hash the fixed schema-1 files.
    pub fn read_copy(dir: &Path) -> Result<String> {
        Self::read_verified(dir, Self::export)
    }
    pub fn inspect_copy(dir: &Path) -> Result<String> {
        Self::read_verified(dir, |copy| {
            copy.validate()?;
            copy.inspect()
        })
    }
    fn read_verified(dir: &Path, read: fn(&Self) -> Result<String>) -> Result<String> {
        let reason =
            "Select a complete OpenMarks generation folder containing library.sqlite and COMPLETE.";
        check(dir.symlink_metadata()?.is_dir(), reason)?;
        for name in ["COMPLETE", "SHA256SUMS"] {
            let meta = dir.join(name).symlink_metadata().map_err(|_| reason)?;
            check(meta.is_file() && meta.len() <= 1024, reason)?;
        }
        for name in [
            "library.sqlite-wal",
            "library.sqlite-shm",
            "library.sqlite-journal",
        ] {
            match dir.join(name).symlink_metadata() {
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => (),
                _ => {
                    return Err(
                        "Choose a closed recovery copy without SQLite sidecar files.".into(),
                    );
                }
            }
        }
        let sums = manifest(dir)?;
        check(
            fs::read_to_string(dir.join("SHA256SUMS"))? == sums
                && fs::read_to_string(dir.join("COMPLETE"))? == digest(sums.as_bytes())?,
            "The recovery copy is incomplete or its checksums don't match.",
        )?;
        let json = read(&Self::open(&dir.join("library.sqlite"), true)?)?;
        check(
            manifest(dir)? == sums,
            "The recovery copy changed while being read. Try again.",
        )?;
        Ok(json)
    }
    fn compare(dir: &Path, expected: &str) -> Result<()> {
        let copy = Self::open(&dir.join("library.sqlite"), true)?;
        check(
            copy.comparison()? == expected,
            "Recovery data differs from the working library",
        )
    }
    pub fn verify(&self, folder: &Path) -> Result<PathBuf> {
        let prefix = self.prefix()?;
        let expected = self.comparison()?;
        for entry in fs::read_dir(folder)? {
            let entry = entry?;
            if !entry.file_name().to_string_lossy().starts_with(&prefix)
                || !entry.file_type()?.is_dir()
            {
                continue;
            }
            let dir = entry.path();
            if Self::read_verified(&dir, Self::comparison).is_ok_and(|value| value == expected) {
                return Ok(dir);
            }
        }
        Err("No matching verified copy is available".into())
    }
    pub fn publish(&self, folder: &Path) -> Result<PathBuf> {
        if let Ok(path) = self.verify(folder) {
            return Ok(path);
        }
        self.stage(folder, || Ok(()))
    }

    fn stage(&self, folder: &Path, before_marker: impl FnOnce() -> Result<()>) -> Result<PathBuf> {
        let expected = self.comparison()?;
        let nonce = self.0.one("SELECT lower(hex(randomblob(8)))", &[])?;
        let dir = folder.join(format!("{}{nonce}", self.prefix()?));
        let mut opt = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            opt.mode(0o700);
        }
        opt.create(&dir)?;

        let db_path = dir.canonicalize()?.join("library.sqlite");
        self.0.rows(
            "VACUUM INTO ?",
            &[db_path.to_str().ok_or("Choose a UTF-8 path")?],
        )?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&db_path, fs::Permissions::from_mode(0o600))?;
        }
        // Windows needs a writable handle for FlushFileBuffers.
        fs::OpenOptions::new()
            .write(true)
            .open(&db_path)?
            .sync_all()?;
        Self::compare(&dir, &expected)?;
        for &(name, text) in FILES {
            write_new(&dir.join(name), text)?;
        }
        let sums = manifest(&dir)?;
        write_new(&dir.join("SHA256SUMS"), &sums)?;
        before_marker()?;
        check(
            self.comparison()? == expected,
            "The library changed during publication. Retry.",
        )?;
        write_new(&dir.join("COMPLETE"), &digest(sums.as_bytes())?)?;
        self.verify(folder)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn destination_lost_before_completion() -> Result<()> {
        let root = std::env::temp_dir().join(format!("om-move-{}", std::process::id()));
        fs::create_dir(&root)?;
        let folder = root.join("copies");
        let away = root.join("removed");
        fs::create_dir(&folder)?;
        let db = Store::create(&root.join("live"))?;
        let old = db.publish(&folder)?;
        let first = db.export()?;
        db.0.script("UPDATE library SET revision=1")?;
        let result = db.stage(&folder, || {
            fs::rename(&folder, &away)?;
            fs::create_dir(&folder)?;
            Ok(())
        });
        assert!(result.is_err());
        assert!(fs::read_dir(&folder)?.next().is_none());
        fs::remove_dir(&folder)?;
        fs::rename(&away, &folder)?;
        assert_eq!(Store::read_copy(&old)?, first);
        assert!(db.verify(&folder).is_err());
        let latest = db.publish(&folder)?;
        assert_eq!(Store::read_copy(&latest)?, db.export()?);
        drop(db);
        fs::remove_dir_all(root)?;
        Ok(())
    }

    #[test]
    fn interruption_preserves_last_verified_copy() -> Result<()> {
        let root = std::env::temp_dir().join(format!("om-stage-{}", std::process::id()));
        fs::create_dir(&root)?;
        let db = Store::create(&root.join("live"))?;
        let old = db.publish(&root)?;
        let first = db.comparison()?;
        db.0.script("UPDATE library SET revision=1")?;
        let mut reached = false;
        assert!(
            db.stage(&root, || {
                reached = true;
                Err("Simulated stop".into())
            })
            .is_err()
        );
        assert!(reached);
        assert!(db.verify(&root).is_err());
        Store::compare(&old, &first)?;
        let new = db.publish(&root)?;
        assert_ne!(old, new);
        assert_eq!(db.verify(&root)?, new);
        drop(db);
        fs::remove_dir_all(root)?;
        Ok(())
    }
}
