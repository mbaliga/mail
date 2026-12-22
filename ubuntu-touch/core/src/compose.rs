//! Writing: addresses as people type them, replies and forwards, and the RFC 5322 bytes that go out.
//! Ports `mail-core/mime/MimeBuilder.kt` and the Android app's `Drafts.kt`.

use crate::envelope::{format_date, quote_date, EmailAddress};
use crate::mime::{encode_base64_lines, encode_encoded_words, encode_phrase, encode_quoted_printable};
use std::io::Read;

/// "Ada <ada@x.org>, bob@y.org; carol@z.org". What has no address in it is answered as an error.
pub fn parse_addresses(raw: &str) -> Result<Vec<EmailAddress>, String> {
    let mut parts = vec![String::new()];
    let (mut quoted, mut angle) = (false, false);
    for c in raw.chars() {
        match c {
            '"' => quoted = !quoted,
            '<' if !quoted => angle = true,
            '>' if !quoted => angle = false,
            _ => {}
        }
        if !quoted && !angle && matches!(c, ',' | ';' | '\n') { parts.push(String::new()) } else { parts.last_mut().unwrap().push(c) }
    }
    let mut out: Vec<EmailAddress> = Vec::new();
    for p in parts.iter().map(|p| p.trim()).filter(|p| !p.is_empty()) {
        let (name, address) = match (p.rfind('<'), p.rfind('>')) {
            (Some(a), Some(b)) if a < b => (p[..a].trim().trim_matches('"').replace("\\\"", "\"").trim().to_string(), p[a + 1..b].trim()),
            _ => (String::new(), p),
        };
        let ok = address.split_once('@').map(|(l, d)| !l.is_empty() && !d.is_empty() && !d.contains('@') && !d.starts_with('.') && !d.ends_with('.')).unwrap_or(false);
        if !ok || address.contains(|c: char| c.is_whitespace() || c.is_control() || matches!(c, '<' | '>' | ',')) {
            return Err(format!("\"{p}\" isn't an email address."));
        }
        if !out.iter().any(|o| o.address.eq_ignore_ascii_case(address)) {
            out.push(EmailAddress { address: address.to_string(), name: (!name.is_empty()).then_some(name) });
        }
    }
    Ok(out)
}

pub fn render(list: &[EmailAddress]) -> String {
    list.iter()
        .map(|a| match &a.name {
            Some(n) if !n.trim().is_empty() => {
                let n = if n.contains([',', ';', '"', '<', '>', '@']) { format!("\"{}\"", n.replace('"', "\\\"")) } else { n.clone() };
                format!("{n} <{}>", a.address)
            }
            _ => a.address.clone(),
        })
        .collect::<Vec<_>>()
        .join(", ")
}

fn header_addresses(list: &[EmailAddress]) -> String {
    list.iter()
        .map(|a| match &a.name {
            Some(n) if !n.trim().is_empty() => format!("{} <{}>", encode_phrase(&one_line(n)), a.address),
            _ => a.address.clone(),
        })
        .collect::<Vec<_>>()
        .join(", ")
}

/// No header value may carry a line break of its own: that would be a header the person did not write.
fn one_line(s: &str) -> String {
    s.split(|c: char| c.is_control()).filter(|p| !p.is_empty()).collect::<Vec<_>>().join(" ")
}

pub fn random_hex(bytes: usize) -> String {
    let mut b = vec![0u8; bytes];
    if std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut b)).is_err() {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        b.iter_mut().enumerate().for_each(|(i, x)| *x = (t >> (i % 16 * 8)) as u8 ^ (i as u8).wrapping_mul(31));
    }
    b.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn new_message_id(from: &str) -> String {
    format!("ygm.{}@{}", random_hex(14), from.rsplit('@').next().filter(|d| !d.is_empty()).unwrap_or("localhost"))
}

pub struct Attachment {
    pub name: String,
    pub mime: String,
    pub bytes: Vec<u8>,
}

pub struct Outgoing {
    pub from: EmailAddress,
    pub to: Vec<EmailAddress>,
    pub cc: Vec<EmailAddress>,
    pub bcc: Vec<EmailAddress>,
    pub subject: String,
    pub text: String,
    pub in_reply_to: Option<String>,
    pub references: Vec<String>,
    pub message_id: String,
    pub date: i64,
    pub offset: i64,
    pub attachments: Vec<Attachment>,
}

impl Outgoing {
    pub fn recipients(&self) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for a in self.to.iter().chain(&self.cc).chain(&self.bcc) {
            if !out.iter().any(|o| o.eq_ignore_ascii_case(&a.address)) {
                out.push(a.address.clone());
            }
        }
        out
    }

    /// `with_bcc` is for the copy kept in Sent. On the way out a Bcc header would defeat the point of Bcc.
    pub fn build(&self, with_bcc: bool) -> Vec<u8> {
        let mut out = String::new();
        let mut header = |k: &str, v: &str| {
            out.push_str(&fold(&format!("{k}: {v}")));
            out.push_str("\r\n");
        };
        header("Date", &format_date(self.date, self.offset));
        header("From", &header_addresses(std::slice::from_ref(&self.from)));
        if !self.to.is_empty() {
            header("To", &header_addresses(&self.to));
        }
        if !self.cc.is_empty() {
            header("Cc", &header_addresses(&self.cc));
        }
        if with_bcc && !self.bcc.is_empty() {
            header("Bcc", &header_addresses(&self.bcc));
        }
        header("Message-ID", &format!("<{}>", self.message_id));
        if let Some(id) = &self.in_reply_to {
            header("In-Reply-To", &format!("<{}>", one_line(id)));
        }
        if !self.references.is_empty() {
            header("References", &self.references.iter().map(|r| format!("<{}>", one_line(r))).collect::<Vec<_>>().join(" "));
        }
        header("Subject", &encode_encoded_words(&one_line(&self.subject)));
        header("MIME-Version", "1.0");
        header("User-Agent", "You've got Mail");
        let text = format!("Content-Type: text/plain; charset=UTF-8; format=flowed\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n{}\r\n", encode_quoted_printable(&space_stuff(&self.text)));
        if self.attachments.is_empty() {
            out.push_str(&text);
            return out.into_bytes();
        }
        let boundary = format!("=_ygm_{}", random_hex(12));
        out.push_str(&format!("Content-Type: multipart/mixed; boundary=\"{boundary}\"\r\n\r\n--{boundary}\r\n{text}"));
        for a in &self.attachments {
            let mime = if a.mime.contains('/') && !a.mime.contains(|c: char| c.is_whitespace() || c == ';') { a.mime.as_str() } else { "application/octet-stream" };
            out.push_str(&format!("--{boundary}\r\n{}\r\nContent-Transfer-Encoding: base64\r\n{}\r\n\r\n", fold(&format!("Content-Type: {mime}; {}", file_param("name", &a.name))), fold(&format!("Content-Disposition: attachment; {}", file_param("filename", &a.name)))));
            out.push_str(&encode_base64_lines(&a.bytes));
        }
        out.push_str(&format!("--{boundary}--\r\n"));
        out.into_bytes()
    }
}

/// `filename="a.txt"`, or RFC 2231 when the name is not plain ASCII.
fn file_param(key: &str, name: &str) -> String {
    let name = one_line(name);
    if crate::mime::is_plain_ascii(&name) {
        return format!("{key}=\"{}\"", name.replace('\\', "\\\\").replace('"', "\\\""));
    }
    let enc: String = name.bytes().map(|b| if b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_') { (b as char).to_string() } else { format!("%{b:02X}") }).collect();
    format!("{key}*=UTF-8''{enc}")
}

/// RFC 3676: a line that starts with a space or "From " gets one more; a trailing space would mean "goes on".
fn space_stuff(text: &str) -> String {
    text.replace("\r\n", "\n").split('\n').map(|l| if l == "-- " { l.to_string() } else {
        let l = l.trim_end();
        if l.starts_with(' ') || l.starts_with("From ") { format!(" {l}") } else { l.to_string() }
    }).collect::<Vec<_>>().join("\n")
}

/// Header lines of at most 78 columns, broken at spaces (RFC 5322 section 2.2.3).
pub fn fold(line: &str) -> String {
    let mut out = String::new();
    for (i, segment) in line.split("\r\n").enumerate() {
        if i > 0 {
            out.push_str("\r\n");
        }
        let mut col = 0;
        for (j, w) in segment.split(' ').enumerate() {
            let len = w.chars().count() + usize::from(j > 0);
            if col + len > 78 && col > 0 && !w.is_empty() {
                out.push_str("\r\n ");
                out.push_str(w);
                col = len;
            } else {
                if j > 0 {
                    out.push(' ');
                }
                out.push_str(w);
                col += len;
            }
        }
    }
    out
}

pub fn base_subject(s: &str) -> &str {
    let mut s = s.trim();
    'again: loop {
        for p in ["re", "fwd", "fw", "aw", "wg", "tr", "sv", "vs", "antw"] {
            if s.get(..p.len()).map(|h| h.eq_ignore_ascii_case(p)).unwrap_or(false) {
                let rest = s[p.len()..].trim_start();
                let rest = match rest.strip_prefix('[').and_then(|r| r.split_once(']')) {
                    Some((n, r)) if n.chars().all(|c| c.is_ascii_digit()) => r.trim_start(),
                    _ => rest,
                };
                if let Some(r) = rest.strip_prefix(':') {
                    s = r.trim_start();
                    continue 'again;
                }
            }
        }
        return s;
    }
}

/// The message being answered or passed on.
pub struct Source {
    pub from: Option<EmailAddress>,
    pub reply_to: Vec<EmailAddress>,
    pub to: Vec<EmailAddress>,
    pub cc: Vec<EmailAddress>,
    pub subject: String,
    pub date: i64,
    pub text: String,
    pub message_id: Option<String>,
    pub references: Vec<String>,
}

pub struct Draft {
    pub to: Vec<EmailAddress>,
    pub cc: Vec<EmailAddress>,
    pub subject: String,
    pub text: String,
    pub in_reply_to: Option<String>,
    pub references: Vec<String>,
}

fn thread(s: &Source) -> Vec<String> {
    let mut refs = s.references.clone();
    refs.extend(s.message_id.clone().filter(|id| !s.references.contains(id)));
    // The first one names the thread; of the rest the newest matter.
    if refs.len() > 20 {
        refs.drain(1..refs.len() - 19);
    }
    refs
}

pub fn reply(s: &Source, me: &str, all: bool, offset: i64) -> Draft {
    let mine = |a: &EmailAddress| a.address.eq_ignore_ascii_case(me);
    let from_me = s.from.as_ref().map(mine).unwrap_or(false);
    // Answering something I sent carries on to the people I sent it to.
    let first = if from_me { s.to.clone() } else if !s.reply_to.is_empty() { s.reply_to.clone() } else { s.from.clone().into_iter().collect() };
    let mut to: Vec<EmailAddress> = Vec::new();
    for a in first {
        if (from_me || !mine(&a)) && !to.iter().any(|t| t.address.eq_ignore_ascii_case(&a.address)) {
            to.push(a);
        }
    }
    let mut cc: Vec<EmailAddress> = Vec::new();
    if all {
        for a in s.to.iter().chain(&s.cc) {
            if !mine(a) && !to.iter().chain(&cc).any(|t| t.address.eq_ignore_ascii_case(&a.address)) {
                cc.push(a.clone());
            }
        }
    }
    let who = s.from.as_ref().map(|f| f.display_name()).unwrap_or_else(|| "someone".into());
    let quoted = s.text.trim_end().lines().map(|l| if l.is_empty() { ">".into() } else if l.starts_with('>') { format!(">{l}") } else { format!("> {l}") }).collect::<Vec<String>>().join("\n");
    Draft {
        to,
        cc,
        subject: format!("Re: {}", base_subject(&s.subject)),
        text: format!("\n\nOn {}, {who} wrote:\n{quoted}", quote_date(s.date, offset)),
        in_reply_to: s.message_id.clone(),
        references: thread(s),
    }
}

pub fn forward(s: &Source, offset: i64) -> Draft {
    let mut h = String::from("---------- Forwarded message ----------\n");
    h += &format!("From: {}\n", s.from.as_ref().map(|f| render(std::slice::from_ref(f))).unwrap_or_default());
    h += &format!("Date: {}\n", quote_date(s.date, offset));
    h += &format!("Subject: {}\n", s.subject);
    if !s.to.is_empty() {
        h += &format!("To: {}\n", render(&s.to));
    }
    if !s.cc.is_empty() {
        h += &format!("Cc: {}\n", render(&s.cc));
    }
    Draft { to: vec![], cc: vec![], subject: format!("Fwd: {}", base_subject(&s.subject)), text: format!("\n\n{h}\n{}", s.text.trim_end()), in_reply_to: None, references: thread(s) }
}
