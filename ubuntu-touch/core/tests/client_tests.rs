//! The IMAP and SMTP sessions against scripted in-memory streams (no network).
use mailcore::client::*;
use mailcore::error::MailError;
use mailcore::net::{ask_for_tls, Opened, Proto};
use mailcore::smtp::*;
use std::io::{Cursor, Read, Write};
use std::sync::{Arc, Mutex};

/// Replays canned server bytes; records what the client wrote.
struct Script {
    input: Cursor<Vec<u8>>,
    wrote: Arc<Mutex<Vec<u8>>>,
}
impl Read for Script {
    fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
        // Dribble 7 bytes at a time to exercise the incomplete-response path.
        let n = b.len().min(7);
        self.input.read(&mut b[..n])
    }
}
impl Write for Script {
    fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
        self.wrote.lock().unwrap().extend_from_slice(b);
        Ok(b.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}
fn script(server: &str) -> (Script, Arc<Mutex<Vec<u8>>>) {
    let wrote = Arc::new(Mutex::new(Vec::new()));
    (Script { input: Cursor::new(server.as_bytes().to_vec()), wrote: wrote.clone() }, wrote)
}
fn opened(server: &str) -> (Opened, Arc<Mutex<Vec<u8>>>) {
    let (s, w) = script(server);
    (Opened { stream: Box::new(s), greeted: false }, w)
}
fn said(w: &Arc<Mutex<Vec<u8>>>) -> String {
    String::from_utf8(w.lock().unwrap().clone()).unwrap()
}

#[test]
fn full_session_login_select_fetch() {
    let (o, w) = opened(
        "* OK IMAP ready\r\n* CAPABILITY IMAP4rev1\r\nA1 OK\r\n+ go\r\n+ go\r\nA2 OK LOGIN completed\r\n* CAPABILITY IMAP4rev1 MOVE\r\nA3 OK\r\n\
        * 2 EXISTS\r\n* OK [UIDVALIDITY 7] x\r\nA4 OK [READ-WRITE] done\r\n\
        * 1 FETCH (UID 10 FLAGS () INTERNALDATE \"02-Nov-2026 10:00:00 +0000\" ENVELOPE (\"Mon, 2 Nov 2026 10:00:00 +0000\" \"first\" ((\"A\" NIL \"a\" \"x.org\")) NIL NIL NIL NIL NIL NIL \"<m1@x>\") BODY[HEADER.FIELDS (REFERENCES)] {23}\r\nReferences: <r1> <r2>\r\n)\r\n\
        * 2 FETCH (UID 11 FLAGS (\\Seen \\Flagged))\r\n\
        A5 OK FETCH done\r\nA6 OK bye\r\n",
    );
    let mut c = ImapClient::open(o).unwrap();
    c.login("ada@x.org", "p\"w").unwrap();
    assert!(c.has("move"));
    assert_eq!(c.select("INBOX").unwrap(), Selected { exists: 2, uid_validity: 7 });
    let f = c.fetch("1:*", "UID FLAGS", false).unwrap();
    assert_eq!(f.iter().map(|f| f.uid).collect::<Vec<_>>(), [10, 11]);
    assert_eq!((f[0].flags, f[1].flags), (Some(0), Some(SEEN | FLAGGED)));
    assert_eq!(f[0].envelope.as_ref().unwrap().subject, "first");
    assert_eq!(f[0].received, Some(1_793_613_600));
    assert_eq!(f[0].references, ["r1", "r2"]);
    c.logout();
    assert!(said(&w).contains("LOGIN {9}\r\nada@x.org {3}\r\np\"w\r\n"));
}

#[test]
fn a_refused_password_is_reported_without_repeating_it() {
    let (o, _) = opened("* OK hi\r\n* CAPABILITY IMAP4rev1 AUTH=PLAIN SASL-IR\r\nA1 OK\r\nA2 NO [AUTHENTICATIONFAILED] Invalid credentials\r\n");
    let err = ImapClient::open(o).unwrap().login("ada", "hunter2-secret").unwrap_err();
    assert_eq!(err, MailError::Auth(Some("Invalid credentials".into())));
    assert!(!err.to_string().contains("hunter2") && !format!("{err:?}").contains("hunter2"));
}

#[test]
fn greeting_refusal_early_close_and_line_breaks_in_credentials() {
    assert!(matches!(ImapClient::open(opened("* BYE go away\r\n").0), Err(MailError::Refused(_))));
    assert!(matches!(ImapClient::open(opened("* OK hi\r\n").0).unwrap().list(), Err(MailError::Closed)));
    let (o, w) = opened("* OK hi\r\n");
    assert!(matches!(ImapClient::open(o).unwrap().login("a\r\nA9 LOGOUT", "x"), Err(MailError::Input(_))));
    assert_eq!(said(&w), "");
}

#[test]
fn without_move_it_copies_and_without_uidplus_it_never_expunges_what_others_marked() {
    let (o, w) = opened("* OK hi\r\nA1 OK [COPYUID 5 3:4 8:9] copied\r\nA2 OK\r\n");
    let map = ImapClient::open(o).unwrap().move_to("3:4", "Archive").unwrap();
    assert_eq!(map, [(3, 8), (4, 9)]);
    assert_eq!(said(&w), "A1 UID COPY 3:4 \"Archive\"\r\nA2 UID STORE 3:4 +FLAGS.SILENT (\\Deleted)\r\n");
}

#[test]
fn encryption_is_asked_for_before_anything_is_said_and_refusal_ends_it() {
    let (mut s, w) = script("* OK ready\r\n* CAPABILITY IMAP4rev1 STARTTLS\r\nS1 OK go ahead\r\n");
    ask_for_tls(&mut s, "x", Proto::Imap).unwrap();
    assert_eq!(said(&w), "S1 STARTTLS\r\n");
    let (mut s, _) = script("* OK ready\r\nS1 BAD unknown command\r\n");
    assert_eq!(ask_for_tls(&mut s, "x", Proto::Imap), Err(MailError::NoStartTls("x".into())));
    let (mut s, w) = script("220 hi\r\n250-x\r\n250 STARTTLS\r\n220 go\r\n");
    ask_for_tls(&mut s, "x", Proto::Smtp).unwrap();
    assert_eq!(said(&w), "EHLO [127.0.0.1]\r\nSTARTTLS\r\n");
    // A server, or someone in the middle, that says it cannot: nothing more is said.
    let (mut s, w) = script("220 hi\r\n250-x\r\n250 AUTH PLAIN\r\n");
    assert_eq!(ask_for_tls(&mut s, "x", Proto::Smtp), Err(MailError::NoStartTls("x".into())));
    assert_eq!(said(&w), "EHLO [127.0.0.1]\r\n");
}

#[test]
fn what_follows_the_go_ahead_is_left_for_the_encrypted_connection() {
    let (mut s, _) = script("* OK ready\r\nS1 OK go\r\n* 9 EXISTS\r\n");
    ask_for_tls(&mut s, "x", Proto::Imap).unwrap();
    let mut rest = String::new();
    s.read_to_string(&mut rest).unwrap();
    assert_eq!(rest, "* 9 EXISTS\r\n");
}

#[test]
fn smtp_sends_to_everyone_or_nobody() {
    let (o, w) = opened("220 hi\r\n250-x\r\n250-SIZE 1000\r\n250 AUTH PLAIN\r\n235 ok\r\n250 ok\r\n250 ok\r\n250 ok\r\n354 go\r\n250 queued\r\n");
    let mut c = SmtpClient::open(o, "smtp.x").unwrap();
    c.login("ada", "pw").unwrap();
    c.send("ada@x.org", &["b@y.org".into(), "c@z.org".into()], b"Subject: x\n\n.hidden\n").unwrap();
    assert!(said(&w).ends_with("MAIL FROM:<ada@x.org> SIZE=20\r\nRCPT TO:<b@y.org>\r\nRCPT TO:<c@z.org>\r\nDATA\r\nSubject: x\r\n\r\n..hidden\r\n.\r\n"));

    let (o, w) = opened("220 hi\r\n250 x\r\n250 ok\r\n250 ok\r\n550 no such person\r\n250 reset\r\n");
    let e = SmtpClient::open(o, "smtp.x").unwrap().send("ada@x.org", &["b@y.org".into(), "nobody@z.org".into()], b"x\n").unwrap_err();
    assert_eq!(e, MailError::Smtp { code: 550, text: "nobody@z.org was refused: no such person".into() });
    assert!(!e.is_temporary() && !said(&w).contains("DATA"));
}

#[test]
fn a_connection_lost_after_the_message_went_is_not_tried_again() {
    let (o, _) = opened("220 hi\r\n250 x\r\n250 ok\r\n250 ok\r\n354 go\r\n");
    let e = SmtpClient::open(o, "smtp.x").unwrap().send("ada@x.org", &["b@y.org".into()], b"x\n").unwrap_err();
    assert_eq!(e, MailError::MaybeSent);
    assert!(!e.is_temporary());
}

#[test]
fn smtp_refuses_an_address_that_would_start_another_command_and_a_message_too_big() {
    let (o, w) = opened("220 hi\r\n250-x\r\n250 SIZE 5\r\n");
    let mut c = SmtpClient::open(o, "smtp.x").unwrap();
    assert!(matches!(c.send("a@x", &["b@y>\r\nRCPT TO:<z@z".into()], b"x"), Err(MailError::Input(_))));
    assert!(matches!(c.send("a@x", &["b@y".into()], b"0123456789"), Err(MailError::Smtp { code: 552, .. })));
    assert_eq!(said(&w), "EHLO [127.0.0.1]\r\n");
}
