//! Mail providers and how each is signed in to. The table is written from the Android app's by
//! `scripts/port-providers.py`; what may be offered here follows `mail-core/discovery/SignIn.kt`.

use crate::error::MailError;
pub use crate::providers_table::{ALL, FEATURED};

/// There is no "none": this app has no unencrypted connection to offer.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Security {
    SslTls,
    StartTls,
}
impl Security {
    pub fn as_str(self) -> &'static str {
        match self {
            Security::SslTls => "sslTls",
            Security::StartTls => "startTls",
        }
    }
    pub fn parse(s: &str) -> Option<Security> {
        match s {
            "sslTls" => Some(Security::SslTls),
            "startTls" => Some(Security::StartTls),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ServerTemplate {
    pub host: &'static str,
    pub port: u16,
    pub security: Security,
}

pub struct ProviderPreset {
    pub id: &'static str,
    pub name: &'static str,
    pub domains: &'static [&'static str],
    pub mx_suffixes: &'static [&'static str],
    pub imap: Option<ServerTemplate>,
    pub smtp: Option<ServerTemplate>,
    /// "oauth2", "appPassword", "password", "apiToken"; best first.
    pub auth: &'static [&'static str],
    pub oauth_provider: Option<&'static str>,
    pub app_password_url: Option<&'static str>,
    pub setup_steps: &'static [&'static str],
    pub username_is_local_part: bool,
    pub supported: bool,
    pub unsupported_reason: Option<&'static str>,
}

impl ProviderPreset {
    /// The secret this app can sign in with: an app password or a password, over IMAP and SMTP. Signing in on
    /// Google's or Microsoft's own page, and JMAP tokens, are not in this app.
    pub fn sign_in_with(&self) -> Option<&'static str> {
        if !self.supported || self.imap.is_none() {
            return None;
        }
        self.auth.iter().copied().find(|a| *a == "appPassword" || *a == "password")
    }

    /// Why this provider cannot be added, or None when it can.
    pub fn unavailable(&self) -> Option<String> {
        if !self.supported {
            return Some(self.unsupported_reason.map(str::to_string).unwrap_or_else(|| format!("{} doesn't allow other mail apps.", self.name)));
        }
        if self.sign_in_with().is_some() {
            return None;
        }
        Some(if self.oauth_provider == Some("microsoft") {
            format!("Microsoft lets mail apps in only through its own sign-in page, and this version of the app isn't registered with Microsoft yet. {} accounts can't be added for now.", self.name)
        } else {
            format!("{} accepts only a sign-in method this app doesn't have, so the account can't be added for now.", self.name)
        })
    }

    /// The provider's instructions that apply here: steps about an API token are no use without JMAP.
    pub fn steps(&self) -> Vec<String> {
        if !self.auth.contains(&"apiToken") {
            return self.setup_steps.iter().map(|s| s.to_string()).collect();
        }
        self.setup_steps
            .iter()
            .filter(|s| !s.contains("API token"))
            .map(|s| match s.strip_prefix("Or ") {
                Some(rest) => rest[..1].to_uppercase() + &rest[1..],
                None => s.to_string(),
            })
            .collect()
    }

    pub fn username(&self, email: &str) -> String {
        let e = email.trim();
        if self.username_is_local_part { e.split('@').next().unwrap_or(e).to_string() } else { e.to_string() }
    }
}

pub fn by_id(id: &str) -> Option<&'static ProviderPreset> {
    ALL.iter().find(|p| p.id == id)
}

/// The well-known ones first.
pub fn in_order() -> Vec<&'static ProviderPreset> {
    let mut v: Vec<_> = FEATURED.iter().filter_map(|id| by_id(id)).collect();
    v.extend(ALL.iter().filter(|p| !FEATURED.contains(&p.id)));
    v
}

pub fn for_domain(domain: &str) -> Option<&'static ProviderPreset> {
    let d = domain.trim().to_lowercase();
    ALL.iter().find(|p| p.domains.contains(&d.as_str()))
}
pub fn for_email(email: &str) -> Option<&'static ProviderPreset> {
    for_domain(&email[email.rfind('@')? + 1..])
}
/// Most specific MX suffix wins (mail.protection.outlook.com before outlook.com).
pub fn for_mx(mx_host: &str) -> Option<&'static ProviderPreset> {
    let h = mx_host.trim().to_lowercase();
    let h = h.trim_end_matches('.');
    let mut cands: Vec<(&str, &ProviderPreset)> = ALL.iter().flat_map(|p| p.mx_suffixes.iter().map(move |s| (*s, p))).collect();
    cands.sort_by(|a, b| b.0.len().cmp(&a.0.len()));
    cands.into_iter().find(|(s, _)| h == *s || h.ends_with(&format!(".{s}"))).map(|(_, p)| p)
}

/// Google prints app passwords as "abcd efgh ijkl mnop"; pasted with its spaces it is refused.
pub fn clean_secret(raw: &str, auth: &str) -> String {
    let joined: String = raw.chars().filter(|c| !c.is_whitespace()).collect();
    match auth {
        "appPassword" if joined.chars().count() == 16 => joined,
        "appPassword" => raw.trim().to_string(),
        _ => raw.to_string(),
    }
}

/// One or two sentences a person can act on, for a sign-in that did not work.
pub fn explain(e: &MailError, preset: Option<&ProviderPreset>, auth: &str) -> String {
    let hint = match e {
        MailError::Auth(_) if auth == "appPassword" => " Check that this is the app password, not your usual one, and that it was copied whole.",
        MailError::Auth(_) if preset.map(|p| !p.setup_steps.is_empty()).unwrap_or(false) => " Check the password, and the steps above.",
        MailError::Auth(_) => " Check the address and password. Some providers want an app password for mail apps instead.",
        _ => "",
    };
    format!("{e}{hint}")
}
