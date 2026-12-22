//! Passwords on Ubuntu Touch.
//!
//! There is no keychain a confined app may use there, so they are kept in a file of their own in the app's
//! private folder, readable by this user only. What protects them is the confinement (no other confined app
//! can open that folder) and the phone's lock; the file itself is not encrypted, and the app says so where a
//! password is typed. Keeping them apart from the mail means removing an account rewrites one small file.

use crate::error::{MailError, Result};
use serde_json::{json, Value};
use std::fs;
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;
use std::sync::Mutex;

pub struct Secrets {
    path: PathBuf,
    lock: Mutex<()>,
}

impl Secrets {
    pub fn at(path: PathBuf) -> Self {
        Secrets { path, lock: Mutex::new(()) }
    }

    fn read(&self) -> Value {
        fs::read_to_string(&self.path).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_else(|| json!({}))
    }

    /// `{"account": "password"}`, written beside and then moved over, so a full disk never leaves half a file.
    fn change(&self, account: &str, secret: Option<&str>) -> Result<()> {
        let _one = self.lock.lock().unwrap_or_else(|e| e.into_inner());
        let old = self.read();
        let mut entries: Vec<(String, String)> = old.as_object().map(|o| o.iter().filter(|(k, _)| *k != account).filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string()))).collect()).unwrap_or_default();
        entries.extend(secret.map(|s| (account.to_string(), s.to_string())));
        let mut out = json!({});
        for (k, v) in entries {
            out[k.as_str()] = json!(v);
        }
        let tmp = self.path.with_extension("new");
        let write = || -> std::io::Result<()> {
            let _ = fs::remove_file(&tmp);
            let mut f = fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&tmp)?;
            f.write_all(out.to_string().as_bytes())?;
            f.sync_all()?;
            fs::rename(&tmp, &self.path)?;
            fs::set_permissions(&self.path, fs::Permissions::from_mode(0o600))
        };
        write().map_err(|_| MailError::Store("the password could not be saved; the phone may be out of space".into()))
    }

    pub fn put(&self, account: &str, secret: &str) -> Result<()> {
        self.change(account, Some(secret))
    }
    pub fn remove(&self, account: &str) -> Result<()> {
        self.change(account, None)
    }
    pub fn get(&self, account: &str) -> Option<String> {
        let _one = self.lock.lock().unwrap_or_else(|e| e.into_inner());
        self.read()[account].as_str().map(str::to_string)
    }
}
