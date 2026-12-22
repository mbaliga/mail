//! What can go wrong, in words a person can act on. No variant ever carries a password or mail text.

use std::fmt;

#[derive(Debug, Clone, PartialEq)]
pub enum MailError {
    /// Nothing answered at `host:port`.
    Unreachable { host: String, port: u16, why: String },
    /// The server cannot be talked to privately, so nothing was sent.
    NoStartTls(String),
    Tls { host: String, why: String },
    /// The sign-in was refused; what the server said, if anything.
    Auth(Option<String>),
    /// Reading works and sending does not: a different server or password is the fix.
    Sending { host: String, server_text: Option<String>, why: String },
    /// The server answered NO or BAD.
    Refused(String),
    /// An SMTP reply that was not success. 5xx means trying the same thing again will not help.
    Smtp { code: u16, text: String },
    Closed,
    /// The connection dropped after the message was handed over and before the server said it had it.
    MaybeSent,
    Protocol(String),
    Input(String),
    Store(String),
    NoPassword,
}

pub type Result<T> = std::result::Result<T, MailError>;

impl MailError {
    pub fn kind(&self) -> &'static str {
        match self {
            MailError::Unreachable { .. } | MailError::Closed => "network",
            MailError::NoStartTls(_) | MailError::Tls { .. } => "tls",
            MailError::Auth(_) | MailError::NoPassword => "auth",
            MailError::Sending { .. } | MailError::Smtp { .. } | MailError::MaybeSent => "sending",
            MailError::Refused(_) | MailError::Protocol(_) => "refused",
            MailError::Input(_) => "input",
            MailError::Store(_) => "store",
        }
    }

    /// Worth trying again later without anyone changing anything.
    pub fn is_temporary(&self) -> bool {
        match self {
            MailError::Unreachable { .. } | MailError::Closed => true,
            MailError::Smtp { code, .. } => *code < 500,
            _ => false,
        }
    }
}

impl fmt::Display for MailError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            MailError::Unreachable { host, port, why } => write!(f, "Could not reach {host}:{port}: {why}"),
            MailError::NoStartTls(host) => write!(f, "{host} does not offer an encrypted connection, so nothing was sent."),
            MailError::Tls { host, why } => write!(f, "Secure connection to {host} failed: {why}. Nothing was sent."),
            MailError::Auth(Some(t)) if !t.trim().is_empty() => write!(f, "The server didn't accept that sign-in: {}.", t.trim().trim_end_matches('.')),
            MailError::Auth(_) => write!(f, "The server didn't accept that sign-in."),
            MailError::Sending { host, server_text, why } => {
                write!(f, "Reading mail works, but the sending server ({host}) said no: {why}")?;
                match server_text {
                    Some(t) if !t.trim().is_empty() => write!(f, " ({})", t.trim()),
                    _ => Ok(()),
                }
            }
            MailError::Refused(t) => write!(f, "The server refused: {t}"),
            MailError::Smtp { code, text } => write!(f, "{text} ({code})"),
            MailError::Closed => write!(f, "The server closed the connection."),
            MailError::MaybeSent => write!(f, "The connection dropped while this was being sent. It may have gone: look in Sent before you send it again."),
            MailError::Protocol(t) => write!(f, "The server's answer could not be read: {t}"),
            MailError::Input(t) => write!(f, "{t}"),
            MailError::Store(t) => write!(f, "The mail kept on this phone could not be read: {t}"),
            MailError::NoPassword => write!(f, "The password for this account is missing. Remove the account and add it again."),
        }
    }
}
impl std::error::Error for MailError {}
