//! What is kept on the phone between runs: accounts (never their passwords), folders, messages, the changes
//! still to be made on the server, and what is waiting to be sent.

use crate::client::{Fetched, DELETED, FLAGGED, SEEN};
use crate::db::{Db, Value};
use crate::envelope::EmailAddress;
use crate::error::Result;
use crate::net::Endpoint;
use crate::providers::Security;
use crate::structure::BodyPart;
use serde_json::{json, Value as Json};

const SCHEMA: &str = "
CREATE TABLE account(id TEXT PRIMARY KEY, email TEXT NOT NULL, name TEXT NOT NULL, provider TEXT NOT NULL, label TEXT NOT NULL,
  imap_host TEXT NOT NULL, imap_port INTEGER NOT NULL, imap_security TEXT NOT NULL, username TEXT NOT NULL,
  smtp_host TEXT, smtp_port INTEGER, smtp_security TEXT, last_sync INTEGER NOT NULL DEFAULT 0, error TEXT, added INTEGER NOT NULL);
CREATE TABLE mailbox(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE, raw TEXT NOT NULL, name TEXT NOT NULL,
  role TEXT NOT NULL, uid_validity INTEGER NOT NULL DEFAULT 0, floor INTEGER NOT NULL DEFAULT 0, complete INTEGER NOT NULL DEFAULT 0, UNIQUE(account, raw));
CREATE TABLE message(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
  mailbox INTEGER NOT NULL REFERENCES mailbox(id) ON DELETE CASCADE, uid INTEGER NOT NULL, moved_to INTEGER, flags INTEGER NOT NULL, date INTEGER NOT NULL,
  subject TEXT NOT NULL, from_name TEXT, from_address TEXT, people TEXT NOT NULL, message_id TEXT, refs TEXT NOT NULL, parts TEXT NOT NULL,
  has_body INTEGER NOT NULL DEFAULT 0, text TEXT, html TEXT, preview TEXT NOT NULL DEFAULT '', l_subject TEXT NOT NULL, l_from TEXT NOT NULL, l_to TEXT NOT NULL, l_text TEXT NOT NULL DEFAULT '', UNIQUE(mailbox, uid));
CREATE INDEX message_by_date ON message(mailbox, date);
CREATE INDEX message_moved ON message(moved_to) WHERE moved_to IS NOT NULL;
CREATE TABLE picture(message INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE, cid TEXT NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY(message, cid));
CREATE TABLE op(id INTEGER PRIMARY KEY, token INTEGER NOT NULL, account TEXT NOT NULL, message INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE,
  kind TEXT NOT NULL, add_flags INTEGER NOT NULL DEFAULT 0, remove_flags INTEGER NOT NULL DEFAULT 0, dest INTEGER, dest_role TEXT, origin INTEGER,
  due INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, done INTEGER NOT NULL DEFAULT 0);
CREATE INDEX op_message ON op(message) WHERE done = 0;
CREATE TABLE outgoing(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE, state TEXT NOT NULL, to_ TEXT NOT NULL, cc TEXT NOT NULL,
  bcc TEXT NOT NULL, subject TEXT NOT NULL, text TEXT NOT NULL, in_reply_to TEXT, refs TEXT NOT NULL, source INTEGER, kind TEXT NOT NULL, message_id TEXT,
  tz INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0, attempts INTEGER NOT NULL DEFAULT 0, error TEXT, updated INTEGER NOT NULL);
CREATE TABLE attachment(id INTEGER PRIMARY KEY, outgoing INTEGER NOT NULL REFERENCES outgoing(id) ON DELETE CASCADE, name TEXT NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL);
";

#[derive(Debug, Clone, PartialEq)]
pub struct Account {
    pub id: String,
    pub email: String,
    pub name: String,
    pub provider: String,
    pub label: String,
    pub username: String,
    pub imap: Endpoint,
    pub smtp: Option<Endpoint>,
    pub last_sync: i64,
    pub error: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Mailbox {
    pub id: i64,
    pub account: String,
    pub raw: String,
    pub name: String,
    pub role: String,
    pub uid_validity: i64,
    /// Every message from this UID up is known here; older ones only if they were searched for.
    pub floor: i64,
    pub complete: bool,
}

#[derive(Debug, Clone)]
pub struct Message {
    pub id: i64,
    pub account: String,
    pub mailbox: i64,
    pub uid: i64,
    pub moved_to: Option<i64>,
    pub flags: i64,
    pub date: i64,
    pub subject: String,
    pub from: Option<EmailAddress>,
    pub people: People,
    pub message_id: Option<String>,
    pub references: Vec<String>,
    pub parts: Vec<Part>,
    pub has_body: bool,
    pub text: Option<String>,
    pub html: Option<String>,
    pub preview: String,
}

#[derive(Debug, Clone, Default)]
pub struct People {
    pub to: Vec<EmailAddress>,
    pub cc: Vec<EmailAddress>,
    pub reply_to: Vec<EmailAddress>,
}

/// A file attached to a message, or a picture inside it (`cid`).
#[derive(Debug, Clone, PartialEq)]
pub struct Part {
    pub id: String,
    pub name: String,
    pub mime: String,
    pub size: i64,
    pub encoding: String,
    pub cid: Option<String>,
}

#[derive(Debug, Clone)]
pub struct Op {
    pub id: i64,
    pub message: i64,
    pub uid: i64,
    pub mailbox: i64,
    pub kind: String,
    pub add: i64,
    pub remove: i64,
    pub dest: Option<i64>,
    pub dest_role: Option<String>,
    pub attempts: i64,
}

#[derive(Debug, Clone)]
pub struct OutgoingRow {
    pub id: i64,
    pub account: String,
    pub state: String,
    pub to: String,
    pub cc: String,
    pub bcc: String,
    pub subject: String,
    pub text: String,
    pub in_reply_to: Option<String>,
    pub references: Vec<String>,
    pub source: Option<i64>,
    pub kind: String,
    pub message_id: Option<String>,
    pub tz: i64,
    pub due: i64,
    pub attempts: i64,
    pub error: Option<String>,
    pub updated: i64,
}

fn addresses_json(list: &[EmailAddress]) -> Json {
    Json::Array(list.iter().map(|a| json!({"a": a.address, "n": a.name})).collect())
}
fn addresses_from(v: &Json) -> Vec<EmailAddress> {
    v.as_array().map(|l| l.iter().filter_map(|a| Some(EmailAddress { address: a["a"].as_str()?.to_string(), name: a["n"].as_str().map(str::to_string) })).collect()).unwrap_or_default()
}

const ACCOUNT: &str = "SELECT id, email, name, provider, label, username, imap_host, imap_port, imap_security, smtp_host, smtp_port, smtp_security, last_sync, error FROM account";
const MAILBOX: &str = "SELECT id, account, raw, name, role, uid_validity, floor, complete FROM mailbox";
const MESSAGE: &str = "SELECT m.id, m.account, m.mailbox, m.uid, m.moved_to, m.flags, m.date, m.subject, m.from_name, m.from_address, m.people, m.message_id, m.refs, m.parts, m.has_body, m.preview";
const OUTGOING: &str = "SELECT id, account, state, to_, cc, bcc, subject, text, in_reply_to, refs, source, kind, message_id, tz, due, attempts, error, updated FROM outgoing";
/// Where a message is as far as the person is concerned: a move shows at once, before the server knows.
const HERE: &str = "COALESCE(m.moved_to, m.mailbox)";

fn endpoint(h: &Value, p: &Value, s: &Value) -> Option<Endpoint> {
    Some(Endpoint { host: h.opt_text()?, port: p.int() as u16, security: Security::parse(&s.text())? })
}

fn account(r: Vec<Value>) -> Option<Account> {
    Some(Account {
        id: r[0].text(), email: r[1].text(), name: r[2].text(), provider: r[3].text(), label: r[4].text(), username: r[5].text(),
        imap: endpoint(&r[6], &r[7], &r[8])?, smtp: endpoint(&r[9], &r[10], &r[11]), last_sync: r[12].int(), error: r[13].opt_text(),
    })
}

fn mailbox(r: Vec<Value>) -> Mailbox {
    Mailbox { id: r[0].int(), account: r[1].text(), raw: r[2].text(), name: r[3].text(), role: r[4].text(), uid_validity: r[5].int(), floor: r[6].int(), complete: r[7].int() != 0 }
}

fn message(r: Vec<Value>) -> Message {
    let people: Json = serde_json::from_str(&r[10].text()).unwrap_or(Json::Null);
    let parts: Json = serde_json::from_str(&r[13].text()).unwrap_or(Json::Null);
    Message {
        id: r[0].int(), account: r[1].text(), mailbox: r[2].int(), uid: r[3].int(), moved_to: r[4].opt_int(), flags: r[5].int(), date: r[6].int(), subject: r[7].text(),
        from: r[9].opt_text().map(|address| EmailAddress { address, name: r[8].opt_text() }),
        people: People { to: addresses_from(&people["to"]), cc: addresses_from(&people["cc"]), reply_to: addresses_from(&people["reply_to"]) },
        message_id: r[11].opt_text(), references: r[12].text().split(' ').filter(|s| !s.is_empty()).map(str::to_string).collect(),
        parts: parts.as_array().map(|l| l.iter().map(|p| Part {
            id: p["id"].as_str().unwrap_or("").into(), name: p["name"].as_str().unwrap_or("").into(), mime: p["mime"].as_str().unwrap_or("").into(), size: p["size"].as_i64().unwrap_or(0),
            encoding: p["encoding"].as_str().unwrap_or("").into(), cid: p["cid"].as_str().map(str::to_string),
        }).collect()).unwrap_or_default(),
        has_body: r[14].int() != 0, preview: r[15].text(),
        text: r.get(16).and_then(|v| v.opt_text()), html: r.get(17).and_then(|v| v.opt_text()),
    }
}

fn outgoing(r: Vec<Value>) -> OutgoingRow {
    OutgoingRow {
        id: r[0].int(), account: r[1].text(), state: r[2].text(), to: r[3].text(), cc: r[4].text(), bcc: r[5].text(), subject: r[6].text(), text: r[7].text(), in_reply_to: r[8].opt_text(),
        references: r[9].text().split(' ').filter(|s| !s.is_empty()).map(str::to_string).collect(), source: r[10].opt_int(), kind: r[11].text(), message_id: r[12].opt_text(), tz: r[13].int(),
        due: r[14].int(), attempts: r[15].int(), error: r[16].opt_text(), updated: r[17].int(),
    }
}

/// What a list shows: which accounts, which folder, which words.
#[derive(Debug, Clone, Default)]
pub struct Filter {
    /// Empty means every account.
    pub account: String,
    pub mailbox: Option<i64>,
    /// Used when there is no `mailbox`: "inbox" in every account asked for.
    pub role: Option<String>,
    pub query: String,
    pub unread: bool,
}

impl Filter {
    fn sql(&self) -> (String, Vec<Value>) {
        let mut w = vec![format!("m.flags & {DELETED} = 0")];
        let mut a: Vec<Value> = Vec::new();
        if !self.account.is_empty() {
            w.push("m.account = ?".into());
            a.push(self.account.as_str().into());
        }
        if let Some(b) = self.mailbox {
            w.push(format!("{HERE} = ?"));
            a.push(b.into());
        } else if let Some(r) = &self.role {
            w.push(format!("{HERE} IN (SELECT id FROM mailbox WHERE role = ?)"));
            a.push(r.as_str().into());
        } else {
            // A search looks everywhere but in what was thrown away.
            w.push(format!("{HERE} IN (SELECT id FROM mailbox WHERE role NOT IN ('trash', 'junk'))"));
        }
        if self.unread {
            w.push(format!("m.flags & {SEEN} = 0"));
        }
        for term in terms(&self.query) {
            let lower = term.to_lowercase();
            let like = |s: &str| Value::Text(format!("%{}%", s.replace('\\', "\\\\").replace('%', "\\%").replace('_', "\\_")));
            let field = |name: &str| lower.strip_prefix(name).filter(|v| !v.is_empty()).map(str::to_string);
            match lower.as_str() {
                "is:unread" => w.push(format!("m.flags & {SEEN} = 0")),
                "is:read" => w.push(format!("m.flags & {SEEN} != 0")),
                "is:starred" => w.push(format!("m.flags & {FLAGGED} != 0")),
                "has:attachment" => w.push("m.parts LIKE '%\"cid\":null%'".into()),
                _ => {
                    // The l_ columns are in lower case already: SQLite's own LOWER knows only the English letters.
                    let (columns, v): (&[&str], _) = if let Some(v) = field("from:") {
                        (&["l_from"], v)
                    } else if let Some(v) = field("subject:") {
                        (&["l_subject"], v)
                    } else if let Some(v) = field("to:") {
                        (&["l_to"], v)
                    } else {
                        (&["l_subject", "l_from", "l_to", "l_text"], lower.clone())
                    };
                    w.push(format!("({})", columns.iter().map(|c| format!("m.{c} LIKE ? ESCAPE '\\'")).collect::<Vec<_>>().join(" OR ")));
                    a.extend(columns.iter().map(|_| like(&v)));
                }
            }
        }
        (w.join(" AND "), a)
    }
}

/// Words, and "words in quotes" as one.
pub fn terms(q: &str) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut quoted = false;
    for c in q.chars() {
        match c {
            '"' | '\u{201c}' | '\u{201d}' => quoted = !quoted,
            c if c.is_whitespace() && !quoted => out.push(String::new()),
            c => out.last_mut().unwrap().push(c),
        }
    }
    out.retain(|t| !t.trim().is_empty());
    out
}

pub struct Store {
    pub db: Db,
}

impl Store {
    pub fn open(path: &str) -> Result<Store> {
        let db = Db::open(path)?;
        if db.one("PRAGMA user_version", &[])?.map(|r| r[0].int()).unwrap_or(0) == 0 {
            db.together(|| db.batch(SCHEMA).and_then(|_| db.batch("PRAGMA user_version = 1")))?;
        }
        // The app was closed in the middle of a send: whether it went cannot be known from here.
        db.run("UPDATE outgoing SET state = 'failed', error = ? WHERE state = 'sending'", &["The app closed while this was being sent. It may have gone: look in Sent before you send it again.".into()])?;
        Ok(Store { db })
    }

    // ---- accounts ----

    pub fn accounts(&self) -> Result<Vec<Account>> {
        Ok(self.db.rows(&format!("{ACCOUNT} ORDER BY added"), &[])?.into_iter().filter_map(account).collect())
    }
    pub fn account(&self, id: &str) -> Result<Option<Account>> {
        Ok(self.db.one(&format!("{ACCOUNT} WHERE id = ?"), &[id.into()])?.and_then(account))
    }
    pub fn save_account(&self, a: &Account, now: i64) -> Result<()> {
        let s = a.smtp.as_ref();
        self.db.run(
            "INSERT INTO account(id, email, name, provider, label, username, imap_host, imap_port, imap_security, smtp_host, smtp_port, smtp_security, added) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
             ON CONFLICT(id) DO UPDATE SET name = excluded.name, provider = excluded.provider, label = excluded.label, username = excluded.username, imap_host = excluded.imap_host,
               imap_port = excluded.imap_port, imap_security = excluded.imap_security, smtp_host = excluded.smtp_host, smtp_port = excluded.smtp_port, smtp_security = excluded.smtp_security, error = NULL",
            &[a.id.as_str().into(), a.email.as_str().into(), a.name.as_str().into(), a.provider.as_str().into(), a.label.as_str().into(), a.username.as_str().into(), a.imap.host.as_str().into(),
              (a.imap.port as i64).into(), a.imap.security.as_str().into(), s.map(|s| s.host.clone()).into(), s.map(|s| s.port as i64).into(), s.map(|s| s.security.as_str()).into(), now.into()],
        )?;
        Ok(())
    }
    pub fn remove_account(&self, id: &str) -> Result<()> {
        self.db.run("DELETE FROM account WHERE id = ?", &[id.into()])?;
        // What was deleted must not live on in the journal or in the file's free pages.
        self.db.batch("PRAGMA wal_checkpoint(TRUNCATE)")
    }
    pub fn note_sync(&self, id: &str, now: i64, error: Option<String>) -> Result<()> {
        match error {
            None => self.db.run("UPDATE account SET last_sync = ?, error = NULL WHERE id = ?", &[now.into(), id.into()])?,
            Some(e) => self.db.run("UPDATE account SET error = ? WHERE id = ?", &[e.into(), id.into()])?,
        };
        Ok(())
    }

    // ---- folders ----

    pub fn mailboxes(&self, account: &str) -> Result<Vec<Mailbox>> {
        Ok(self.db.rows(&format!("{MAILBOX} WHERE account = ? ORDER BY CASE role WHEN 'inbox' THEN 0 WHEN 'flagged' THEN 1 WHEN 'drafts' THEN 3 WHEN 'sent' THEN 4 WHEN 'archive' THEN 5 WHEN 'all' THEN 6 WHEN 'junk' THEN 7 WHEN 'trash' THEN 8 ELSE 100 END, name COLLATE NOCASE"), &[account.into()])?.into_iter().map(mailbox).collect())
    }
    pub fn mailbox(&self, id: i64) -> Result<Option<Mailbox>> {
        Ok(self.db.one(&format!("{MAILBOX} WHERE id = ?"), &[id.into()])?.map(mailbox))
    }
    pub fn mailbox_by_role(&self, account: &str, role: &str) -> Result<Option<Mailbox>> {
        Ok(self.db.one(&format!("{MAILBOX} WHERE account = ? AND role = ? ORDER BY id LIMIT 1"), &[account.into(), role.into()])?.map(mailbox))
    }
    /// Where "archive" puts things: the server's archive folder, or on Gmail everything that isn't in the inbox.
    pub fn archive(&self, account: &str) -> Result<Option<Mailbox>> {
        Ok(match self.mailbox_by_role(account, "archive")? {
            Some(m) => Some(m),
            None => self.mailbox_by_role(account, "all")?,
        })
    }
    /// (server name, shown name, role) of every folder there is now; the others are forgotten.
    pub fn save_mailboxes(&self, account: &str, now: &[(String, String, String)]) -> Result<()> {
        self.db.together(|| {
            for (raw, name, role) in now {
                self.db.run("INSERT INTO mailbox(account, raw, name, role) VALUES(?,?,?,?) ON CONFLICT(account, raw) DO UPDATE SET name = excluded.name, role = excluded.role", &[account.into(), raw.as_str().into(), name.as_str().into(), role.as_str().into()])?;
            }
            for m in self.mailboxes(account)? {
                if !now.iter().any(|(raw, _, _)| *raw == m.raw) {
                    self.db.run("DELETE FROM mailbox WHERE id = ?", &[m.id.into()])?;
                }
            }
            Ok(())
        })
    }
    pub fn set_window(&self, mailbox: i64, uid_validity: i64, floor: i64, complete: bool) -> Result<()> {
        self.db.run("UPDATE mailbox SET uid_validity = ?, floor = ?, complete = ? WHERE id = ?", &[uid_validity.into(), floor.into(), complete.into(), mailbox.into()]).map(|_| ())
    }
    /// The server renumbered this folder: nothing known about it can be matched to it any more.
    pub fn forget_messages(&self, mailbox: i64) -> Result<()> {
        self.db.run("DELETE FROM message WHERE mailbox = ?", &[mailbox.into()])?;
        self.set_window(mailbox, 0, 0, false)
    }

    // ---- messages ----

    /// (uid, id, flags, has a change waiting) of what is kept of a folder.
    pub fn known(&self, mailbox: i64) -> Result<Vec<(i64, i64, i64, bool)>> {
        Ok(self.db.rows("SELECT uid, id, flags, EXISTS(SELECT 1 FROM op WHERE op.message = message.id AND done = 0 AND kind = 'flags') FROM message WHERE mailbox = ?", &[mailbox.into()])?.into_iter().map(|r| (r[0].int(), r[1].int(), r[2].int(), r[3].int() != 0)).collect())
    }

    /// Adds a message; None when it is already here.
    pub fn insert(&self, account: &str, mailbox: i64, f: &Fetched) -> Result<Option<i64>> {
        let e = f.envelope.clone().unwrap_or_default();
        let from = e.from.first().or(e.sender.first());
        let parts: Vec<Json> = f.structure.as_ref().map(|s| {
            let file = |p: &BodyPart| json!({"id": p.id, "name": p.file_name.clone().unwrap_or_else(|| if p.mime == "message/rfc822" { "message.eml".into() } else { "attachment".into() }), "mime": p.mime, "size": decoded_size(p), "encoding": p.encoding, "cid": null});
            let picture = |p: &BodyPart| json!({"id": p.id, "name": p.file_name, "mime": p.mime, "size": decoded_size(p), "encoding": p.encoding, "cid": p.content_id});
            s.attachments().into_iter().map(file).chain(s.inline_images().into_iter().filter(|p| !p.is_attachment()).map(picture)).collect()
        }).unwrap_or_default();
        let people = json!({"to": addresses_json(&e.to), "cc": addresses_json(&e.cc), "reply_to": addresses_json(&e.reply_to)});
        let mut refs = f.references.clone();
        if refs.is_empty() {
            refs.extend(e.in_reply_to.clone());
        }
        let added = self.db.run(
            "INSERT OR IGNORE INTO message(account, mailbox, uid, flags, date, subject, from_name, from_address, people, message_id, refs, parts, l_subject, l_from, l_to) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            &[account.into(), mailbox.into(), f.uid.into(), f.flags.unwrap_or(0).into(), f.received.or(e.date).unwrap_or(0).into(), e.subject.as_str().into(), from.and_then(|a| a.name.clone()).into(),
              from.map(|a| a.address.clone()).into(), people.to_string().into(), e.message_id.clone().into(), refs.join(" ").into(), Json::Array(parts).to_string().into(),
              e.subject.to_lowercase().into(), lower_people(from).into(), lower_people(e.to.iter().chain(&e.cc)).into()],
        )?;
        if added == 0 {
            return Ok(None);
        }
        Ok(self.db.one("SELECT id FROM message WHERE mailbox = ? AND uid = ?", &[mailbox.into(), f.uid.into()])?.map(|r| r[0].int()))
    }

    pub fn save_body(&self, id: i64, text: &str, html: Option<&str>) -> Result<()> {
        // Enough of a very long message; the rest can be searched for on the server.
        let lower: String = text.chars().take(100_000).collect::<String>().to_lowercase();
        self.db.run("UPDATE message SET has_body = 1, text = ?, html = ?, preview = ?, l_text = ? WHERE id = ?", &[text.into(), html.into(), crate::html::preview(text).into(), lower.into(), id.into()]).map(|_| ())
    }
    pub fn save_picture(&self, message: i64, cid: &str, mime: &str, bytes: Vec<u8>) -> Result<()> {
        self.db.run("INSERT OR REPLACE INTO picture(message, cid, mime, bytes) VALUES(?,?,?,?)", &[message.into(), cid.into(), mime.into(), Value::Blob(bytes)]).map(|_| ())
    }
    pub fn pictures(&self, message: i64) -> Result<Vec<(String, String, Vec<u8>)>> {
        Ok(self.db.rows("SELECT cid, mime, bytes FROM picture WHERE message = ?", &[message.into()])?.into_iter().map(|r| (r[0].text(), r[1].text(), if let Value::Blob(b) = &r[2] { b.clone() } else { vec![] })).collect())
    }

    pub fn message(&self, id: i64) -> Result<Option<Message>> {
        Ok(self.db.one(&format!("{MESSAGE}, m.text, m.html FROM message m WHERE m.id = ?"), &[id.into()])?.map(message))
    }
    pub fn list(&self, f: &Filter, limit: i64, offset: i64) -> Result<Vec<Message>> {
        let (w, mut a) = f.sql();
        a.extend([limit.into(), offset.into()]);
        Ok(self.db.rows(&format!("{MESSAGE} FROM message m WHERE {w} ORDER BY m.date DESC, m.id DESC LIMIT ? OFFSET ?"), &a)?.into_iter().map(message).collect())
    }
    /// (all, unread)
    pub fn count(&self, f: &Filter) -> Result<(i64, i64)> {
        let (w, a) = f.sql();
        Ok(self.db.one(&format!("SELECT COUNT(*), COALESCE(SUM(m.flags & {SEEN} = 0), 0) FROM message m WHERE {w}"), &a)?.map(|r| (r[0].int(), r[1].int())).unwrap_or((0, 0)))
    }
    pub fn set_flags(&self, id: i64, flags: i64) -> Result<()> {
        self.db.run("UPDATE message SET flags = ? WHERE id = ?", &[flags.into(), id.into()]).map(|_| ())
    }
    pub fn set_moved(&self, id: i64, to: Option<i64>) -> Result<()> {
        self.db.run("UPDATE message SET moved_to = ? WHERE id = ?", &[to.into(), id.into()]).map(|_| ())
    }
    /// The server has moved it and said where to. If it is on its way somewhere else already, that still shows.
    pub fn arrived(&self, id: i64, mailbox: i64, uid: i64) -> Result<()> {
        self.db.run("DELETE FROM message WHERE mailbox = ? AND uid = ? AND id != ?", &[mailbox.into(), uid.into(), id.into()])?;
        self.db.run("UPDATE message SET mailbox = ?, uid = ?, moved_to = CASE WHEN EXISTS(SELECT 1 FROM op WHERE op.message = message.id AND done = 0 AND kind != 'flags') THEN moved_to END WHERE id = ?", &[mailbox.into(), uid.into(), id.into()]).map(|_| ())
    }
    pub fn delete(&self, id: i64) -> Result<()> {
        self.db.run("DELETE FROM message WHERE id = ?", &[id.into()]).map(|_| ())
    }

    // ---- changes to make on the server ----

    #[allow(clippy::too_many_arguments)]
    pub fn queue(&self, token: i64, m: &Message, kind: &str, add: i64, remove: i64, dest: Option<i64>, dest_role: Option<&str>, due: i64) -> Result<()> {
        self.db.run("INSERT INTO op(token, account, message, kind, add_flags, remove_flags, dest, dest_role, origin, due) VALUES(?,?,?,?,?,?,?,?,?,?)",
            &[token.into(), m.account.as_str().into(), m.id.into(), kind.into(), add.into(), remove.into(), dest.into(), dest_role.into(), m.moved_to.unwrap_or(m.mailbox).into(), due.into()]).map(|_| ())
    }
    pub fn next_token(&self) -> Result<i64> {
        Ok(self.db.one("SELECT COALESCE(MAX(token), 0) + 1 FROM op", &[])?.map(|r| r[0].int()).unwrap_or(1))
    }
    fn op(r: Vec<Value>) -> Op {
        Op { id: r[0].int(), message: r[1].int(), uid: r[2].int(), mailbox: r[3].int(), kind: r[4].text(), add: r[5].int(), remove: r[6].int(), dest: r[7].opt_int(), dest_role: r[8].opt_text(), attempts: r[9].int() }
    }
    pub fn due_ops(&self, account: &str, now: i64) -> Result<Vec<Op>> {
        Ok(self.db.rows("SELECT op.id, op.message, m.uid, m.mailbox, op.kind, op.add_flags, op.remove_flags, op.dest, op.dest_role, op.attempts FROM op JOIN message m ON m.id = op.message WHERE op.account = ? AND op.done = 0 AND op.due <= ? ORDER BY op.id",
            &[account.into(), now.into()])?.into_iter().map(Self::op).collect())
    }
    /// (op, whether the server has it already, where the message was)
    pub fn ops_of(&self, token: i64) -> Result<Vec<(Op, bool, i64)>> {
        Ok(self.db.rows("SELECT op.id, op.message, m.uid, m.mailbox, op.kind, op.add_flags, op.remove_flags, op.dest, op.dest_role, op.attempts, op.done, op.origin FROM op JOIN message m ON m.id = op.message WHERE op.token = ? ORDER BY op.id",
            &[token.into()])?.into_iter().map(|r| { let (done, origin) = (r[10].int() != 0, r[11].int()); (Self::op(r), done, origin) }).collect())
    }
    pub fn finish_op(&self, id: i64) -> Result<()> {
        self.db.run("UPDATE op SET done = 1 WHERE id = ?", &[id.into()]).map(|_| ())
    }
    pub fn drop_op(&self, id: i64) -> Result<()> {
        self.db.run("DELETE FROM op WHERE id = ?", &[id.into()]).map(|_| ())
    }
    pub fn delay_op(&self, id: i64, due: i64) -> Result<()> {
        self.db.run("UPDATE op SET attempts = attempts + 1, due = ? WHERE id = ?", &[due.into(), id.into()]).map(|_| ())
    }
    pub fn forget_old_ops(&self, now: i64) -> Result<()> {
        self.db.run("DELETE FROM op WHERE done = 1 AND due < ?", &[(now - 3600).into()]).map(|_| ())
    }
    /// Accounts with something to do now, and when the next thing after that is due.
    pub fn work(&self, now: i64) -> Result<(Vec<String>, Option<i64>)> {
        const ALL: &str = "SELECT account, due FROM op WHERE done = 0 UNION ALL SELECT account, due FROM outgoing WHERE state = 'queued'";
        let due = self.db.rows(&format!("SELECT DISTINCT account FROM ({ALL}) WHERE due <= ?"), &[now.into()])?.into_iter().map(|r| r[0].text()).collect();
        let next = self.db.one(&format!("SELECT MIN(due) FROM ({ALL}) WHERE due > ?"), &[now.into()])?.and_then(|r| r[0].opt_int());
        Ok((due, next))
    }

    // ---- drafts and what is waiting to go ----

    pub fn save_outgoing(&self, o: &OutgoingRow) -> Result<i64> {
        let v: Vec<Value> = vec![o.account.as_str().into(), o.state.as_str().into(), o.to.as_str().into(), o.cc.as_str().into(), o.bcc.as_str().into(), o.subject.as_str().into(), o.text.as_str().into(),
            o.in_reply_to.clone().into(), o.references.join(" ").into(), o.source.into(), o.kind.as_str().into(), o.message_id.clone().into(), o.tz.into(), o.due.into(), o.attempts.into(), o.error.clone().into(), o.updated.into()];
        if o.id == 0 {
            return self.db.insert("INSERT INTO outgoing(account, state, to_, cc, bcc, subject, text, in_reply_to, refs, source, kind, message_id, tz, due, attempts, error, updated) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", &v);
        }
        let mut v = v;
        v.push(o.id.into());
        self.db.run("UPDATE outgoing SET account=?, state=?, to_=?, cc=?, bcc=?, subject=?, text=?, in_reply_to=?, refs=?, source=?, kind=?, message_id=?, tz=?, due=?, attempts=?, error=?, updated=? WHERE id=?", &v)?;
        Ok(o.id)
    }
    pub fn outgoing(&self, id: i64) -> Result<Option<OutgoingRow>> {
        Ok(self.db.one(&format!("{OUTGOING} WHERE id = ?"), &[id.into()])?.map(outgoing))
    }
    pub fn all_outgoing(&self) -> Result<Vec<OutgoingRow>> {
        Ok(self.db.rows(&format!("{OUTGOING} ORDER BY updated DESC"), &[])?.into_iter().map(outgoing).collect())
    }
    pub fn due_outgoing(&self, account: &str, now: i64) -> Result<Vec<OutgoingRow>> {
        Ok(self.db.rows(&format!("{OUTGOING} WHERE account = ? AND state = 'queued' AND due <= ? ORDER BY due"), &[account.into(), now.into()])?.into_iter().map(outgoing).collect())
    }
    /// Claims a queued message for sending; false if it was taken back in the meantime.
    pub fn claim_outgoing(&self, id: i64) -> Result<bool> {
        Ok(self.db.run("UPDATE outgoing SET state = 'sending' WHERE id = ? AND state = 'queued'", &[id.into()])? == 1)
    }
    pub fn delete_outgoing(&self, id: i64) -> Result<()> {
        self.db.run("DELETE FROM outgoing WHERE id = ?", &[id.into()]).map(|_| ())
    }
    pub fn attach(&self, outgoing: i64, name: &str, mime: &str, bytes: Vec<u8>) -> Result<i64> {
        self.db.insert("INSERT INTO attachment(outgoing, name, mime, bytes) VALUES(?,?,?,?)", &[outgoing.into(), name.into(), mime.into(), Value::Blob(bytes)])
    }
    pub fn detach(&self, id: i64) -> Result<()> {
        self.db.run("DELETE FROM attachment WHERE id = ?", &[id.into()]).map(|_| ())
    }
    /// (id, name, mime, size)
    pub fn attached(&self, outgoing: i64) -> Result<Vec<(i64, String, String, i64)>> {
        Ok(self.db.rows("SELECT id, name, mime, LENGTH(bytes) FROM attachment WHERE outgoing = ? ORDER BY id", &[outgoing.into()])?.into_iter().map(|r| (r[0].int(), r[1].text(), r[2].text(), r[3].int())).collect())
    }
    pub fn attached_bytes(&self, id: i64) -> Result<Vec<u8>> {
        Ok(match self.db.one("SELECT bytes FROM attachment WHERE id = ?", &[id.into()])?.map(|mut r| r.remove(0)) {
            Some(Value::Blob(b)) => b,
            _ => vec![],
        })
    }
}

/// BODYSTRUCTURE counts the bytes as sent; base64 makes them a third more.
fn decoded_size(p: &BodyPart) -> i64 {
    if p.encoding == "base64" { p.size * 57 / 78 } else { p.size }
}

fn lower_people<'a>(list: impl IntoIterator<Item = &'a EmailAddress>) -> String {
    list.into_iter().map(|a| format!("{} {}", a.name.as_deref().unwrap_or(""), a.address)).collect::<Vec<_>>().join(", ").to_lowercase()
}
