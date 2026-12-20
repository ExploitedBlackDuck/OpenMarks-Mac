//! SQLite FFI. SQLite owns each connection and prepared statement.
//! SQL is internal. Bind all external text, including filenames, as parameters.
use crate::Result;
use std::{
    ffi::{CStr, CString, c_char, c_int, c_void},
    path::Path,
    ptr,
};

type Handle = *mut c_void;
#[cfg_attr(windows, link(name = "sqlite3", kind = "raw-dylib"))]
#[cfg_attr(not(windows), link(name = "sqlite3"))]
unsafe extern "C" {
    fn sqlite3_open_v2(
        name: *const c_char,
        db: *mut Handle,
        flags: c_int,
        vfs: *const c_char,
    ) -> c_int;
    fn sqlite3_close(db: Handle) -> c_int;
    fn sqlite3_errmsg(db: Handle) -> *const c_char;
    fn sqlite3_exec(
        db: Handle,
        sql: *const c_char,
        callback: Option<
            unsafe extern "C" fn(Handle, c_int, *mut *mut c_char, *mut *mut c_char) -> c_int,
        >,
        arg: Handle,
        err: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_prepare_v2(
        db: Handle,
        sql: *const c_char,
        len: c_int,
        stmt: *mut Handle,
        tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_bind_text(
        stmt: Handle,
        index: c_int,
        value: *const c_char,
        len: c_int,
        free: Option<unsafe extern "C" fn(Handle)>,
    ) -> c_int;
    fn sqlite3_step(stmt: Handle) -> c_int;
    fn sqlite3_finalize(stmt: Handle) -> c_int;
    fn sqlite3_column_count(stmt: Handle) -> c_int;
    fn sqlite3_column_text(stmt: Handle, col: c_int) -> *const u8;
    fn sqlite3_column_blob(stmt: Handle, col: c_int) -> *const c_void;
    fn sqlite3_column_bytes(stmt: Handle, col: c_int) -> c_int;
    fn sqlite3_column_type(stmt: Handle, col: c_int) -> c_int;
}
pub struct Db(Handle);
struct Statement(Handle);
impl Drop for Statement {
    fn drop(&mut self) {
        unsafe {
            sqlite3_finalize(self.0);
        }
    }
}
impl Drop for Db {
    fn drop(&mut self) {
        unsafe {
            sqlite3_close(self.0);
        }
    }
}
impl Db {
    pub fn open(path: &Path, read_only: bool) -> Result<Self> {
        // macOS /var and /tmp are symlinks. Resolve the directory only.
        let path = std::path::absolute(path)?;
        let path = path
            .parent()
            .ok_or("Missing directory")?
            .canonicalize()?
            .join(path.file_name().ok_or("Missing filename")?);
        let path = CString::new(path.to_str().ok_or("Use a UTF-8 path")?)?;
        Self::connect(path, 0x0100_0000 | if read_only { 1 } else { 2 })
    }
    pub fn memory() -> Result<Self> {
        Self::connect(CString::new(":memory:")?, 6)
    }
    fn connect(path: CString, flags: c_int) -> Result<Self> {
        let mut handle = ptr::null_mut();
        let code = unsafe { sqlite3_open_v2(path.as_ptr(), &mut handle, flags, ptr::null()) };
        if handle.is_null() {
            return Err("SQLite couldn't allocate a connection".into());
        }
        let db = Self(handle);
        db.check(code)?;
        db.script("PRAGMA busy_timeout=2000; PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY; PRAGMA secure_delete=ON;")?;
        Ok(db)
    }
    fn check(&self, code: c_int) -> Result<()> {
        if code != 0 {
            let msg = unsafe { CStr::from_ptr(sqlite3_errmsg(self.0)) }.to_string_lossy();
            return Err(format!("SQLite error {code}: {msg}").into());
        }
        Ok(())
    }
    pub fn script(&self, sql: &str) -> Result<()> {
        let text = CString::new(sql)?;
        self.check(unsafe {
            sqlite3_exec(
                self.0,
                text.as_ptr(),
                None,
                ptr::null_mut(),
                ptr::null_mut(),
            )
        })
    }
    /// Slices borrow this statement until the callback returns. No reference to
    /// SQLite memory can survive a step or finalization. SQL NULL maps to [].
    pub fn visit(
        &self,
        sql: &str,
        args: &[&str],
        mut consume: impl FnMut(&[&[u8]]) -> Result<()>,
    ) -> Result<()> {
        let sql = CString::new(sql)?;
        let mut stmt = ptr::null_mut();
        self.check(unsafe {
            sqlite3_prepare_v2(self.0, sql.as_ptr(), -1, &mut stmt, ptr::null_mut())
        })?;
        if stmt.is_null() {
            return Err("Missing statement".into());
        }
        let stmt = Statement(stmt);
        // SQLITE_STATIC is safe here. Parameters stay borrowed until stmt is finalized.
        for (i, value) in args.iter().enumerate() {
            self.check(unsafe {
                sqlite3_bind_text(
                    stmt.0,
                    (i + 1).try_into()?,
                    value.as_ptr().cast(),
                    value.len().try_into()?,
                    None,
                )
            })?;
        }
        let columns = unsafe { sqlite3_column_count(stmt.0) };
        loop {
            match unsafe { sqlite3_step(stmt.0) } {
                101 => return Ok(()),
                100 => {
                    let mut row: Vec<&[u8]> = Vec::with_capacity(columns as usize);
                    for col in 0..columns {
                        let ty = unsafe { sqlite3_column_type(stmt.0, col) };
                        if ty == 5 {
                            row.push(&[]);
                            continue;
                        }
                        // Never convert a blob through UTF-8. A zero-length SQLite
                        // blob may have a null pointer, which isn't a Rust slice.
                        let data = if ty == 4 {
                            unsafe { sqlite3_column_blob(stmt.0, col).cast::<u8>() }
                        } else {
                            unsafe { sqlite3_column_text(stmt.0, col) }
                        };
                        let len = unsafe { sqlite3_column_bytes(stmt.0, col) } as usize;
                        if data.is_null() {
                            if ty == 4 && len == 0 {
                                row.push(&[]);
                                continue;
                            }
                            return Err("SQLite couldn't read a value".into());
                        }
                        // Each column is read once in its chosen representation.
                        row.push(unsafe { std::slice::from_raw_parts(data, len) });
                    }
                    consume(&row)?;
                }
                code => {
                    self.check(code)?;
                    return Err("Unexpected SQLite result".into());
                }
            }
        }
    }
    pub fn rows(&self, sql: &str, args: &[&str]) -> Result<Vec<Vec<String>>> {
        let mut rows = vec![];
        self.visit(sql, args, |columns| {
            let mut row = Vec::with_capacity(columns.len());
            for bytes in columns {
                row.push(std::str::from_utf8(bytes)?.to_owned());
            }
            rows.push(row);
            Ok(())
        })?;
        Ok(rows)
    }
    pub fn one(&self, sql: &str, args: &[&str]) -> Result<String> {
        let mut rows = self.rows(sql, args)?;
        if rows.len() != 1 || rows[0].len() != 1 {
            return Err("Expected exactly one result".into());
        }
        Ok(rows.remove(0).remove(0))
    }
    pub fn transaction<T>(&self, write: bool, work: impl FnOnce() -> Result<T>) -> Result<T> {
        self.script(if write { "BEGIN IMMEDIATE" } else { "BEGIN" })?;
        let result = work().and_then(|value| {
            self.script("COMMIT")?;
            Ok(value)
        });
        if result.is_err() {
            let _ = self.script("ROLLBACK");
        }
        result
    }
}
