//! Getting to a server. A `Connector` hands back a stream that is already encrypted, or an error:
//! there is no way to ask for an unencrypted one, and STARTTLS happens before anything else can be said.

use crate::error::{MailError, Result};
use crate::providers::Security;
use std::io::{Read, Write};

#[derive(Debug, Clone, PartialEq)]
pub struct Endpoint {
    pub host: String,
    pub port: u16,
    pub security: Security,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Proto {
    Imap,
    Smtp,
}

pub trait Stream: Read + Write + Send {}
impl<T: Read + Write + Send> Stream for T {}

pub struct Opened {
    pub stream: Box<dyn Stream>,
    /// With STARTTLS the server greeted us before the encryption began and will not do so again.
    pub greeted: bool,
}

pub trait Connector: Send + Sync {
    fn open(&self, to: &Endpoint, proto: Proto) -> Result<Opened>;
}

/// One line, read a byte at a time on purpose: whatever follows it belongs to the TLS handshake, and
/// bytes read ahead here would be plaintext accepted as if it had come over the encrypted connection.
fn line(s: &mut dyn Read) -> Result<String> {
    let mut out = Vec::new();
    let mut b = [0u8; 1];
    loop {
        let n = s.read(&mut b).map_err(|_| MailError::Closed)?;
        if n == 0 {
            return Err(MailError::Closed);
        }
        if b[0] == b'\n' {
            break;
        }
        out.push(b[0]);
        if out.len() > 8192 {
            return Err(MailError::Protocol("an over-long greeting".into()));
        }
    }
    Ok(String::from_utf8_lossy(&out).trim_end().to_string())
}

fn smtp_reply(s: &mut dyn Read) -> Result<(u16, Vec<String>)> {
    let mut lines = Vec::new();
    loop {
        let l = line(s)?;
        let code = l.get(..3).and_then(|c| c.parse().ok()).ok_or_else(|| MailError::Protocol("not a mail server".into()))?;
        lines.push(l.get(4..).unwrap_or("").to_string());
        if l.as_bytes().get(3) != Some(&b'-') {
            return Ok((code, lines));
        }
    }
}

/// Everything said in the clear: greeting, "can we encrypt?", "yes". Nothing about the person is in it.
pub fn ask_for_tls<S: Read + Write>(s: &mut S, host: &str, proto: Proto) -> Result<()> {
    let say = |s: &mut S, t: &str| s.write_all(t.as_bytes()).and_then(|_| s.flush()).map_err(|_| MailError::Closed);
    match proto {
        Proto::Imap => {
            if !line(s)?.to_uppercase().starts_with("* OK") {
                return Err(MailError::Refused("the server turned the connection away".into()));
            }
            say(s, "S1 STARTTLS\r\n")?;
            loop {
                let l = line(s)?;
                if let Some(rest) = l.strip_prefix("S1 ") {
                    return if rest.to_uppercase().starts_with("OK") { Ok(()) } else { Err(MailError::NoStartTls(host.into())) };
                }
            }
        }
        Proto::Smtp => {
            let (code, lines) = smtp_reply(s)?;
            if code != 220 {
                return Err(MailError::Smtp { code, text: lines.join(" ") });
            }
            say(s, "EHLO [127.0.0.1]\r\n")?;
            let (code, lines) = smtp_reply(s)?;
            if code != 250 || !lines.iter().any(|l| l.trim().eq_ignore_ascii_case("STARTTLS")) {
                return Err(MailError::NoStartTls(host.into()));
            }
            say(s, "STARTTLS\r\n")?;
            match smtp_reply(s)? {
                (220, _) => Ok(()),
                _ => Err(MailError::NoStartTls(host.into())),
            }
        }
    }
}
