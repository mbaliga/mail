//! BODYSTRUCTURE: what a message is made of, so that only the parts a person reads are fetched.
//! Part ids follow RFC 3501 section 6.4.5.

use crate::imap::ImapValue;
use crate::mime::{decode_charset, decode_encoded_words};

#[derive(Debug, Clone, PartialEq, Default)]
pub struct BodyPart {
    pub id: String,
    /// Lower case, "text/plain".
    pub mime: String,
    pub charset: Option<String>,
    pub file_name: Option<String>,
    pub content_id: Option<String>,
    pub disposition: Option<String>,
    pub encoding: String,
    pub size: i64,
    pub flowed: bool,
    pub del_sp: bool,
    pub children: Vec<BodyPart>,
}

/// `("name" "value" ...)`, with RFC 2231 continuations and charsets put back together.
fn params(v: Option<&ImapValue>) -> Vec<(String, String)> {
    let items = v.map(|v| v.items()).unwrap_or(&[]);
    let mut plain: Vec<(String, String)> = Vec::new();
    let mut extended: Vec<(String, u32, bool, String)> = Vec::new();
    for pair in items.chunks_exact(2) {
        let (Some(k), Some(v)) = (pair[0].text(), pair[1].text()) else { continue };
        let k = k.to_lowercase();
        match k.split_once('*') {
            None => plain.push((k, decode_encoded_words(&v))),
            Some((name, rest)) => {
                let encoded = rest.is_empty() || rest.ends_with('*');
                extended.push((name.to_string(), rest.trim_end_matches('*').parse().unwrap_or(0), encoded, v));
            }
        }
    }
    extended.sort_by(|a, b| (&a.0, a.1).cmp(&(&b.0, b.1)));
    let mut names: Vec<String> = extended.iter().map(|e| e.0.clone()).collect();
    names.dedup();
    for name in names {
        let (mut bytes, mut charset) = (Vec::new(), None);
        for (_, n, encoded, v) in extended.iter().filter(|e| e.0 == name) {
            let mut v = v.as_str();
            if *encoded && *n == 0 {
                let mut it = v.splitn(3, '\'');
                if let (Some(cs), Some(_), Some(rest)) = (it.next(), it.next(), it.next()) {
                    charset = Some(cs.to_string());
                    v = rest;
                }
            }
            if *encoded { bytes.extend(percent_decode(v)) } else { bytes.extend(v.as_bytes()) }
        }
        plain.retain(|(k, _)| *k != name);
        plain.push((name, decode_charset(&bytes, charset.as_deref())));
    }
    plain
}

pub fn percent_decode(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        let hex = |c: u8| (c as char).to_digit(16);
        if b[i] == b'%' && i + 2 < b.len() {
            if let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    out
}

impl BodyPart {
    pub fn parse(v: &ImapValue) -> Option<BodyPart> {
        Self::node(v, "", 0)
    }

    fn node(v: &ImapValue, prefix: &str, depth: usize) -> Option<BodyPart> {
        let f = v.items();
        if f.is_empty() || depth > 24 {
            return None;
        }
        let child_id = |n: usize| if prefix.is_empty() { n.to_string() } else { format!("{prefix}.{n}") };
        if matches!(f[0], ImapValue::List(_)) {
            let kids: Vec<&ImapValue> = f.iter().take_while(|x| matches!(x, ImapValue::List(_))).collect();
            let subtype = f.get(kids.len()).and_then(|x| x.text()).unwrap_or_else(|| "mixed".into()).to_lowercase();
            return Some(BodyPart {
                id: prefix.to_string(),
                mime: format!("multipart/{subtype}"),
                children: kids.iter().enumerate().filter_map(|(i, k)| Self::node(k, &child_id(i + 1), depth + 1)).collect(),
                ..Default::default()
            });
        }
        let text = |i: usize| f.get(i).and_then(|x| x.text());
        let mime = format!("{}/{}", text(0)?.to_lowercase(), text(1).unwrap_or_default().to_lowercase());
        let p = params(f.get(2));
        let get = |ps: &[(String, String)], k: &str| ps.iter().find(|(n, _)| n == k).map(|(_, v)| v.clone()).filter(|v| !v.trim().is_empty());
        // The fields after the size differ by type: text has lines, an attached message has an envelope, a body and lines.
        let after = if mime == "message/rfc822" { 10 } else if mime.starts_with("text/") { 8 } else { 7 };
        let disposition = f.get(after + 1).map(|d| d.items()).unwrap_or(&[]);
        let dp = params(disposition.get(1));
        Some(BodyPart {
            id: if prefix.is_empty() { "1".into() } else { prefix.into() },
            charset: get(&p, "charset"),
            file_name: get(&dp, "filename").or_else(|| get(&p, "name")),
            content_id: text(3).map(|c| c.trim().trim_matches(|c| c == '<' || c == '>').to_string()).filter(|c| !c.is_empty()),
            disposition: disposition.first().and_then(|d| d.text()).map(|d| d.to_lowercase()),
            encoding: text(5).unwrap_or_default().to_lowercase(),
            size: f.get(6).and_then(|x| x.long()).unwrap_or(0),
            flowed: get(&p, "format").map(|v| v.eq_ignore_ascii_case("flowed")).unwrap_or(false),
            del_sp: get(&p, "delsp").map(|v| v.eq_ignore_ascii_case("yes")).unwrap_or(false),
            mime,
            children: Vec::new(),
        })
    }

    pub fn is_multipart(&self) -> bool {
        self.mime.starts_with("multipart/")
    }

    pub fn is_attachment(&self) -> bool {
        if self.is_multipart() {
            return false;
        }
        if self.disposition.as_deref() == Some("attachment") || self.mime == "message/rfc822" {
            return true;
        }
        if self.mime.starts_with("text/") && self.file_name.is_none() {
            return false;
        }
        // A picture the HTML shows is part of the body, not something attached to it.
        if self.content_id.is_some() && self.mime.starts_with("image/") {
            return false;
        }
        self.file_name.is_some() || !self.mime.starts_with("text/")
    }

    pub fn leaves(&self) -> Vec<&BodyPart> {
        if self.is_multipart() { self.children.iter().flat_map(|c| c.leaves()).collect() } else { vec![self] }
    }

    pub fn attachments(&self) -> Vec<&BodyPart> {
        self.leaves().into_iter().filter(|p| p.is_attachment()).collect()
    }

    pub fn inline_images(&self) -> Vec<&BodyPart> {
        self.leaves().into_iter().filter(|p| p.content_id.is_some() && p.mime.starts_with("image/")).collect()
    }

    /// The parts that make up the text of the message: (plain, html).
    pub fn body(&self) -> (Option<&BodyPart>, Option<&BodyPart>) {
        let mut found = Vec::new();
        self.collect(&mut found);
        let pick = |m: &str| found.iter().copied().find(|p| p.mime == m);
        (pick("text/plain"), pick("text/html"))
    }

    fn collect<'a>(&'a self, out: &mut Vec<&'a BodyPart>) {
        if self.mime == "multipart/alternative" {
            // Later alternatives are richer (RFC 2046 section 5.1.4); keep both kinds reachable.
            if let Some(rich) = self.children.iter().rev().find(|c| c.mime == "text/html" || c.is_multipart()) {
                rich.collect(out);
            }
            if let Some(plain) = self.children.iter().find(|c| c.mime == "text/plain") {
                out.push(plain);
            }
        } else if self.is_multipart() {
            self.children.iter().for_each(|c| c.collect(out));
        } else if self.mime.starts_with("text/") && !self.is_attachment() {
            out.push(self);
        }
    }
}
