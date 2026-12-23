//! The mail app without its screens: signing in, keeping the phone level with the server, acting on mail
//! with undo, and sending. Everything a person does is applied here at once and made true on the server later.

use crate::client::{flag_names, Fetched, ImapClient, ANSWERED, FLAGGED, FORWARDED, SEEN};
use crate::compose::{self, Attachment, Outgoing, Source};
use crate::envelope::EmailAddress;
use crate::error::{MailError, Result};
use crate::html;
use crate::imap::{sequence_set, sequence_set_chunked};
use crate::mime::{decode_charset, decode_transfer, encode_base64, sniff};
use crate::net::{Connector, Endpoint};
use crate::otp::find_otp;
use crate::providers;
use crate::secrets::Secrets;
use crate::smtp::SmtpClient;
use crate::store::{Account, Filter, Mailbox, Message, Op, OutgoingRow, Store};
use crate::structure::BodyPart;
use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// How many messages a folder starts with, and how many more "older" brings.
pub const WINDOW: i64 = 100;
/// How long an action waits before the server hears of it, so that undo is simply not telling it.
pub const UNDO_SECONDS: i64 = 6;
const HEADERS: &str = "UID FLAGS INTERNALDATE ENVELOPE BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (REFERENCES)]";
/// Text longer than this waits until the message is opened.
const PREFETCH: i64 = 256 * 1024;
const LARGEST_TEXT: i64 = 8 * 1024 * 1024;
const LARGEST_PICTURE: i64 = 3 * 1024 * 1024;

pub struct NewAccount {
    pub email: String,
    pub name: String,
    pub provider: String,
    pub username: String,
    pub password: String,
    pub imap: Endpoint,
    pub smtp: Option<Endpoint>,
}

pub struct Done {
    pub token: i64,
    pub label: String,
    pub count: usize,
}

pub struct Shown {
    pub message: Message,
    pub page: String,
    pub text: String,
    pub blocked: usize,
    /// The text, or pictures that came with it, are still on the server.
    pub incomplete: bool,
    pub otp: Option<String>,
}

pub struct Engine {
    store: Mutex<Store>,
    pub secrets: Secrets,
    connector: Box<dyn Connector>,
    /// One conversation with each account's server at a time.
    lines: Mutex<HashMap<String, Arc<Mutex<()>>>>,
    /// How long a server is given to file its own copy in Sent before one is put there.
    pub sent_copy_wait: Duration,
}

pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// Which part a folder plays: what the server says first, then the names servers use.
pub fn role(name: &str, delimiter: Option<char>, attributes: &[String]) -> &'static str {
    if name.eq_ignore_ascii_case("INBOX") {
        return "inbox";
    }
    const ATTRIBUTES: &[(&str, &str)] = &[
        ("\\inbox", "inbox"), ("\\sent", "sent"), ("\\drafts", "drafts"), ("\\trash", "trash"), ("\\junk", "junk"), ("\\spam", "junk"), ("\\archive", "archive"), ("\\all", "all"),
        ("\\allmail", "all"), ("\\flagged", "flagged"), ("\\starred", "flagged"), ("\\important", "important"),
    ];
    for a in attributes {
        if let Some((_, r)) = ATTRIBUTES.iter().find(|(n, _)| n == a) {
            return r;
        }
    }
    const NAMES: &[(&str, &[&str])] = &[
        ("sent", &["sent", "sent items", "sent mail", "sent messages", "gesendet", "gesendete elemente", "gesendete objekte", "envoyés", "éléments envoyés", "messages envoyés", "enviados", "elementos enviados", "inviati", "posta inviata", "verzonden", "verzonden items", "skickat", "sendt", "lähetetyt", "отправленные", "已发送", "送信済み", "보낸편지함"]),
        ("drafts", &["drafts", "draft", "entwürfe", "brouillons", "borradores", "bozze", "concepten", "utkast", "kladder", "luonnokset", "черновики", "草稿", "下書き", "임시보관함"]),
        ("trash", &["trash", "deleted", "deleted items", "deleted messages", "bin", "papierkorb", "gelöschte elemente", "corbeille", "éléments supprimés", "papelera", "elementos eliminados", "cestino", "posta eliminata", "prullenbak", "verwijderde items", "papperskorgen", "papirkurv", "roskakori", "корзина", "удаленные", "已删除", "ゴミ箱", "휴지통"]),
        ("junk", &["junk", "spam", "junk e-mail", "junk email", "bulk mail", "bulk", "spamverdacht", "courrier indésirable", "indésirables", "correo no deseado", "posta indesiderata", "ongewenste e-mail", "skräppost", "uønsket post", "roskaposti", "спам", "垃圾邮件", "迷惑メール", "스팸편지함"]),
        ("archive", &["archive", "archives", "archiv", "archivo", "archivio", "archief", "arkiv", "arkisto", "архив", "存档", "アーカイブ", "보관함"]),
    ];
    let leaf = delimiter.and_then(|d| name.rsplit(d).next()).unwrap_or(name).trim().to_lowercase();
    NAMES.iter().find(|(_, names)| names.contains(&leaf.as_str())).map(|(r, _)| *r).unwrap_or("")
}

impl Engine {
    /// `dir` is the app's private folder.
    pub fn open(dir: &Path, connector: Box<dyn Connector>) -> Result<Engine> {
        use std::os::unix::fs::PermissionsExt;
        let bad = |_| MailError::Store("the app's folder could not be made".into());
        std::fs::create_dir_all(dir).map_err(bad)?;
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700)).map_err(bad)?;
        let store = Store::open(&dir.join("mail.db").to_string_lossy())?;
        store.forget_old_ops(now())?;
        Ok(Engine { store: Mutex::new(store), secrets: Secrets::at(dir.join("passwords")), connector, lines: Mutex::default(), sent_copy_wait: Duration::from_millis(1500) })
    }

    /// Held only for a moment: never across a word said to a server.
    pub fn store(&self) -> MutexGuard<'_, Store> {
        self.store.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn line(&self, account: &str) -> Arc<Mutex<()>> {
        self.lines.lock().unwrap_or_else(|e| e.into_inner()).entry(account.into()).or_default().clone()
    }

    fn imap(&self, a: &Account) -> Result<ImapClient> {
        let password = self.secrets.get(&a.id).ok_or(MailError::NoPassword)?;
        let mut c = ImapClient::connect(&*self.connector, &a.imap)?;
        c.login(&a.username, &password)?;
        Ok(c)
    }

    fn account(&self, id: &str) -> Result<Account> {
        self.store().account(id)?.ok_or_else(|| MailError::Input("That account is no longer here.".into()))
    }

    // ---- signing in ----

    /// Proves the servers and the password, for reading and for sending, before anything is kept.
    pub fn sign_in(&self, n: NewAccount) -> Result<Account> {
        let mut imap = ImapClient::connect(&*self.connector, &n.imap)?;
        imap.login(&n.username, &n.password)?;
        let folders = self.folders(&mut imap)?;
        imap.logout();
        if let Some(e) = &n.smtp {
            let failed = |why: String, server_text| MailError::Sending { host: e.host.clone(), server_text, why };
            let go = || -> Result<()> {
                let mut s = SmtpClient::connect(&*self.connector, e)?;
                s.login(&n.username, &n.password)?;
                s.quit();
                Ok(())
            };
            go().map_err(|err| match err {
                MailError::Auth(t) => failed("it refused the sign-in".into(), t),
                MailError::Tls { .. } | MailError::NoStartTls(_) => err,
                other => failed(other.to_string(), None),
            })?;
        }
        let email = n.email.trim().to_string();
        let known = self.store().accounts()?.into_iter().find(|a| a.email.eq_ignore_ascii_case(&email) && a.imap.host == n.imap.host);
        let name = if n.name.trim().is_empty() { email.split('@').next().unwrap_or("").to_string() } else { n.name.trim().to_string() };
        let label = providers::by_id(&n.provider).map(|p| p.name.to_string()).unwrap_or_else(|| email.rsplit('@').next().unwrap_or(&email).to_string());
        let a = Account {
            id: known.map(|k| k.id).unwrap_or_else(|| compose::random_hex(8)), email, name, provider: n.provider, label, username: n.username, imap: n.imap, smtp: n.smtp, last_sync: 0, error: None,
        };
        self.secrets.put(&a.id, &n.password)?;
        let s = self.store();
        s.save_account(&a, now()).and_then(|_| s.save_mailboxes(&a.id, &folders)).inspect_err(|_| {
            let _ = self.secrets.remove(&a.id);
        })?;
        Ok(a)
    }

    /// Its mail, drafts, unsent messages and password leave the phone; nothing is touched on the server.
    pub fn remove_account(&self, id: &str) -> Result<()> {
        let line = self.line(id);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        self.secrets.remove(id)?;
        self.store().remove_account(id)
    }

    fn folders(&self, c: &mut ImapClient) -> Result<Vec<(String, String, String)>> {
        let list = c.list()?;
        // What the server says a folder is for beats what its name suggests, wherever it comes in the list.
        let said: Vec<&str> = list.iter().map(|l| role("", None, &l.attributes)).collect();
        let mut taken: Vec<&str> = said.iter().copied().filter(|r| !r.is_empty()).collect();
        Ok(list
            .into_iter()
            .zip(said)
            .filter(|(l, _)| !l.attributes.iter().any(|a| a == "\\noselect" || a == "\\nonexistent"))
            .map(|(l, said)| {
                let guess = role(&l.name, l.delimiter, &l.attributes);
                let r = if !said.is_empty() { said } else if guess.is_empty() || taken.contains(&guess) { "" } else { taken.push(guess); guess };
                let leaf = l.delimiter.and_then(|d| l.name.rsplit(d).next()).unwrap_or(&l.name).to_string();
                (l.raw, if r == "inbox" { "Inbox".into() } else { leaf }, r.to_string())
            })
            .collect())
    }

    // ---- keeping level with the server ----

    /// Sends what is waiting, then brings the inbox, and the folder being looked at, up to date.
    /// Answers how many messages are new.
    pub fn sync(&self, account: &str, also: Option<i64>) -> Result<usize> {
        let line = self.line(account);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        let a = self.account(account)?;
        let result = self.sync_now(&a, also);
        let note = result.as_ref().err().map(|e| e.to_string());
        self.store().note_sync(account, now(), note)?;
        result
    }

    fn sync_now(&self, a: &Account, also: Option<i64>) -> Result<usize> {
        let mut c = self.imap(a)?;
        self.flush_ops(a, &mut c)?;
        let folders = self.folders(&mut c)?;
        self.store().save_mailboxes(&a.id, &folders)?;
        let mut boxes: Vec<Mailbox> = self.store().mailbox_by_role(&a.id, "inbox")?.into_iter().collect();
        if let Some(id) = also {
            boxes.extend(self.store().mailbox(id)?.filter(|m| m.account == a.id && !boxes.iter().any(|b| b.id == m.id)));
        }
        let mut fresh = 0;
        for b in &boxes {
            fresh += self.sync_mailbox(&mut c, b)?;
        }
        c.logout();
        self.send_due(a)?;
        Ok(fresh)
    }

    fn sync_mailbox(&self, c: &mut ImapClient, b: &Mailbox) -> Result<usize> {
        let sel = c.select(&b.raw)?;
        let mut floor = b.floor;
        if b.uid_validity != 0 && b.uid_validity != sel.uid_validity {
            self.store().forget_messages(b.id)?;
            floor = 0;
        }
        let known = self.store().known(b.id)?;
        let first = floor == 0;
        let mut complete = b.complete && !first;
        let mut fetched = Vec::new();
        if first {
            if sel.exists > 0 {
                fetched = c.fetch(&format!("{}:*", (sel.exists - WINDOW + 1).max(1)), HEADERS, false)?;
            }
            complete = sel.exists <= WINDOW;
            floor = fetched.iter().map(|f| f.uid).min().unwrap_or(1);
        } else {
            let server: HashMap<i64, i64> = c.fetch(&format!("{floor}:*"), "UID FLAGS", true)?.into_iter().filter(|f| f.uid >= floor).map(|f| (f.uid, f.flags.unwrap_or(0))).collect();
            self.apply_server_flags(&known, |uid| uid >= floor, &server)?;
            let mut new: Vec<i64> = server.keys().copied().filter(|u| !known.iter().any(|k| k.0 == *u)).collect();
            new.sort_unstable_by(|a, b| b.cmp(a));
            if new.len() > 500 {
                // Away for a long time: take the newest and let "older" reach the rest.
                new.truncate(500);
                floor = *new.last().unwrap();
                complete = false;
            }
            for set in sequence_set_chunked(&new, 100) {
                fetched.extend(c.fetch(&set, HEADERS, true)?);
            }
        }
        // Older messages that a search or a move brought here.
        let old: Vec<i64> = known.iter().map(|k| k.0).filter(|u| *u < floor).collect();
        for set in sequence_set_chunked(&old, 500) {
            let server: HashMap<i64, i64> = c.fetch(&set, "UID FLAGS", true)?.into_iter().map(|f| (f.uid, f.flags.unwrap_or(0))).collect();
            let asked = crate::imap::parse_sequence_set(&set, 0);
            self.apply_server_flags(&known, |uid| asked.contains(&uid), &server)?;
        }
        let added = self.keep(c, &b.account, b.id, fetched)?;
        self.store().set_window(b.id, sel.uid_validity, floor, complete)?;
        Ok(if first { 0 } else { added })
    }

    fn apply_server_flags(&self, known: &[(i64, i64, i64, bool)], asked: impl Fn(i64) -> bool, server: &HashMap<i64, i64>) -> Result<()> {
        let s = self.store();
        s.db.together(|| {
            for (uid, id, flags, changing) in known.iter().filter(|k| asked(k.0)) {
                match server.get(uid) {
                    None => s.delete(*id)?,
                    // A change made here that the server has not heard of yet wins.
                    Some(f) if f != flags && !changing => s.set_flags(*id, *f)?,
                    _ => {}
                }
            }
            Ok(())
        })
    }

    /// Stores new messages and the text of those that are not enormous.
    fn keep(&self, c: &mut ImapClient, account: &str, mailbox: i64, fetched: Vec<Fetched>) -> Result<usize> {
        let mut added = Vec::new();
        {
            let s = self.store();
            s.db.together(|| {
                for f in &fetched {
                    if let Some(id) = s.insert(account, mailbox, f)? {
                        added.push((id, f.uid, f.structure.clone()));
                    }
                }
                Ok(())
            })?;
        }
        let n = added.len();
        self.fetch_text(c, &added, PREFETCH)?;
        Ok(n)
    }

    /// Fetches the readable parts of these messages from the selected folder, those with the same shape together.
    fn fetch_text(&self, c: &mut ImapClient, messages: &[(i64, i64, Option<BodyPart>)], limit: i64) -> Result<()> {
        let mut wanted: HashMap<&str, Vec<i64>> = HashMap::new();
        let mut plans = Vec::new();
        for (id, uid, structure) in messages {
            let Some(s) = structure else { continue };
            let (plain, html) = s.body();
            if [plain, html].iter().flatten().any(|p| p.size > limit) {
                continue;
            }
            for p in [plain, html].into_iter().flatten() {
                wanted.entry(&p.id).or_default().push(*uid);
            }
            plans.push((*id, *uid, plain, html));
        }
        let mut got: HashMap<(i64, String), Vec<u8>> = HashMap::new();
        for (part, uids) in wanted {
            for chunk in uids.chunks(25) {
                for f in c.fetch(&sequence_set(chunk), &format!("UID BODY.PEEK[{part}]"), true)? {
                    if let Some(b) = f.section(part) {
                        got.insert((f.uid, part.to_string()), b.to_vec());
                    }
                }
            }
        }
        let s = self.store();
        s.db.together(|| {
            for (id, uid, plain, html) in &plans {
                let text_of = |p: &Option<&BodyPart>| p.and_then(|p| got.get(&(*uid, p.id.clone())).map(|b| decode_text(p, b)));
                let (plain, html) = (text_of(plain), text_of(html));
                let text = match &plain {
                    Some(t) if !t.trim().is_empty() || html.is_none() => t.clone(),
                    _ => html.as_deref().map(html::to_text).unwrap_or_default(),
                };
                s.save_body(*id, &text, html.as_deref())?;
            }
            Ok(())
        })
    }

    /// Fetches the text of one message, and the pictures that came inside it.
    pub fn complete(&self, id: i64) -> Result<()> {
        let m = self.message(id)?;
        if m.uid == 0 {
            return Ok(());
        }
        let line = self.line(&m.account);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        let mut c = self.imap(&self.account(&m.account)?)?;
        self.select_checked(&mut c, m.mailbox)?;
        if !m.has_body {
            let f = c.fetch(&m.uid.to_string(), "UID BODYSTRUCTURE", true)?.into_iter().find(|f| f.uid == m.uid);
            let Some(f) = f else { return Err(MailError::Refused("this message is no longer on the server".into())) };
            self.fetch_text(&mut c, &[(id, m.uid, f.structure)], LARGEST_TEXT)?;
            if !self.message(id)?.has_body {
                self.store().save_body(id, "This message is too large to show here.", None)?;
            }
        }
        let have: Vec<String> = self.store().pictures(id)?.into_iter().map(|p| p.0).collect();
        for p in m.parts.iter().filter(|p| p.cid.is_some() && p.size <= LARGEST_PICTURE) {
            let cid = p.cid.as_deref().unwrap();
            if !have.iter().any(|h| h == cid) {
                if let Some(b) = c.fetch(&m.uid.to_string(), &format!("UID BODY.PEEK[{}]", p.id), true)?.iter().find_map(|f| f.section(&p.id)) {
                    self.store().save_picture(id, cid, &p.mime, decode_transfer(b, Some(&p.encoding)))?;
                }
            }
        }
        c.logout();
        Ok(())
    }

    /// The bytes of an attached file.
    pub fn attachment(&self, id: i64, part: &str) -> Result<(String, String, Vec<u8>)> {
        let m = self.message(id)?;
        let line = self.line(&m.account);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        let mut c = self.imap(&self.account(&m.account)?)?;
        self.select_checked(&mut c, m.mailbox)?;
        let p = m.parts.iter().find(|p| p.id == part).ok_or_else(|| MailError::Input("That file is no longer there.".into()))?;
        let got = c.fetch(&m.uid.to_string(), &format!("UID BODY.PEEK[{part}]"), true)?;
        let b = got.iter().find_map(|f| f.section(part)).ok_or_else(|| MailError::Refused("the file is no longer on the server".into()))?;
        let bytes = decode_transfer(b, Some(&p.encoding));
        c.logout();
        Ok((p.name.clone(), p.mime.clone(), bytes))
    }

    /// Selects a folder and makes sure the UIDs known here still mean the same messages there.
    fn select_checked(&self, c: &mut ImapClient, mailbox: i64) -> Result<Mailbox> {
        let b = self.store().mailbox(mailbox)?.ok_or_else(|| MailError::Refused("that folder is no longer on the server".into()))?;
        let sel = c.select(&b.raw)?;
        if b.uid_validity != 0 && sel.uid_validity != b.uid_validity {
            self.store().forget_messages(b.id)?;
            return Err(MailError::Refused("the server renumbered this folder; check for mail again".into()));
        }
        if b.uid_validity == 0 {
            self.store().set_window(b.id, sel.uid_validity, b.floor, b.complete)?;
        }
        Ok(b)
    }

    /// The next hundred before the oldest message here. Answers how many came.
    pub fn older(&self, mailbox: i64) -> Result<usize> {
        let b = self.store().mailbox(mailbox)?.ok_or_else(|| MailError::Input("That folder is no longer here.".into()))?;
        let line = self.line(&b.account);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        let mut c = self.imap(&self.account(&b.account)?)?;
        if b.floor == 0 {
            self.sync_mailbox(&mut c, &b)?;
            return Ok(self.store().known(b.id)?.len());
        }
        self.select_checked(&mut c, mailbox)?;
        let mut before: Vec<i64> = if b.floor > 1 { c.search_uids(&format!("1:{}", b.floor - 1))? } else { vec![] };
        before.sort_unstable_by(|a, b| b.cmp(a));
        let rest = before.len() > WINDOW as usize;
        before.truncate(WINDOW as usize);
        let mut n = 0;
        if let Some(floor) = before.last() {
            let fetched = c.fetch(&sequence_set(&before), HEADERS, true)?;
            n = self.keep(&mut c, &b.account, b.id, fetched)?;
            self.store().set_window(b.id, b.uid_validity, *floor, !rest)?;
        } else {
            self.store().set_window(b.id, b.uid_validity, b.floor, true)?;
        }
        c.logout();
        Ok(n)
    }

    /// Asks the server for matches that are not on the phone, in the inbox and the archive. Answers how many came.
    pub fn search_server(&self, account: &str, query: &str) -> Result<usize> {
        let words: Vec<String> = crate::store::terms(query).into_iter().filter(|t| !t.starts_with("is:") && !t.starts_with("has:")).map(|t| t.split_once(':').filter(|(k, _)| ["from", "to", "subject"].contains(k)).map(|(_, v)| v.to_string()).unwrap_or(t)).collect();
        if words.is_empty() {
            return Ok(0);
        }
        let line = self.line(account);
        let _one = line.lock().unwrap_or_else(|e| e.into_inner());
        let mut c = self.imap(&self.account(account)?)?;
        let mut boxes: Vec<Mailbox> = Vec::new();
        {
            let s = self.store();
            boxes.extend(s.mailbox_by_role(account, "inbox")?);
            boxes.extend(s.archive(account)?);
        }
        let mut n = 0;
        for b in boxes {
            self.select_checked(&mut c, b.id)?;
            let mut hits = c.search_text(&words[0])?;
            for w in &words[1..] {
                let more = c.search_text(w)?;
                hits.retain(|h| more.contains(h));
            }
            let known = self.store().known(b.id)?;
            hits.retain(|h| !known.iter().any(|k| k.0 == *h));
            hits.sort_unstable_by(|a, b| b.cmp(a));
            hits.truncate(50);
            if !hits.is_empty() {
                let fetched = c.fetch(&sequence_set(&hits), HEADERS, true)?;
                n += self.keep(&mut c, account, b.id, fetched)?;
            }
        }
        c.logout();
        Ok(n)
    }

    // ---- reading ----

    pub fn message(&self, id: i64) -> Result<Message> {
        self.store().message(id)?.ok_or_else(|| MailError::Input("That message is no longer here.".into()))
    }

    pub fn show(&self, id: i64, pictures: bool) -> Result<Shown> {
        let m = self.message(id)?;
        let inside = self.store().pictures(id)?;
        let mut incomplete = !m.has_body;
        let text = m.text.clone().unwrap_or_default();
        let (body, blocked) = match m.html.as_deref().filter(|h| !h.trim().is_empty()) {
            Some(h) => {
                let find = |cid: &str| inside.iter().find(|p| p.0 == cid).map(|p| format!("data:{};base64,{}", p.1, encode_base64(&p.2)));
                let lower = h.to_lowercase();
                incomplete |= m.parts.iter().any(|p| p.size <= LARGEST_PICTURE && p.cid.as_ref().map(|c| lower.contains(&format!("cid:{}", c.to_lowercase())) && find(c).is_none()).unwrap_or(false));
                let s = html::sanitize(h, pictures, &find);
                (s.html, s.blocked)
            }
            None => (html::from_plain(&text), 0),
        };
        let otp = find_otp(&m.subject, &text, m.from.as_ref().map(|f| f.display_name()).as_deref()).and_then(|o| o.code);
        Ok(Shown { page: html::page(&body, pictures), text, blocked, incomplete, otp, message: m })
    }

    // ---- acting, with undo ----

    /// "read", "unread", "star", "unstar", "archive", "trash" or "inbox".
    pub fn act(&self, ids: &[i64], action: &str) -> Result<Done> {
        let s = self.store();
        let token = s.next_token()?;
        let due = now() + UNDO_SECONDS;
        let mut count = 0;
        let mut label = "";
        s.db.together(|| {
            for id in ids {
                let Some(m) = s.message(*id)? else { continue };
                let here = m.moved_to.unwrap_or(m.mailbox);
                let role = s.mailbox(here)?.map(|b| b.role).unwrap_or_default();
                let flags = match action {
                    "read" => Some((SEEN, 0, "Marked read")),
                    "unread" => Some((0, SEEN, "Marked unread")),
                    "star" => Some((FLAGGED, 0, "Starred")),
                    "unstar" => Some((0, FLAGGED, "Unstarred")),
                    _ => None,
                };
                if let Some((add, remove, l)) = flags {
                    let after = m.flags & !remove | add;
                    if after != m.flags {
                        s.set_flags(m.id, after)?;
                        s.queue(token, &m, "flags", add, remove, None, None, due)?;
                        count += 1;
                        label = l;
                    }
                    continue;
                }
                let (dest, wanted, l) = match action {
                    "archive" => (s.archive(&m.account)?, "archive", "Archived"),
                    "trash" if role == "trash" => {
                        s.set_moved(m.id, Some(-1))?;
                        s.queue(token, &m, "delete", 0, 0, None, None, due)?;
                        count += 1;
                        label = "Deleted forever";
                        continue;
                    }
                    "trash" => (s.mailbox_by_role(&m.account, "trash")?, "trash", "Moved to Trash"),
                    "inbox" => (s.mailbox_by_role(&m.account, "inbox")?, "inbox", "Moved to Inbox"),
                    _ => return Err(MailError::Input("unknown action".into())),
                };
                if dest.as_ref().map(|d| d.id == here).unwrap_or(false) {
                    continue;
                }
                s.set_moved(m.id, Some(dest.as_ref().map(|d| d.id).unwrap_or(-1)))?;
                s.queue(token, &m, "move", 0, 0, dest.map(|d| d.id), Some(wanted), due)?;
                count += 1;
                label = l;
            }
            Ok(())
        })?;
        Ok(Done { token, label: label.into(), count })
    }

    /// Takes an action back: not telling the server if it has not heard, and telling it the opposite if it has.
    pub fn undo(&self, token: i64) -> Result<()> {
        let s = self.store();
        s.db.together(|| {
            for (op, done, origin) in s.ops_of(token)? {
                let Some(m) = s.message(op.message)? else { continue };
                if op.kind == "flags" {
                    s.set_flags(m.id, m.flags & !op.add | op.remove)?;
                    if done {
                        s.queue(0, &m, "flags", op.remove, op.add, None, None, now())?;
                    }
                } else if done {
                    s.set_moved(m.id, Some(origin))?;
                    s.queue(0, &m, "move", 0, 0, Some(origin), None, now())?;
                } else {
                    s.set_moved(m.id, Some(origin).filter(|o| *o != m.mailbox))?;
                }
                s.drop_op(op.id)?;
            }
            Ok(())
        })
    }

    /// Does what is due now, for every account. Answers in how many seconds something else will be, and what went wrong.
    pub fn flush(&self) -> Result<(Option<i64>, Option<MailError>)> {
        let (accounts, _) = self.store().work(now())?;
        let mut wrong = None;
        for id in accounts {
            let line = self.line(&id);
            let _one = line.lock().unwrap_or_else(|e| e.into_inner());
            let Ok(a) = self.account(&id) else { continue };
            let go = || -> Result<()> {
                if !self.store().due_ops(&id, now())?.is_empty() {
                    let mut c = self.imap(&a)?;
                    self.flush_ops(&a, &mut c)?;
                    c.logout();
                }
                self.send_due(&a)
            };
            if let Err(e) = go() {
                wrong = Some(e);
            }
        }
        Ok((self.store().work(now())?.1.map(|t| (t - now()).max(1)), wrong))
    }

    fn flush_ops(&self, a: &Account, c: &mut ImapClient) -> Result<()> {
        let ops = self.store().due_ops(&a.id, now())?;
        // Runs of the same thing in the same folder go as one command, and the order between runs is kept.
        let same = |x: &Op, y: &Op| x.mailbox == y.mailbox && x.kind == y.kind && x.add == y.add && x.remove == y.remove && x.dest == y.dest && x.dest_role == y.dest_role;
        let mut i = 0;
        while i < ops.len() {
            let mut j = i + 1;
            while j < ops.len() && j - i < 200 && same(&ops[i], &ops[j]) && !ops[i..j].iter().any(|o| o.message == ops[j].message) {
                j += 1;
            }
            let group = &ops[i..j];
            match self.do_ops(a, c, group) {
                Ok(()) => {}
                Err(MailError::Refused(_)) => {
                    let s = self.store();
                    for o in group {
                        if o.attempts >= 4 {
                            // The server will not have it. Show what is true there instead of what was wished here.
                            if o.kind != "flags" {
                                s.set_moved(o.message, None)?;
                            }
                            s.drop_op(o.id)?;
                        } else {
                            s.delay_op(o.id, now() + (30 << o.attempts))?;
                        }
                    }
                }
                Err(e) => return Err(e),
            }
            i = j;
        }
        Ok(())
    }

    fn do_ops(&self, a: &Account, c: &mut ImapClient, group: &[Op]) -> Result<()> {
        // An earlier change in this round may have moved a message: go by where it is now.
        let mut ops = Vec::new();
        for o in group {
            if let Some(m) = self.store().message(o.message)? {
                ops.push(Op { uid: m.uid, mailbox: m.mailbox, ..o.clone() });
            }
        }
        ops.retain(|o| o.uid > 0);
        let Some(first) = ops.first().cloned() else { return Ok(()) };
        ops.retain(|o| o.mailbox == first.mailbox);
        let uids = sequence_set(&ops.iter().map(|o| o.uid).collect::<Vec<_>>());
        // A folder to put things in that the server doesn't have yet.
        let mut dest = match first.dest {
            Some(d) => self.store().mailbox(d)?,
            None => None,
        };
        if first.kind == "move" && dest.is_none() {
            let role = first.dest_role.as_deref().unwrap_or("archive");
            dest = if role == "archive" { self.store().archive(&a.id)? } else { self.store().mailbox_by_role(&a.id, role)? };
            if dest.is_none() {
                c.create(if role == "trash" { "Trash" } else { "Archive" })?;
                let folders = self.folders(c)?;
                self.store().save_mailboxes(&a.id, &folders)?;
                dest = self.store().mailbox_by_role(&a.id, role)?;
            }
        }
        self.select_checked(c, first.mailbox)?;
        match first.kind.as_str() {
            "flags" => {
                if first.add != 0 {
                    c.store_flags(&uids, true, &flag_names(first.add))?;
                }
                if first.remove != 0 {
                    c.store_flags(&uids, false, &flag_names(first.remove))?;
                }
                let s = self.store();
                ops.iter().try_for_each(|o| s.finish_op(o.id))
            }
            "delete" => {
                c.expunge(&uids)?;
                let s = self.store();
                ops.iter().try_for_each(|o| s.delete(o.message))
            }
            _ => {
                let dest = dest.ok_or_else(|| MailError::Refused("there is no folder to move this to".into()))?;
                if dest.id == first.mailbox {
                    let s = self.store();
                    return ops.iter().try_for_each(|o| s.set_moved(o.message, None).and_then(|_| s.finish_op(o.id)));
                }
                let went = c.move_to(&uids, &dest.raw)?;
                let s = self.store();
                s.db.together(|| {
                    for o in &ops {
                        match went.iter().find(|(from, _)| *from == o.uid) {
                            Some((_, uid)) => s.finish_op(o.id).and_then(|_| s.arrived(o.message, dest.id, *uid))?,
                            // The server doesn't say what it is called there; it will turn up when that folder is opened.
                            None => s.delete(o.message)?,
                        }
                    }
                    Ok(())
                })
            }
        }
    }

    // ---- writing ----

    fn source(&self, m: &Message) -> Source {
        Source { from: m.from.clone(), reply_to: m.people.reply_to.clone(), to: m.people.to.clone(), cc: m.people.cc.clone(), subject: m.subject.clone(), date: m.date,
            text: m.text.clone().unwrap_or_else(|| m.preview.clone()), message_id: m.message_id.clone(), references: m.references.clone() }
    }

    fn blank(account: String, kind: &str) -> OutgoingRow {
        OutgoingRow { id: 0, account, state: "draft".into(), to: String::new(), cc: String::new(), bcc: String::new(), subject: String::new(), text: String::new(), in_reply_to: None,
            references: vec![], source: None, kind: kind.into(), message_id: None, tz: 0, due: 0, attempts: 0, error: None, updated: now() }
    }

    /// A draft that is not kept until something is changed in it. `kind`: "new", "reply", "replyAll" or "forward".
    pub fn draft(&self, kind: &str, source: Option<i64>, account: Option<&str>, tz: i64) -> Result<OutgoingRow> {
        let Some(id) = source else {
            let accounts = self.store().accounts()?;
            let a = accounts.iter().find(|a| Some(a.id.as_str()) == account).or(accounts.first()).ok_or_else(|| MailError::Input("Add an account first.".into()))?;
            return Ok(OutgoingRow { tz, ..Self::blank(a.id.clone(), "new") });
        };
        let m = self.message(id)?;
        let me = self.account(&m.account)?.email;
        let s = self.source(&m);
        let d = if kind == "forward" { compose::forward(&s, tz) } else { compose::reply(&s, &me, kind == "replyAll", tz) };
        Ok(OutgoingRow { to: compose::render(&d.to), cc: compose::render(&d.cc), subject: d.subject, text: d.text, in_reply_to: d.in_reply_to, references: d.references, source: Some(id), tz, ..Self::blank(m.account, kind) })
    }

    /// Fetches the files of a message being forwarded into its draft. Answers how many could not be had.
    pub fn carry_attachments(&self, draft: i64, source: i64) -> Result<usize> {
        let m = self.message(source)?;
        let mut missing = 0;
        for p in m.parts.iter().filter(|p| p.cid.is_none()) {
            match self.attachment(source, &p.id) {
                Ok((name, mime, bytes)) => {
                    self.store().attach(draft, &name, &mime, bytes)?;
                }
                Err(_) => missing += 1,
            }
        }
        Ok(missing)
    }

    /// Checks a draft and queues it. It goes after `hold` seconds, or when `flush` is next called after that.
    pub fn send(&self, mut o: OutgoingRow, hold: i64) -> Result<i64> {
        let a = self.account(&o.account)?;
        if a.smtp.is_none() {
            return Err(MailError::Input("This account has no sending server, so it can only read mail.".into()));
        }
        let mut people = 0;
        for f in [&o.to, &o.cc, &o.bcc] {
            people += compose::parse_addresses(f).map_err(MailError::Input)?.len();
        }
        if people == 0 {
            return Err(MailError::Input("Say who this is for.".into()));
        }
        o.state = "queued".into();
        o.error = None;
        o.attempts = 0;
        o.due = now() + hold;
        o.updated = now();
        self.store().save_outgoing(&o)
    }

    /// Takes a message back before it goes. None once it has.
    pub fn recall(&self, id: i64) -> Result<Option<OutgoingRow>> {
        let s = self.store();
        match s.outgoing(id)? {
            Some(mut o) if o.state == "queued" || o.state == "failed" => {
                o.state = "draft".into();
                s.save_outgoing(&o)?;
                Ok(Some(o))
            }
            _ => Ok(None),
        }
    }

    fn send_due(&self, a: &Account) -> Result<()> {
        let mut wrong = None;
        let due = self.store().due_outgoing(&a.id, now())?;
        for o in due {
            if !self.store().claim_outgoing(o.id)? {
                continue;
            }
            match self.send_one(a, &o) {
                Ok(()) => self.store().delete_outgoing(o.id)?,
                Err(e) => {
                    let mut o = o;
                    o.error = Some(e.to_string());
                    o.attempts += 1;
                    let again = e.is_temporary() && o.attempts < 8;
                    o.state = if again { "queued" } else { "failed" }.into();
                    o.due = now() + (60 << o.attempts.min(6));
                    self.store().save_outgoing(&o)?;
                    wrong = Some(e);
                }
            }
        }
        wrong.map(Err).unwrap_or(Ok(()))
    }

    fn send_one(&self, a: &Account, o: &OutgoingRow) -> Result<()> {
        let smtp = a.smtp.as_ref().ok_or_else(|| MailError::Input("This account has no sending server.".into()))?;
        let people = |s: &str| compose::parse_addresses(s).map_err(MailError::Input);
        let attachments = {
            let s = self.store();
            s.attached(o.id)?.into_iter().map(|(id, name, mime, _)| Ok(Attachment { name, mime, bytes: s.attached_bytes(id)? })).collect::<Result<Vec<_>>>()?
        };
        let message = Outgoing {
            from: EmailAddress { address: a.email.clone(), name: Some(a.name.clone()).filter(|n| !n.is_empty()) },
            to: people(&o.to)?, cc: people(&o.cc)?, bcc: people(&o.bcc)?, subject: o.subject.clone(), text: o.text.clone(), in_reply_to: o.in_reply_to.clone(), references: o.references.clone(),
            message_id: compose::new_message_id(&a.email), date: now(), offset: o.tz, attachments,
        };
        let password = self.secrets.get(&a.id).ok_or(MailError::NoPassword)?;
        let mut c = SmtpClient::connect(&*self.connector, smtp)?;
        c.login(&a.username, &password)?;
        c.send(&a.email, &message.recipients(), &message.build(false))?;
        c.quit();
        // It has gone. Nothing below may make it look as if it had not.
        let _ = self.after_sending(a, o, &message);
        Ok(())
    }

    /// Files a copy in Sent unless the server did, and marks what was answered.
    fn after_sending(&self, a: &Account, o: &OutgoingRow, message: &Outgoing) -> Result<()> {
        if let Some(m) = o.source.and_then(|id| self.message(id).ok()) {
            let bit = if o.kind == "forward" { FORWARDED } else { ANSWERED };
            let s = self.store();
            s.set_flags(m.id, m.flags | bit)?;
            s.queue(0, &m, "flags", bit, 0, None, None, now())?;
        }
        let mut c = self.imap(a)?;
        let sent = self.store().mailbox_by_role(&a.id, "sent")?;
        if let Some(sent) = sent {
            std::thread::sleep(self.sent_copy_wait);
            c.select(&sent.raw)?;
            if c.search_message_id(&message.message_id)?.is_empty() {
                c.append(&sent.raw, &message.build(true))?;
            }
        }
        self.flush_ops(a, &mut c)?;
        c.logout();
        Ok(())
    }

    /// (all, unread) of the inbox for the headline.
    pub fn inbox_count(&self, account: &str) -> Result<(i64, i64)> {
        self.store().count(&Filter { account: account.into(), role: Some("inbox".into()), ..Default::default() })
    }
}

fn decode_text(p: &BodyPart, raw: &[u8]) -> String {
    let bytes = decode_transfer(raw, Some(&p.encoding));
    let declared = p.charset.as_deref().filter(|c| !(c.eq_ignore_ascii_case("us-ascii") && !bytes.is_ascii()));
    let text = decode_charset(&bytes, Some(declared.unwrap_or_else(|| sniff(&bytes)))).replace("\r\n", "\n");
    if p.flowed { html::unflow(&text, p.del_sp) } else { text }
}
