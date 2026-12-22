//! Sending: RFC 5321 submission over TLS from the first byte (465) or after STARTTLS (587).
//! Port of `mail-core/smtp/SmtpClient.kt`.

use crate::error::{MailError, Result};
use crate::mime::encode_base64;
use crate::net::{Connector, Endpoint, Opened, Proto, Stream};

pub struct SmtpClient {
    stream: Box<dyn Stream>,
    buf: Vec<u8>,
    host: String,
    extensions: Vec<String>,
}

struct Reply {
    code: u16,
    lines: Vec<String>,
}
impl Reply {
    fn text(&self) -> String {
        self.lines.join(" ")
    }
    fn expect(self, code: u16) -> Result<Reply> {
        if self.code == code { Ok(self) } else { Err(MailError::Smtp { code: self.code, text: self.text() }) }
    }
}

impl SmtpClient {
    pub fn connect(connector: &dyn Connector, to: &Endpoint) -> Result<Self> {
        Self::open(connector.open(to, Proto::Smtp)?, &to.host)
    }

    pub fn open(opened: Opened, host: &str) -> Result<Self> {
        let mut c = SmtpClient { stream: opened.stream, buf: Vec::new(), host: host.into(), extensions: Vec::new() };
        if !opened.greeted {
            c.read()?.expect(220)?;
        }
        let r = c.command("EHLO [127.0.0.1]")?.expect(250)?;
        c.extensions = r.lines.iter().skip(1).map(|l| l.trim().to_uppercase()).collect();
        Ok(c)
    }

    fn extension(&self, name: &str) -> Option<&str> {
        self.extensions.iter().find(|e| e.split(' ').next() == Some(name)).map(|e| e[name.len()..].trim())
    }

    pub fn login(&mut self, user: &str, password: &str) -> Result<()> {
        let offered = self.extension("AUTH").unwrap_or("").to_string();
        let has = |m: &str| offered.split(' ').any(|x| x == m);
        let b64 = |s: &str| encode_base64(s.as_bytes());
        let reply = if has("PLAIN") || offered.is_empty() {
            self.command(&format!("AUTH PLAIN {}", b64(&format!("\0{user}\0{password}"))))?
        } else if has("LOGIN") {
            self.command("AUTH LOGIN")?.expect(334)?;
            self.command(&b64(user))?.expect(334)?;
            self.command(&b64(password))?
        } else {
            return Err(MailError::Auth(Some(format!("{} takes no password for sending", self.host))));
        };
        if reply.code == 235 { Ok(()) } else { Err(MailError::Auth(Some(reply.text()))) }
    }

    /// One message to everyone it is for. If the server turns one recipient down nothing is sent: a message
    /// that quietly skipped someone is worse than one that visibly failed.
    pub fn send(&mut self, from: &str, recipients: &[String], message: &[u8]) -> Result<()> {
        if recipients.is_empty() {
            return Err(MailError::Input("There is nobody to send this to.".into()));
        }
        if let Some(limit) = self.extension("SIZE").and_then(|s| s.parse::<usize>().ok()).filter(|l| *l > 0) {
            if message.len() > limit {
                return Err(MailError::Smtp { code: 552, text: format!("This message is {} KB and {} accepts at most {} KB", message.len() / 1024, self.host, limit / 1024) });
            }
        }
        let foreign = !from.is_ascii() || recipients.iter().any(|r| !r.is_ascii());
        if foreign && self.extension("SMTPUTF8").is_none() {
            return Err(MailError::Smtp { code: 553, text: format!("{} cannot send to an address with these letters in it", self.host) });
        }
        if [from].into_iter().chain(recipients.iter().map(|s| s.as_str())).any(|a| a.contains(['\r', '\n', '<', '>', ' '])) {
            return Err(MailError::Input("One of the addresses isn't one.".into()));
        }
        let mut params = String::new();
        if self.extension("SIZE").is_some() {
            params += &format!(" SIZE={}", message.len());
        }
        if !message.is_ascii() && self.extension("8BITMIME").is_some() {
            params += " BODY=8BITMIME";
        }
        if foreign {
            params += " SMTPUTF8";
        }
        self.command(&format!("MAIL FROM:<{from}>{params}"))?.expect(250)?;
        for to in recipients {
            let r = self.command(&format!("RCPT TO:<{to}>"))?;
            if r.code != 250 && r.code != 251 {
                let _ = self.command("RSET");
                return Err(MailError::Smtp { code: r.code, text: format!("{to} was refused: {}", r.text()) });
            }
        }
        self.command("DATA")?.expect(354)?;
        let mut out = dot_stuff(message);
        out.extend_from_slice(b".\r\n");
        self.stream.write_all(&out).and_then(|_| self.stream.flush()).map_err(|_| MailError::MaybeSent)?;
        self.read().map_err(|_| MailError::MaybeSent)?.expect(250)?;
        Ok(())
    }

    pub fn quit(&mut self) {
        let _ = self.command("QUIT");
    }

    fn command(&mut self, line: &str) -> Result<Reply> {
        self.stream.write_all(format!("{line}\r\n").as_bytes()).and_then(|_| self.stream.flush()).map_err(|_| MailError::Closed)?;
        self.read()
    }

    fn read(&mut self) -> Result<Reply> {
        let mut lines = Vec::new();
        loop {
            let line = self.line()?;
            let code = line.get(..3).and_then(|c| c.parse().ok()).ok_or_else(|| MailError::Protocol("not a sending server's reply".into()))?;
            lines.push(line.get(4..).unwrap_or("").to_string());
            if line.as_bytes().get(3) != Some(&b'-') {
                return Ok(Reply { code, lines });
            }
        }
    }

    fn line(&mut self) -> Result<String> {
        loop {
            if let Some(end) = self.buf.iter().position(|b| *b == b'\n') {
                let line: Vec<u8> = self.buf.drain(..=end).collect();
                return Ok(String::from_utf8_lossy(&line).trim_end().to_string());
            }
            if self.buf.len() > 1 << 20 {
                return Err(MailError::Protocol("an over-long line".into()));
            }
            let mut chunk = [0u8; 4096];
            let n = self.stream.read(&mut chunk).map_err(|_| MailError::Closed)?;
            if n == 0 {
                return Err(MailError::Closed);
            }
            self.buf.extend_from_slice(&chunk[..n]);
        }
    }
}

/// CRLF line ends, and a second dot before a line that starts with one (RFC 5321 section 4.5.2).
pub fn dot_stuff(message: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(message.len() + 64);
    let mut start = true;
    let mut i = 0;
    while i < message.len() {
        let b = message[i];
        if start && b == b'.' {
            out.push(b'.');
        }
        if b == b'\r' || b == b'\n' {
            out.extend_from_slice(b"\r\n");
            if b == b'\r' && message.get(i + 1) == Some(&b'\n') {
                i += 1;
            }
            start = true;
        } else {
            out.push(b);
            start = false;
        }
        i += 1;
    }
    if !start {
        out.extend_from_slice(b"\r\n");
    }
    out
}
