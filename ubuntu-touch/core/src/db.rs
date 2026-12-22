//! The few calls of SQLite this app needs, on the system's libsqlite3. No crate: the library is already on the phone.

use crate::error::{MailError, Result};
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::ptr;

#[link(name = "sqlite3")]
extern "C" {
    fn sqlite3_open_v2(path: *const c_char, db: *mut *mut c_void, flags: c_int, vfs: *const c_char) -> c_int;
    fn sqlite3_close_v2(db: *mut c_void) -> c_int;
    fn sqlite3_errmsg(db: *mut c_void) -> *const c_char;
    fn sqlite3_busy_timeout(db: *mut c_void, ms: c_int) -> c_int;
    fn sqlite3_exec(db: *mut c_void, sql: *const c_char, cb: *const c_void, arg: *mut c_void, err: *mut *mut c_char) -> c_int;
    fn sqlite3_prepare_v2(db: *mut c_void, sql: *const c_char, n: c_int, stmt: *mut *mut c_void, tail: *mut *const c_char) -> c_int;
    fn sqlite3_finalize(stmt: *mut c_void) -> c_int;
    fn sqlite3_step(stmt: *mut c_void) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut c_void, i: c_int, v: i64) -> c_int;
    fn sqlite3_bind_null(stmt: *mut c_void, i: c_int) -> c_int;
    fn sqlite3_bind_text(stmt: *mut c_void, i: c_int, v: *const c_char, n: c_int, free: isize) -> c_int;
    fn sqlite3_bind_blob(stmt: *mut c_void, i: c_int, v: *const c_void, n: c_int, free: isize) -> c_int;
    fn sqlite3_column_type(stmt: *mut c_void, i: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: *mut c_void, i: c_int) -> i64;
    fn sqlite3_column_blob(stmt: *mut c_void, i: c_int) -> *const c_void;
    fn sqlite3_column_text(stmt: *mut c_void, i: c_int) -> *const c_char;
    fn sqlite3_column_bytes(stmt: *mut c_void, i: c_int) -> c_int;
    fn sqlite3_column_count(stmt: *mut c_void) -> c_int;
    fn sqlite3_last_insert_rowid(db: *mut c_void) -> i64;
    fn sqlite3_changes(db: *mut c_void) -> c_int;
}

const ROW: c_int = 100;
const DONE: c_int = 101;
/// SQLITE_TRANSIENT: SQLite copies what it is given.
const COPY: isize = -1;

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Null,
    Int(i64),
    Text(String),
    Blob(Vec<u8>),
}
impl Value {
    pub fn int(&self) -> i64 {
        if let Value::Int(i) = self { *i } else { 0 }
    }
    pub fn opt_int(&self) -> Option<i64> {
        if let Value::Int(i) = self { Some(*i) } else { None }
    }
    pub fn text(&self) -> String {
        self.opt_text().unwrap_or_default()
    }
    pub fn opt_text(&self) -> Option<String> {
        if let Value::Text(t) = self { Some(t.clone()) } else { None }
    }
}
impl From<i64> for Value {
    fn from(v: i64) -> Self {
        Value::Int(v)
    }
}
impl From<bool> for Value {
    fn from(v: bool) -> Self {
        Value::Int(v as i64)
    }
}
impl From<&str> for Value {
    fn from(v: &str) -> Self {
        Value::Text(v.into())
    }
}
impl From<String> for Value {
    fn from(v: String) -> Self {
        Value::Text(v)
    }
}
impl<T: Into<Value>> From<Option<T>> for Value {
    fn from(v: Option<T>) -> Self {
        v.map(Into::into).unwrap_or(Value::Null)
    }
}

pub struct Db {
    db: *mut c_void,
}
// One owner at a time: the engine keeps its Db behind a mutex.
unsafe impl Send for Db {}

impl Db {
    pub fn open(path: &str) -> Result<Db> {
        let c = CString::new(path).map_err(|_| MailError::Store("bad path".into()))?;
        let mut db = ptr::null_mut();
        // READWRITE | CREATE | FULLMUTEX
        let rc = unsafe { sqlite3_open_v2(c.as_ptr(), &mut db, 0x2 | 0x4 | 0x10000, ptr::null()) };
        let d = Db { db };
        if rc != 0 {
            return Err(d.fail());
        }
        unsafe { sqlite3_busy_timeout(db, 5000) };
        d.batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")?;
        Ok(d)
    }

    fn fail(&self) -> MailError {
        let why = if self.db.is_null() { "it could not be opened".into() } else { unsafe { CStr::from_ptr(sqlite3_errmsg(self.db)) }.to_string_lossy().into_owned() };
        MailError::Store(why)
    }

    pub fn batch(&self, sql: &str) -> Result<()> {
        let c = CString::new(sql).map_err(|_| MailError::Store("bad statement".into()))?;
        match unsafe { sqlite3_exec(self.db, c.as_ptr(), ptr::null(), ptr::null_mut(), ptr::null_mut()) } {
            0 => Ok(()),
            _ => Err(self.fail()),
        }
    }

    fn each(&self, sql: &str, args: &[Value], mut row: impl FnMut(*mut c_void)) -> Result<()> {
        let c = CString::new(sql).map_err(|_| MailError::Store("bad statement".into()))?;
        let mut st = ptr::null_mut();
        if unsafe { sqlite3_prepare_v2(self.db, c.as_ptr(), -1, &mut st, ptr::null_mut()) } != 0 {
            return Err(self.fail());
        }
        for (i, a) in args.iter().enumerate() {
            let i = i as c_int + 1;
            unsafe {
                match a {
                    Value::Null => sqlite3_bind_null(st, i),
                    Value::Int(v) => sqlite3_bind_int64(st, i, *v),
                    Value::Text(t) => sqlite3_bind_text(st, i, t.as_ptr() as *const c_char, t.len() as c_int, COPY),
                    Value::Blob(b) => sqlite3_bind_blob(st, i, b.as_ptr() as *const c_void, b.len() as c_int, COPY),
                };
            }
        }
        let rc = loop {
            match unsafe { sqlite3_step(st) } {
                ROW => row(st),
                rc => break rc,
            }
        };
        let result = if rc == DONE { Ok(()) } else { Err(self.fail()) };
        unsafe { sqlite3_finalize(st) };
        result
    }

    /// Runs a statement; answers how many rows it changed.
    pub fn run(&self, sql: &str, args: &[Value]) -> Result<i64> {
        self.each(sql, args, |_| ())?;
        Ok(unsafe { sqlite3_changes(self.db) } as i64)
    }

    pub fn insert(&self, sql: &str, args: &[Value]) -> Result<i64> {
        self.run(sql, args)?;
        Ok(unsafe { sqlite3_last_insert_rowid(self.db) })
    }

    pub fn rows(&self, sql: &str, args: &[Value]) -> Result<Vec<Vec<Value>>> {
        let mut out = Vec::new();
        self.each(sql, args, |st| {
            let row = (0..unsafe { sqlite3_column_count(st) })
                .map(|i| unsafe {
                    let bytes = |p: *const u8| if p.is_null() { &[][..] } else { std::slice::from_raw_parts(p, sqlite3_column_bytes(st, i) as usize) };
                    match sqlite3_column_type(st, i) {
                        1 => Value::Int(sqlite3_column_int64(st, i)),
                        5 => Value::Null,
                        4 => Value::Blob(bytes(sqlite3_column_blob(st, i) as *const u8).to_vec()),
                        _ => Value::Text(String::from_utf8_lossy(bytes(sqlite3_column_text(st, i) as *const u8)).into_owned()),
                    }
                })
                .collect();
            out.push(row);
        })?;
        Ok(out)
    }

    pub fn one(&self, sql: &str, args: &[Value]) -> Result<Option<Vec<Value>>> {
        Ok(self.rows(sql, args)?.into_iter().next())
    }

    /// All of it or none of it.
    pub fn together<T>(&self, f: impl FnOnce() -> Result<T>) -> Result<T> {
        self.batch("SAVEPOINT s")?;
        match f() {
            Ok(v) => self.batch("RELEASE s").map(|_| v),
            Err(e) => {
                let _ = self.batch("ROLLBACK TO s; RELEASE s");
                Err(e)
            }
        }
    }
}

impl Drop for Db {
    fn drop(&mut self) {
        if !self.db.is_null() {
            unsafe { sqlite3_close_v2(self.db) };
        }
    }
}
