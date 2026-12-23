//! The IMAP session: sign in, list folders, fetch, move, flag, search, append. Works on any stream a
//! `Connector` gives, so the same code runs against scripted bytes, the test server and a provider.
//! Credentials never reach an error text or a log; there is no log.

use crate::envelope::{parse_internal_date, parse_message_ids, Envelope};
use crate::error::{MailError, Result};
use crate::imap::{parse_response, quote, utf7_decode, utf7_encode, ImapResponse, ImapValue};
use crate::mime::encode_base64;
use crate::net::{Connector, Endpoint, Opened, Proto, Stream};
use crate::structure::BodyPart;

pub const SEEN: i64 = 1;
pub const FLAGGED: i64 = 2;
pub const ANSWERED: i64 = 4;
pub const FORWARDED: i64 = 8;
pub const DELETED: i64 = 16;

const FLAG_NAMES: &[(i64, &str)] = &[(SEEN, "\\Seen"), (FLAGGED, "\\Flagged"), (ANSWERED, "\\Answered"), (FORWARDED, "$Forwarded"), (DELETED, "\\Deleted")];

pub fn flag_names(bits: i64) -> String {
    FLAG_NAMES.iter().filter(|(b, _)| bits & b != 0).map(|(_, n)| *n).collect::<Vec<_>>().join(" ")
}

fn flag_bits(v: &ImapValue) -> i64 {
    v.items().iter().filter_map(|f| f.text()).fold(0, |acc, f| acc | FLAG_NAMES.iter().find(|(_, n)| n.eq_ignore_ascii_case(&f)).map(|(b, _)| *b).unwrap_or(0))
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct Selected {
    pub exists: i64,
    pub uid_validity: i64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Listed {
    /// As the server names it (modified UTF-7), which is what every later command must send.
    pub raw: String,
    pub name: String,
    pub delimiter: Option<char>,
    pub attributes: Vec<String>,
}

#[derive(Debug, Clone, Default)]
pub struct Fetched {
    pub uid: i64,
    pub flags: Option<i64>,
    pub received: Option<i64>,
    pub envelope: Option<Envelope>,
    pub structure: Option<BodyPart>,
    pub references: Vec<String>,
    /// `BODY[section]` contents by upper-cased section name.
    pub sections: Vec<(String, Vec<u8>)>,
}

impl Fetched {
    pub fn section(&self, name: &str) -> Option<&[u8]> {
        self.sections.iter().find(|(n, _)| n.eq_ignore_ascii_case(name)).map(|(_, b)| b.as_slice())
    }

    fn from(values: &[ImapValue]) -> Option<Fetched> {
        let items = values.first()?.items();
        let mut out = Fetched::default();
        let mut i = 0;
        while i + 1 < items.len() {
            let key = items[i].text().unwrap_or_default().to_uppercase();
            let v = &items[i + 1];
            match key.as_str() {
                "UID" => out.uid = v.long().unwrap_or(0),
                "FLAGS" => out.flags = Some(flag_bits(v)),
                "INTERNALDATE" => out.received = v.text().and_then(|t| parse_internal_date(&t)),
                "ENVELOPE" => out.envelope = Envelope::parse(v),
                "BODYSTRUCTURE" => out.structure = BodyPart::parse(v),
                k if k.starts_with("BODY[") => {
                    let section = k[5..].split(']').next().unwrap_or("").to_string();
                    let bytes = v.bytes().unwrap_or_default();
                    if section.starts_with("HEADER.FIELDS") {
                        out.references = references(&bytes);
                    }
                    out.sections.push((section, bytes));
                }
                _ => {}
            }
            i += 2;
        }
        (out.uid > 0).then_some(out)
    }
}

fn references(header: &[u8]) -> Vec<String> {
    let text = String::from_utf8_lossy(header);
    let lower = text.to_ascii_lowercase();
    lower.find("references:").map(|p| parse_message_ids(&text[p..])).unwrap_or_default()
}

/// Where a moved message went, when the server says (UIDPLUS).
pub type CopyUid = Vec<(i64, i64)>;

enum Arg<'a> {
    Text(&'a str),
    Literal(&'a [u8]),
}

pub struct ImapClient {
    stream: Box<dyn Stream>,
    buf: Vec<u8>,
    tags: u32,
    capabilities: Vec<String>,
}

impl ImapClient {
    pub fn connect(connector: &dyn Connector, to: &Endpoint) -> Result<Self> {
        Self::open(connector.open(to, Proto::Imap)?)
    }

    pub fn open(opened: Opened) -> Result<Self> {
        let mut c = ImapClient { stream: opened.stream, buf: Vec::new(), tags: 0, capabilities: Vec::new() };
        if !opened.greeted {
            let greeting = c.next_response()?;
            if !greeting.is_ok() {
                return Err(MailError::Refused(status_text(&greeting)));
            }
        }
        Ok(c)
    }

    fn next_response(&mut self) -> Result<ImapResponse> {
        // A literal says how much is still to come, so a large message is not re-parsed for every packet.
        let mut wanted = 0;
        loop {
            if self.buf.len() >= wanted {
                if let Some((r, used)) = parse_response(&self.buf).map_err(|e| MailError::Protocol(e.0))? {
                    self.buf.drain(..used);
                    return Ok(r);
                }
                wanted = self.buf.len() + (self.buf.len() / 4).min(1 << 20);
            }
            let mut chunk = [0u8; 32 * 1024];
            let n = self.stream.read(&mut chunk).map_err(|_| MailError::Closed)?;
            if n == 0 {
                return Err(MailError::Closed);
            }
            self.buf.extend_from_slice(&chunk[..n]);
            if self.buf.ends_with(b"\r\n") {
                wanted = 0;
            }
            if self.buf.len() > 96 * 1024 * 1024 {
                return Err(MailError::Protocol("an answer larger than this app accepts".into()));
            }
        }
    }

    fn send(&mut self, bytes: &[u8]) -> Result<()> {
        self.stream.write_all(bytes).and_then(|_| self.stream.flush()).map_err(|_| MailError::Closed)
    }

    fn run(&mut self, parts: &[Arg]) -> Result<(Vec<ImapResponse>, ImapResponse)> {
        self.tags += 1;
        let tag = format!("A{}", self.tags);
        let mut out = format!("{tag} ").into_bytes();
        let mut untagged = Vec::new();
        for p in parts {
            match p {
                Arg::Text(t) => out.extend_from_slice(t.as_bytes()),
                Arg::Literal(b) => {
                    out.extend_from_slice(format!("{{{}}}\r\n", b.len()).as_bytes());
                    self.send(&out)?;
                    out.clear();
                    loop {
                        match self.next_response()? {
                            ImapResponse::Continuation(_) => break,
                            r if is_tagged(&r, &tag) => return Err(MailError::Refused(status_text(&r))),
                            r => untagged.push(r),
                        }
                    }
                    out.extend_from_slice(b);
                }
            }
        }
        out.extend_from_slice(b"\r\n");
        self.send(&out)?;
        loop {
            let r = self.next_response()?;
            if is_tagged(&r, &tag) {
                return Ok((untagged, r));
            }
            untagged.push(r);
        }
    }

    /// A command that must succeed: its untagged answers and its final status.
    fn ok(&mut self, parts: &[Arg]) -> Result<(Vec<ImapResponse>, ImapResponse)> {
        let (u, r) = self.run(parts)?;
        if r.is_ok() { Ok((u, r)) } else { Err(MailError::Refused(status_text(&r))) }
    }

    pub fn has(&self, capability: &str) -> bool {
        self.capabilities.iter().any(|c| c.eq_ignore_ascii_case(capability))
    }

    fn refresh_capabilities(&mut self) -> Result<()> {
        let (u, _) = self.ok(&[Arg::Text("CAPABILITY")])?;
        for r in u {
            if let ImapResponse::Data { keyword, values, .. } = r {
                if keyword == "CAPABILITY" {
                    self.capabilities = values.iter().filter_map(|v| v.text()).collect();
                }
            }
        }
        Ok(())
    }

    pub fn login(&mut self, user: &str, password: &str) -> Result<()> {
        if user.contains(['\r', '\n', '\0']) || password.contains(['\r', '\n', '\0']) {
            return Err(MailError::Input("The username or password contains a line break.".into()));
        }
        self.refresh_capabilities()?;
        let status = if self.has("AUTH=PLAIN") {
            self.sasl_plain(user, password)?
        } else {
            self.run(&[Arg::Text("LOGIN "), Arg::Literal(user.as_bytes()), Arg::Text(" "), Arg::Literal(password.as_bytes())]).map(|(_, r)| r).or_else(|e| match e {
                MailError::Refused(t) => Err(MailError::Auth(Some(t))),
                e => Err(e),
            })?
        };
        if !status.is_ok() {
            return Err(MailError::Auth(Some(status_text(&status))));
        }
        self.refresh_capabilities()
    }

    fn sasl_plain(&mut self, user: &str, password: &str) -> Result<ImapResponse> {
        let secret = encode_base64(format!("\0{user}\0{password}").as_bytes());
        self.tags += 1;
        let tag = format!("A{}", self.tags);
        let mut sent = self.has("SASL-IR");
        let first = if sent { format!("{tag} AUTHENTICATE PLAIN {secret}\r\n") } else { format!("{tag} AUTHENTICATE PLAIN\r\n") };
        self.send(first.as_bytes())?;
        loop {
            match self.next_response()? {
                ImapResponse::Continuation(_) => {
                    let line = if sent { "\r\n".to_string() } else { format!("{secret}\r\n") };
                    sent = true;
                    self.send(line.as_bytes())?;
                }
                r if is_tagged(&r, &tag) => return Ok(r),
                _ => {}
            }
        }
    }

    pub fn list(&mut self) -> Result<Vec<Listed>> {
        let cmd = if self.has("SPECIAL-USE") && self.has("LIST-EXTENDED") { "LIST \"\" \"*\" RETURN (SPECIAL-USE)" } else { "LIST \"\" \"*\"" };
        let (u, _) = self.ok(&[Arg::Text(cmd)])?;
        Ok(u.iter()
            .filter_map(|r| match r {
                ImapResponse::Data { keyword, values, .. } if keyword == "LIST" || keyword == "XLIST" => {
                    let raw = values.get(2)?.text()?;
                    Some(Listed {
                        name: utf7_decode(&raw),
                        raw,
                        delimiter: values.get(1).and_then(|v| v.text()).and_then(|t| t.chars().next()),
                        attributes: values.first()?.items().iter().filter_map(|v| v.text()).map(|t| t.to_lowercase()).collect(),
                    })
                }
                _ => None,
            })
            .collect())
    }

    pub fn select(&mut self, raw_name: &str) -> Result<Selected> {
        let (u, _) = self.ok(&[Arg::Text("SELECT "), Arg::Text(&quote(raw_name))])?;
        let mut out = Selected::default();
        for r in &u {
            match r {
                ImapResponse::Data { number: Some(n), keyword, .. } if keyword == "EXISTS" => out.exists = *n,
                ImapResponse::Status { code: Some(c), .. } if c.name == "UIDVALIDITY" => out.uid_validity = c.values.first().and_then(|v| v.long()).unwrap_or(0),
                _ => {}
            }
        }
        Ok(out)
    }

    /// Makes a folder and answers its server name.
    pub fn create(&mut self, name: &str) -> Result<String> {
        let raw = utf7_encode(name);
        self.ok(&[Arg::Text("CREATE "), Arg::Text(&quote(&raw))])?;
        let _ = self.run(&[Arg::Text("SUBSCRIBE "), Arg::Text(&quote(&raw))])?;
        Ok(raw)
    }

    /// `set` is a sequence set of UIDs, or of positions when `by_uid` is false.
    pub fn fetch(&mut self, set: &str, items: &str, by_uid: bool) -> Result<Vec<Fetched>> {
        let cmd = format!("{}FETCH {set} ({items})", if by_uid { "UID " } else { "" });
        let (u, _) = self.ok(&[Arg::Text(&cmd)])?;
        Ok(u.iter()
            .filter_map(|r| match r {
                ImapResponse::Data { keyword, values, .. } if keyword == "FETCH" => Fetched::from(values),
                _ => None,
            })
            .collect())
    }

    pub fn store_flags(&mut self, uids: &str, add: bool, names: &str) -> Result<()> {
        self.ok(&[Arg::Text(&format!("UID STORE {uids} {}FLAGS.SILENT ({names})", if add { "+" } else { "-" }))]).map(|_| ())
    }

    /// Moves, and says where each message went when the server does. Without MOVE it is a copy and a delete.
    pub fn move_to(&mut self, uids: &str, raw_dest: &str) -> Result<CopyUid> {
        let dest = quote(raw_dest);
        if self.has("MOVE") {
            let (u, r) = self.ok(&[Arg::Text(&format!("UID MOVE {uids} {dest}"))])?;
            return Ok(copy_uid(u.iter().chain([&r])));
        }
        let (u, r) = self.ok(&[Arg::Text(&format!("UID COPY {uids} {dest}"))])?;
        let map = copy_uid(u.iter().chain([&r]));
        self.expunge(uids)?;
        Ok(map)
    }

    /// Deletes these messages for good. Without UIDPLUS they are only marked: a bare EXPUNGE would also
    /// remove whatever another app had marked, which nobody here asked for.
    pub fn expunge(&mut self, uids: &str) -> Result<()> {
        self.store_flags(uids, true, "\\Deleted")?;
        if self.has("UIDPLUS") {
            self.ok(&[Arg::Text(&format!("UID EXPUNGE {uids}"))])?;
        }
        Ok(())
    }

    pub fn search_text(&mut self, text: &str) -> Result<Vec<i64>> {
        self.search(&[Arg::Text("UID SEARCH CHARSET UTF-8 TEXT "), Arg::Literal(text.as_bytes())])
    }

    pub fn search_uids(&mut self, set: &str) -> Result<Vec<i64>> {
        self.search(&[Arg::Text(&format!("UID SEARCH UID {set}"))])
    }

    pub fn search_message_id(&mut self, id: &str) -> Result<Vec<i64>> {
        self.search(&[Arg::Text("UID SEARCH HEADER Message-ID "), Arg::Text(&quote(id))])
    }

    fn search(&mut self, parts: &[Arg]) -> Result<Vec<i64>> {
        let (u, _) = self.ok(parts)?;
        Ok(u.iter()
            .filter_map(|r| match r {
                ImapResponse::Data { keyword, values, .. } if keyword == "SEARCH" => Some(values.iter().filter_map(|v| v.long()).collect::<Vec<_>>()),
                _ => None,
            })
            .flatten()
            .collect())
    }

    pub fn append(&mut self, raw_name: &str, message: &[u8]) -> Result<()> {
        self.ok(&[Arg::Text(&format!("APPEND {} (\\Seen) ", quote(raw_name))), Arg::Literal(message)]).map(|_| ())
    }

    pub fn logout(&mut self) {
        let _ = self.run(&[Arg::Text("LOGOUT")]);
    }
}

fn is_tagged(r: &ImapResponse, tag: &str) -> bool {
    matches!(r, ImapResponse::Status { tag: Some(t), .. } if t == tag)
}

fn status_text(r: &ImapResponse) -> String {
    match r {
        ImapResponse::Status { text, kind, .. } => if text.is_empty() { kind.clone() } else { text.clone() },
        _ => "an answer that isn't one".into(),
    }
}

fn copy_uid<'a>(rs: impl Iterator<Item = &'a ImapResponse>) -> CopyUid {
    for r in rs {
        if let ImapResponse::Status { code: Some(c), .. } = r {
            if c.name == "COPYUID" && c.values.len() >= 3 {
                let set = |i: usize| crate::imap::parse_sequence_set(&c.values[i].text().unwrap_or_default(), 0);
                return set(1).into_iter().zip(set(2)).collect();
            }
        }
    }
    Vec::new()
}
