//! The whole engine against a real Dovecot and SMTP server, over TLS, instead of our own idea of one. Runs when
//! MAIL_DOVECOT names the directory `scripts/dovecot-test-server.sh start` was given; CI fails if it did not run.
use mailcore::client::{ImapClient, SEEN};
use mailcore::engine::*;
use mailcore::error::MailError;
use mailcore::ffi::{call, pem_to_der};
use mailcore::net::Endpoint;
use mailcore::providers::Security;
use mailcore::store::Filter;
use mailcore::tls::TlsConnector;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Duration;

/// The tests share one mailbox.
static ONE: Mutex<()> = Mutex::new(());
const ME: &str = "ada@example.test";
const PASSWORD: &str = "correct horse";

fn home() -> Option<String> {
    let h = std::env::var("MAIL_DOVECOT").ok();
    if h.is_none() {
        eprintln!("MAIL_DOVECOT is not set: nothing was tested");
    }
    h
}
fn trusting(home: &str) -> TlsConnector {
    TlsConnector::trusting(&[pem_to_der(&std::fs::read_to_string(format!("{home}/tls/ca.pem")).unwrap())]).unwrap()
}
fn dir(name: &str) -> PathBuf {
    let d = std::env::temp_dir().join(format!("ygm-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    d
}
fn phone(home: &str, name: &str) -> Engine {
    let mut e = Engine::open(&dir(name), Box::new(trusting(home))).unwrap();
    e.sent_copy_wait = Duration::ZERO;
    e
}
fn at(port: u16, security: Security) -> Endpoint {
    Endpoint { host: "localhost".into(), port, security }
}
fn new(imap: Endpoint, smtp: Endpoint, password: &str) -> NewAccount {
    NewAccount { email: ME.into(), name: "Ada".into(), provider: "custom".into(), username: ME.into(), password: password.into(), imap, smtp: Some(smtp) }
}
fn signed_in(home: &str, name: &str) -> (Engine, String) {
    let e = phone(home, name);
    let a = e.sign_in(new(at(10993, Security::SslTls), at(10587, Security::StartTls), PASSWORD)).unwrap();
    (e, a.id)
}
fn find(e: &Engine, role: Option<&str>, subject: &str) -> Vec<mailcore::store::Message> {
    let f = Filter { role: role.map(Into::into), query: format!("subject:\"{subject}\""), ..Default::default() };
    e.store().list(&f, 100, 0).unwrap()
}
fn unique(s: &str) -> String {
    format!("{s} {}", mailcore::compose::random_hex(5))
}
/// Makes everything queued due now, as if the undo time had passed.
fn hurry(e: &Engine) {
    let s = e.store();
    s.db.run("UPDATE op SET due = 0", &[]).unwrap();
    s.db.run("UPDATE outgoing SET due = 0", &[]).unwrap();
}
fn send(e: &Engine, account: &str, subject: &str, text: &str) {
    call(e, "send", &json!({"account": account, "to": ME, "subject": subject, "text": text, "hold": 0, "tz": 60})).unwrap();
    let r = call(e, "flush", &Value::Null).unwrap();
    assert!(r["error"].is_null(), "{r}");
}

#[test]
fn signs_in_over_tls_and_starttls_and_a_wrong_password_is_said_to_be_one() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let e = phone(&h, "signin");
    e.sign_in(new(at(10993, Security::SslTls), at(10587, Security::StartTls), PASSWORD)).unwrap();
    e.sign_in(new(at(10143, Security::StartTls), at(10465, Security::SslTls), PASSWORD)).unwrap();
    // The same address signed in again is the same account.
    assert_eq!(e.store().accounts().unwrap().len(), 1);
    let id = e.store().accounts().unwrap()[0].id.clone();
    let err = e.sign_in(new(at(10993, Security::SslTls), at(10587, Security::StartTls), "wrong")).unwrap_err();
    assert!(matches!(err, MailError::Auth(_)), "{err:?}");
    // A refused try never costs the password that worked.
    assert_eq!(e.secrets.get(&id).as_deref(), Some(PASSWORD));
    let err = e.sign_in(new(at(10993, Security::SslTls), at(10110, Security::SslTls), PASSWORD)).unwrap_err();
    assert!(matches!(err, MailError::Tls { .. } | MailError::Sending { .. }), "{err:?}");
}

#[test]
fn a_certificate_nobody_vouches_for_is_refused_before_anything_is_said() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let stranger = TlsConnector::new().unwrap();
    for to in [at(10993, Security::SslTls), at(10143, Security::StartTls)] {
        assert!(matches!(ImapClient::connect(&stranger, &to), Err(MailError::Tls { .. })));
    }
    // The right certificate for the wrong name is no better.
    let other = Endpoint { host: "127.0.0.2".into(), port: 10993, security: Security::SslTls };
    assert!(ImapClient::connect(&trusting(&h), &other).is_err());
}

#[test]
fn sends_receives_reads_replies_acts_and_the_server_agrees() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let (e, a) = signed_in(&h, "main");
    e.sync(&a, None).unwrap();
    let subject = unique("Übergabe");
    let text = "Grüße aus Köln.\n.a line that starts with a dot\nFrom the start";
    let draft = e.draft("new", None, Some(&a), 60).unwrap();
    let id = e.store().save_outgoing(&draft).unwrap();
    e.store().attach(id, "zahlen ü.csv", "text/csv", b"numbers, 1, 2\n".to_vec()).unwrap();
    call(&e, "send", &json!({"id": id, "account": a.as_str(), "to": "Ada <ada@example.test>", "bcc": "", "subject": subject.as_str(), "text": text, "hold": 0})).unwrap();
    assert!(call(&e, "flush", &Value::Null).unwrap()["error"].is_null());
    assert!(e.store().all_outgoing().unwrap().is_empty());

    assert_eq!(e.sync(&a, None).unwrap(), 1);
    let got = find(&e, Some("inbox"), &subject).remove(0);
    assert!(got.has_body && got.flags & SEEN == 0 && got.preview.starts_with("Grüße aus Köln."));
    let m = call(&e, "message", &json!({"id": got.id})).unwrap();
    assert_eq!(m["text"].as_str().unwrap().trim_end(), text);
    assert_eq!((m["attachments"][0]["name"].as_str(), m["from"]["display"].as_str()), (Some("zahlen ü.csv"), Some("Ada")));
    let to = dir("files");
    let f = call(&e, "save_file", &json!({"id": got.id, "part": m["attachments"][0]["part"].as_str().unwrap(), "dir": to.to_str().unwrap()})).unwrap();
    assert_eq!(std::fs::read(f["path"].as_str().unwrap()).unwrap(), b"numbers, 1, 2\n");

    // A copy is in Sent, once.
    let sent = e.store().mailbox_by_role(&a, "sent").unwrap().unwrap().id;
    e.sync(&a, Some(sent)).unwrap();
    assert_eq!(find(&e, Some("sent"), &subject).len(), 1);

    // Reply, and the message it answers is marked.
    let mut d = call(&e, "draft", &json!({"kind": "reply", "source": got.id, "tz": 0})).unwrap();
    assert_eq!(d["subject"].as_str(), Some(format!("Re: {subject}").as_str()));
    d["text"] = json!(format!("Danke!{}", d["text"].as_str().unwrap()));
    d["to"] = json!(ME);
    d["hold"] = json!(0);
    call(&e, "send", &d).unwrap();
    assert!(call(&e, "flush", &Value::Null).unwrap()["error"].is_null());
    e.sync(&a, None).unwrap();
    let reply = find(&e, Some("inbox"), &format!("Re: {subject}")).remove(0);
    assert_eq!(reply.references, [got.message_id.clone().unwrap()]);
    assert_eq!(reply.preview, "Danke!");

    // Forward it with its file.
    let d = call(&e, "draft", &json!({"kind": "forward", "source": got.id, "tz": 0})).unwrap();
    let id = call(&e, "save_draft", &d).unwrap()["id"].as_i64().unwrap();
    assert_eq!(call(&e, "carry", &json!({"draft": id, "source": got.id})).unwrap()["missing"].as_i64(), Some(0));
    let mut d = d;
    d["id"] = json!(id);
    d["to"] = json!(ME);
    d["hold"] = json!(0);
    call(&e, "send", &d).unwrap();
    call(&e, "flush", &Value::Null).unwrap();
    e.sync(&a, None).unwrap();
    assert_eq!(find(&e, Some("inbox"), &format!("Fwd: {subject}")).remove(0).parts[0].name, "zahlen ü.csv");

    // Star, mark read and archive; a second phone starting from nothing sees all three.
    for action in ["star", "read", "archive"] {
        assert_eq!(e.act(&[got.id], action).unwrap().count, 1);
    }
    assert!(find(&e, Some("inbox"), &subject).iter().all(|m| m.id != got.id));
    hurry(&e);
    assert!(call(&e, "flush", &Value::Null).unwrap()["error"].is_null());
    let (other, b) = signed_in(&h, "second");
    let archive = other.store().mailbox_by_role(&b, "archive").unwrap().unwrap().id;
    other.sync(&b, Some(archive)).unwrap();
    let there: Vec<_> = find(&other, Some("archive"), &subject).into_iter().filter(|m| m.subject == subject).collect();
    assert_eq!(there.len(), 1);
    assert_eq!(there[0].flags & 7, 7, "read, starred and answered");
    // And this one still has it, under its new number, without asking again.
    let here = e.message(got.id).unwrap();
    assert_eq!((here.mailbox, here.uid, here.moved_to), (e.store().mailbox_by_role(&a, "archive").unwrap().unwrap().id, there[0].uid, None));
}

#[test]
fn undo_before_and_after_the_server_has_heard() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let (e, a) = signed_in(&h, "undo");
    let subject = unique("undo");
    send(&e, &a, &subject, "x");
    e.sync(&a, None).unwrap();
    let id = find(&e, Some("inbox"), &subject)[0].id;

    // Before: a sync in the meantime must not bring the old state back, nor tell the server.
    let t = e.act(&[id], "trash").unwrap();
    assert_eq!((t.label.as_str(), t.count), ("Moved to Trash", 1));
    let r = e.act(&[id], "star").unwrap();
    e.sync(&a, None).unwrap();
    assert!(find(&e, Some("inbox"), &subject).is_empty());
    assert_eq!(e.message(id).unwrap().flags & 2, 2);
    e.undo(r.token).unwrap();
    e.undo(t.token).unwrap();
    assert_eq!(find(&e, Some("inbox"), &subject)[0].flags & 2, 0);

    // After: the opposite is done on the server.
    let t = e.act(&[id], "archive").unwrap();
    hurry(&e);
    e.flush().unwrap();
    e.undo(t.token).unwrap();
    assert_eq!(find(&e, Some("inbox"), &subject).len(), 1);
    e.flush().unwrap();
    e.sync(&a, None).unwrap();
    assert_eq!(find(&e, Some("inbox"), &subject)[0].moved_to, None);

    // Trash, then delete for good from Trash.
    e.act(&[id], "trash").unwrap();
    hurry(&e);
    e.flush().unwrap();
    assert_eq!(e.act(&[id], "trash").unwrap().label, "Deleted forever");
    hurry(&e);
    e.flush().unwrap();
    let (other, b) = signed_in(&h, "undo2");
    let trash = other.store().mailbox_by_role(&b, "trash").unwrap().unwrap().id;
    other.sync(&b, Some(trash)).unwrap();
    assert!(find(&other, Some("trash"), &subject).is_empty() && find(&other, Some("inbox"), &subject).is_empty());
}

#[test]
fn what_happens_elsewhere_shows_here_and_older_mail_and_search_reach_the_rest() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let (e, a) = signed_in(&h, "elsewhere");
    let (gone, read, word) = (unique("gone"), unique("read"), unique("needle"));
    let mut c = ImapClient::connect(&trusting(&h), &at(10993, Security::SslTls)).unwrap();
    c.login(ME, PASSWORD).unwrap();
    let put = |c: &mut ImapClient, subject: &str, body: &str| {
        c.append("INBOX", format!("From: B\u{f6}b <bob@y.org>\r\nTo: {ME}\r\nSubject: {subject}\r\nMessage-ID: <{}@y>\r\nDate: Tue, 3 Nov 2026 10:00:00 +0000\r\nContent-Type: text/html; charset=utf-8\r\n\r\n{body}\r\n", mailcore::compose::random_hex(6)).as_bytes()).unwrap()
    };
    put(&mut c, &word, "<p>An <b>old</b> letter &amp; its text</p>");
    for i in 0..120 {
        put(&mut c, &format!("filler {i}"), "x");
    }
    put(&mut c, &gone, "x");
    put(&mut c, &read, "x");
    e.sync(&a, None).unwrap();
    let inbox = e.store().mailbox_by_role(&a, "inbox").unwrap().unwrap();
    assert_eq!(e.store().known(inbox.id).unwrap().len(), WINDOW as usize);
    assert!(!inbox.complete);

    // Another app deletes one and marks another unread.
    let (g, r) = (find(&e, None, &gone).remove(0), find(&e, None, &read).remove(0));
    assert_eq!(r.flags & SEEN, SEEN);
    c.select("INBOX").unwrap();
    c.expunge(&g.uid.to_string()).unwrap();
    c.store_flags(&r.uid.to_string(), false, "\\Seen").unwrap();
    assert_eq!(e.sync(&a, None).unwrap(), 0);
    assert!(find(&e, None, &gone).is_empty());
    assert_eq!(find(&e, None, &read)[0].flags & SEEN, 0);

    // The oldest is not on the phone: the server finds it, and its text can then be searched here.
    assert!(find(&e, None, &word).is_empty());
    let asked = word.rsplit(' ').next().unwrap();
    assert_eq!(call(&e, "search_server", &json!({"account": a.as_str(), "query": asked})).unwrap()["added"].as_i64(), Some(1));
    let l = call(&e, "list", &json!({"query": "\"letter & its\" from:bob"})).unwrap();
    assert!(l["rows"].as_array().unwrap().iter().any(|r| r["subject"].as_str() == Some(word.as_str())), "{l}");
    // It stays through a sync although it is older than the window, and "older" fills in the rest without doubling it.
    e.sync(&a, None).unwrap();
    assert_eq!(find(&e, None, &word).len(), 1);
    while !e.store().mailbox(inbox.id).unwrap().unwrap().complete {
        e.older(inbox.id).unwrap();
    }
    assert_eq!(e.store().known(inbox.id).unwrap().len() as i64, c.select("INBOX").unwrap().exists);
    assert_eq!(find(&e, None, &word).len(), 1);
    // Leave the shared mailbox small again.
    let fillers = c.search_text("filler").unwrap();
    c.expunge(&mailcore::imap::sequence_set(&fillers)).unwrap();
    c.logout();
}

#[test]
fn mail_is_there_after_a_restart_and_an_account_leaves_nothing_behind() {
    let Some(h) = home() else { return };
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    let (e, a) = signed_in(&h, "restart");
    let subject = unique("kept");
    send(&e, &a, &subject, "zebrafish");
    e.sync(&a, None).unwrap();
    let recalled = call(&e, "send", &json!({"account": a.as_str(), "to": ME, "subject": "not yet", "text": "", "hold": 10})).unwrap()["id"].as_i64().unwrap();
    drop(e);

    let d = std::env::temp_dir().join(format!("ygm-{}-restart", std::process::id()));
    // No connector that could reach anything: this is flight mode.
    let e = Engine::open(&d, Box::new(TlsConnector::new().unwrap())).unwrap();
    let m = find(&e, Some("inbox"), &subject).remove(0);
    assert_eq!(e.show(m.id, false).unwrap().text.trim(), "zebrafish");
    assert_eq!(e.recall(recalled).unwrap().unwrap().subject, "not yet");
    use std::os::unix::fs::PermissionsExt;
    assert_eq!(std::fs::metadata(d.join("passwords")).unwrap().permissions().mode() & 0o777, 0o600);
    assert_eq!(std::fs::metadata(&d).unwrap().permissions().mode() & 0o777, 0o700);
    // The mail file never holds the password.
    let holds = |needle: &str| std::fs::read_dir(&d).unwrap().filter(|f| f.as_ref().unwrap().file_name().to_string_lossy().starts_with("mail.db")).any(|f| {
        let b = std::fs::read(f.unwrap().path()).unwrap();
        b.windows(needle.len()).any(|w| w == needle.as_bytes())
    });
    assert!(!holds(PASSWORD) && holds("zebrafish"));
    e.remove_account(&a).unwrap();
    assert!(!holds("zebrafish") && !holds(ME));
    assert!(e.secrets.get(&a).is_none() && !std::fs::read_to_string(d.join("passwords")).unwrap().contains("horse"));
}
