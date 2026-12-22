//! The C ABI for the Qt shell: open once, then `mailcore_call(engine, "method", "{json}")`, which answers
//! `{"ok": true, ...}` or `{"ok": false, "error": "...", "kind": "..."}`. Free every answer with `mailcore_free`.
//! Methods in `NETWORK` talk to a server and block while they do; the caller keeps them off the screen's thread.

use crate::compose;
use crate::engine::{now, Engine, NewAccount};
use crate::error::MailError;
use crate::net::Endpoint;
use crate::providers::{self, ProviderPreset, Security};
use crate::store::{Filter, Mailbox, Message, OutgoingRow};
use crate::tls::TlsConnector;
use crate::{html, otp};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::path::Path;

pub const NETWORK: &[&str] = &["sign_in", "remove_account", "sync", "flush", "complete", "older", "search_server", "save_file", "carry"];

fn arg(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
}

fn out(v: Value) -> *mut c_char {
    CString::new(v.to_string().replace('\0', "")).unwrap_or_default().into_raw()
}

fn failed(e: &MailError) -> Value {
    json!({"ok": false, "error": e.to_string(), "kind": e.kind()})
}

fn guarded(f: impl FnOnce() -> Value + std::panic::UnwindSafe) -> *mut c_char {
    out(std::panic::catch_unwind(f).unwrap_or_else(|_| json!({"ok": false, "error": "Something went wrong inside the app.", "kind": "internal"})))
}

/// # Safety
/// `p` must come from one of this library's functions and be freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn mailcore_free(p: *mut c_char) {
    if !p.is_null() {
        drop(CString::from_raw(p));
    }
}

/// Opens the app's private folder. Null when it cannot be: `mailcore_open_error` says why.
#[no_mangle]
pub extern "C" fn mailcore_open(dir: *const c_char) -> *mut Engine {
    match open(&arg(dir)) {
        Ok(e) => Box::into_raw(Box::new(e)),
        Err(e) => {
            *OPEN_ERROR.lock().unwrap_or_else(|p| p.into_inner()) = e.to_string();
            std::ptr::null_mut()
        }
    }
}
static OPEN_ERROR: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());

#[no_mangle]
pub extern "C" fn mailcore_open_error() -> *mut c_char {
    out(json!({"ok": false, "kind": "store", "error": OPEN_ERROR.lock().unwrap_or_else(|p| p.into_inner()).clone()}))
}

fn open(dir: &str) -> crate::error::Result<Engine> {
    // Only the build CI drives on screen has this: it lets that build trust the test server's own certificate.
    #[cfg(feature = "test-root")]
    let extra: Vec<Vec<u8>> = std::env::var("MAIL_TEST_ROOT").ok().and_then(|p| std::fs::read_to_string(p).ok()).map(|pem| vec![pem_to_der(&pem)]).unwrap_or_default();
    #[cfg(not(feature = "test-root"))]
    let extra: Vec<Vec<u8>> = Vec::new();
    Engine::open(Path::new(dir), Box::new(TlsConnector::trusting(&extra)?))
}

/// The first certificate in a PEM file.
pub fn pem_to_der(pem: &str) -> Vec<u8> {
    let body: String = pem.lines().skip_while(|l| !l.starts_with("-----BEGIN CERT")).skip(1).take_while(|l| !l.starts_with("-----END")).collect();
    crate::mime::decode_base64(body.as_bytes())
}

/// # Safety
/// `e` must come from `mailcore_open` and not be used afterwards.
#[no_mangle]
pub unsafe extern "C" fn mailcore_close(e: *mut Engine) {
    if !e.is_null() {
        drop(Box::from_raw(e));
    }
}

#[no_mangle]
pub extern "C" fn mailcore_is_network(method: *const c_char) -> bool {
    NETWORK.contains(&arg(method).as_str())
}

/// # Safety
/// `e` must come from `mailcore_open`. It may be used from several threads at once.
#[no_mangle]
pub unsafe extern "C" fn mailcore_call(e: *const Engine, method: *const c_char, args: *const c_char) -> *mut c_char {
    let (method, args) = (arg(method), arg(args));
    let Some(e) = e.as_ref() else { return out(json!({"ok": false, "error": "The mail kept on this phone could not be opened.", "kind": "store"})) };
    guarded(std::panic::AssertUnwindSafe(move || {
        let a: Value = serde_json::from_str(&args).unwrap_or(Value::Null);
        match call(e, &method, &a) {
            Ok(mut v) => {
                v["ok"] = json!(true);
                v
            }
            Err(err) => failed(&err),
        }
    }))
}

fn provider_json(p: &ProviderPreset) -> Value {
    let server = |s: &Option<providers::ServerTemplate>| s.map(|s| json!({"host": s.host, "port": s.port, "security": s.security.as_str()}));
    let auth = p.sign_in_with();
    json!({
        "id": p.id, "name": p.name, "domain": p.domains.first(), "unavailable": p.unavailable(), "auth": auth, "secretLabel": if auth == Some("appPassword") { "App password" } else { "Password" },
        "steps": if auth.is_some() { p.steps() } else { vec![] }, "url": p.app_password_url.filter(|_| auth == Some("appPassword")), "imap": server(&p.imap), "smtp": server(&p.smtp),
    })
}

fn person(a: &crate::envelope::EmailAddress) -> Value {
    json!({"address": a.address, "name": a.name, "display": a.display_name()})
}

fn row(m: &Message) -> Value {
    let who = m.from.as_ref();
    json!({
        "id": m.id, "account": m.account, "who": who.map(|f| f.display_name()).unwrap_or_else(|| "(no sender)".into()), "address": who.map(|f| f.address.clone()), "subject": m.subject, "preview": m.preview,
        "date": m.date, "seen": m.flags & 1 != 0, "starred": m.flags & 2 != 0, "answered": m.flags & 4 != 0, "files": m.parts.iter().filter(|p| p.cid.is_none()).count(),
        "code": otp::find_otp(&m.subject, &m.preview, who.map(|f| f.display_name()).as_deref()).and_then(|o| o.code),
    })
}

fn folder(m: &Mailbox) -> Value {
    json!({"id": m.id, "account": m.account, "name": m.name, "role": m.role, "complete": m.complete, "opened": m.floor > 0})
}

fn outgoing_json(e: &Engine, o: &OutgoingRow) -> crate::error::Result<Value> {
    let files = if o.id == 0 { vec![] } else { e.store().attached(o.id)? };
    Ok(json!({
        "id": o.id, "account": o.account, "state": o.state, "to": o.to, "cc": o.cc, "bcc": o.bcc, "subject": o.subject, "text": o.text, "inReplyTo": o.in_reply_to, "references": o.references, "source": o.source,
        "kind": o.kind, "tz": o.tz, "due": o.due, "error": o.error, "updated": o.updated, "files": files.into_iter().map(|(id, name, mime, size)| json!({"id": id, "name": name, "mime": mime, "size": size})).collect::<Vec<_>>(),
    }))
}

fn outgoing_from(v: &Value) -> OutgoingRow {
    let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
    OutgoingRow {
        id: v["id"].as_i64().unwrap_or(0), account: s("account"), state: "draft".into(), to: s("to"), cc: s("cc"), bcc: s("bcc"), subject: s("subject"), text: s("text"), in_reply_to: v["inReplyTo"].as_str().map(str::to_string),
        references: v["references"].as_array().map(|l| l.iter().filter_map(|r| r.as_str().map(str::to_string)).collect()).unwrap_or_default(), source: v["source"].as_i64(),
        kind: if s("kind").is_empty() { "new".into() } else { s("kind") }, message_id: None, tz: v["tz"].as_i64().unwrap_or(0), due: 0, attempts: 0, error: None, updated: now(),
    }
}

/// Every method there is.
pub fn call(e: &Engine, method: &str, a: &Value) -> crate::error::Result<Value> {
    let s = |k: &str| a[k].as_str().unwrap_or("").to_string();
    let i = |k: &str| a[k].as_i64().unwrap_or(0);
    let filter = || Filter {
        account: s("account"), mailbox: a["mailbox"].as_i64().filter(|m| *m > 0), role: a["role"].as_str().filter(|r| !r.is_empty()).map(str::to_string), query: s("query"), unread: a["unread"].as_bool().unwrap_or(false),
    };
    Ok(match method {
        "providers" => json!({"providers": providers::in_order().into_iter().map(provider_json).collect::<Vec<_>>()}),
        "lookup" => {
            let email = s("email");
            let p = providers::for_email(&email);
            json!({"provider": p.map(provider_json), "username": p.map(|p| p.username(&email)).unwrap_or_else(|| email.trim().to_string())})
        }
        "sign_in" => {
            let endpoint = |k: &str, port: i64| -> Option<Endpoint> {
                let host = a[k]["host"].as_str()?.trim().to_string();
                (!host.is_empty()).then(|| Endpoint { host, port: a[k]["port"].as_i64().unwrap_or(port) as u16, security: a[k]["security"].as_str().and_then(Security::parse).unwrap_or(Security::SslTls) })
            };
            let auth = s("auth");
            let preset = providers::by_id(&s("provider"));
            if let Some(why) = preset.and_then(|p| p.unavailable()) {
                return Err(MailError::Input(why));
            }
            let n = NewAccount {
                email: s("email"), name: s("name"), provider: preset.map(|p| p.id.to_string()).unwrap_or_else(|| "custom".into()), username: if s("username").trim().is_empty() { s("email").trim().into() } else { s("username").trim().into() },
                password: providers::clean_secret(&s("password"), &auth), imap: endpoint("imap", 993).ok_or_else(|| MailError::Input("Say which server your mail is on.".into()))?, smtp: endpoint("smtp", 465),
            };
            match e.sign_in(n) {
                Ok(acct) => json!({"account": acct.id, "email": acct.email}),
                Err(err) => return Ok(json!({"refused": providers::explain(&err, preset, &auth), "kind": err.kind()})),
            }
        }
        "remove_account" => {
            e.remove_account(&s("account"))?;
            json!({})
        }
        "state" => {
            let accounts = e.store().accounts()?;
            let mut list = Vec::new();
            for acct in &accounts {
                let folders = e.store().mailboxes(&acct.id)?;
                list.push(json!({"id": acct.id, "email": acct.email, "name": acct.name, "label": acct.label, "provider": acct.provider, "canSend": acct.smtp.is_some(), "lastSync": acct.last_sync, "error": acct.error,
                    "imap": acct.imap.host, "smtp": acct.smtp.as_ref().map(|x| x.host.clone()), "folders": folders.iter().map(folder).collect::<Vec<_>>()}));
            }
            let all = e.store().all_outgoing()?;
            let count = |state: &str| all.iter().filter(|o| o.state == state).count();
            json!({"accounts": list, "drafts": count("draft"), "waiting": count("queued") + count("sending"), "failed": count("failed")})
        }
        "list" => {
            let f = filter();
            let (total, unread) = e.store().count(&f)?;
            let rows = e.store().list(&f, a["limit"].as_i64().unwrap_or(60).clamp(1, 1000), i("offset"))?;
            json!({"rows": rows.iter().map(row).collect::<Vec<_>>(), "total": total, "unread": unread})
        }
        "message" => {
            let shown = e.show(i("id"), a["pictures"].as_bool().unwrap_or(false))?;
            let m = &shown.message;
            let here = e.store().mailbox(m.moved_to.unwrap_or(m.mailbox))?;
            let mut v = row(m);
            v["page"] = json!(shown.page);
            v["text"] = json!(shown.text);
            v["blocked"] = json!(shown.blocked);
            v["incomplete"] = json!(shown.incomplete);
            v["code"] = json!(shown.otp);
            v["from"] = json!(m.from.as_ref().map(person));
            v["to"] = json!(m.people.to.iter().map(person).collect::<Vec<_>>());
            v["cc"] = json!(m.people.cc.iter().map(person).collect::<Vec<_>>());
            v["role"] = json!(here.as_ref().map(|b| b.role.clone()));
            v["folder"] = json!(here.map(|b| b.name));
            v["attachments"] = json!(m.parts.iter().filter(|p| p.cid.is_none()).map(|p| json!({"part": p.id, "name": p.name, "mime": p.mime, "size": p.size})).collect::<Vec<_>>());
            v
        }
        "sync" => json!({"new": e.sync(&s("account"), a["mailbox"].as_i64().filter(|m| *m > 0))?}),
        "older" => json!({"added": e.older(i("mailbox"))?}),
        "search_server" => json!({"added": e.search_server(&s("account"), &s("query"))?}),
        "complete" => {
            e.complete(i("id"))?;
            json!({})
        }
        "save_file" => {
            let (name, mime, bytes) = e.attachment(i("id"), &s("part"))?;
            // The name is the sender's: only its last part, and nothing hidden.
            let safe: String = name.rsplit(['/', '\\']).next().unwrap_or("").chars().filter(|c| !c.is_control()).collect();
            let safe = safe.trim_start_matches('.').trim();
            let path = Path::new(&s("dir")).join(if safe.is_empty() { "attachment" } else { safe });
            std::fs::create_dir_all(s("dir")).and_then(|_| std::fs::write(&path, bytes)).map_err(|_| MailError::Store("the file could not be saved; the phone may be out of space".into()))?;
            json!({"path": path.to_string_lossy().into_owned(), "mime": mime})
        }
        "act" => {
            let ids: Vec<i64> = a["ids"].as_array().map(|l| l.iter().filter_map(|x| x.as_i64()).collect()).unwrap_or_default();
            let d = e.act(&ids, &s("action"))?;
            json!({"token": d.token, "label": d.label, "count": d.count, "seconds": crate::engine::UNDO_SECONDS})
        }
        "undo" => {
            e.undo(i("token"))?;
            json!({})
        }
        "flush" => {
            let (next, wrong) = e.flush()?;
            json!({"next": next, "error": wrong.as_ref().map(|w| w.to_string()), "kind": wrong.map(|w| w.kind())})
        }
        "draft" => outgoing_json(e, &e.draft(&s("kind"), a["source"].as_i64(), a["account"].as_str(), i("tz"))?)?,
        "mailto" => json!({"fields": html::mailto(&s("url"))}),
        "save_draft" => {
            let id = e.store().save_outgoing(&outgoing_from(a))?;
            json!({"id": id})
        }
        "carry" => json!({"missing": e.carry_attachments(i("draft"), i("source"))?}),
        "detach" => {
            e.store().detach(i("id"))?;
            json!({})
        }
        "discard" => {
            e.store().delete_outgoing(i("id"))?;
            json!({})
        }
        "send" => json!({"id": e.send(outgoing_from(a), a["hold"].as_i64().unwrap_or(10).clamp(0, 60))?}),
        "recall" => {
            let o = e.recall(i("id"))?;
            json!({"draft": match &o { Some(o) => outgoing_json(e, o)?, None => Value::Null }})
        }
        "outgoing" => {
            let all = e.store().all_outgoing()?;
            let list = all.iter().map(|o| outgoing_json(e, o)).collect::<crate::error::Result<Vec<_>>>()?;
            json!({"items": list})
        }
        "check_addresses" => match compose::parse_addresses(&s("text")) {
            Ok(l) => json!({"count": l.len()}),
            Err(why) => json!({"count": 0, "wrong": why}),
        },
        _ => return Err(MailError::Input(format!("no such method: {method}"))),
    })
}
