//! What a message is made of, how it is shown, and how one is written.
use mailcore::compose::*;
use mailcore::envelope::{format_date, parse_date, parse_internal_date, quote_date, EmailAddress};
use mailcore::html::*;
use mailcore::imap::{parse_response, ImapResponse};
use mailcore::structure::BodyPart;

fn structure(s: &str) -> BodyPart {
    let line = format!("* 1 FETCH (BODYSTRUCTURE {s})\r\n");
    let (ImapResponse::Data { values, .. }, _) = parse_response(line.as_bytes()).unwrap().unwrap() else { panic!() };
    BodyPart::parse(&values[0].items()[1]).unwrap()
}

#[test]
fn a_plain_message_is_part_one() {
    let p = structure(r#"("TEXT" "PLAIN" ("CHARSET" "utf-8" "FORMAT" "flowed") NIL NIL "QUOTED-PRINTABLE" 120 4 NIL NIL NIL)"#);
    assert_eq!((p.id.as_str(), p.mime.as_str(), p.charset.as_deref(), p.encoding.as_str(), p.flowed), ("1", "text/plain", Some("utf-8"), "quoted-printable", true));
    assert_eq!(p.body().0.unwrap().id, "1");
    assert!(p.attachments().is_empty());
}

#[test]
fn the_text_the_inline_picture_and_the_attachments_are_told_apart() {
    let p = structure(concat!(
        r#"((("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "7BIT" 10 1)(("TEXT" "HTML" ("CHARSET" "utf-8") NIL NIL "BASE64" 100 2 NIL NIL NIL)"#,
        r#"("IMAGE" "PNG" ("NAME" "logo.png") "<logo@x>" NIL "BASE64" 7800 NIL ("INLINE" ("FILENAME" "logo.png")) NIL) "RELATED") "ALTERNATIVE")"#,
        r#"("APPLICATION" "PDF" NIL NIL NIL "BASE64" 780 NIL ("ATTACHMENT" ("FILENAME*0*" "utf-8''%C3%9Cber" "FILENAME*1" "gabe.pdf")) NIL)"#,
        r#"("TEXT" "PLAIN" ("NAME" "notes.txt") NIL NIL "7BIT" 5 1 NIL ("ATTACHMENT" NIL) NIL)"#,
        r#"("MESSAGE" "RFC822" NIL NIL NIL "7BIT" 400 ("d" "s" NIL NIL NIL NIL NIL NIL NIL NIL) ("TEXT" "PLAIN" NIL NIL NIL "7BIT" 5 1) 9) "MIXED")"#
    ));
    let (plain, html) = p.body();
    assert_eq!((plain.unwrap().id.as_str(), html.unwrap().id.as_str()), ("1.1", "1.2.1"));
    assert_eq!(p.attachments().iter().map(|a| (a.id.as_str(), a.file_name.as_deref().unwrap_or("-"))).collect::<Vec<_>>(), [("2", "Übergabe.pdf"), ("3", "notes.txt"), ("4", "-")]);
    assert_eq!(p.inline_images()[0].content_id.as_deref(), Some("logo@x"));
}

fn safe(h: &str) -> String {
    sanitize(h, false, &|_| None).html
}

#[test]
fn nothing_that_can_run_or_load_survives() {
    for (bad, good) in [
        ("<p>a</p><script>alert(1)</script><p>b</p>", "<p>a</p><p>b</p>"),
        ("<SCRIPT src=x>a</SCRIPT >b", "b"),
        ("<img src=x onerror=alert(1)>", "<img>"),
        ("<a href=\"javascript:alert(1)\" onclick='x()'>a</a>", "<a>a</a>"),
        ("<a href=\" java\nscript:alert(1)\">a</a>", "<a>a</a>"),
        ("<a href=\"&#106;avascript:alert(1)\">a</a>", "<a>a</a>"),
        ("<a href=\"https://x.org/?a=1&amp;b=2\">a</a>", "<a href=\"https://x.org/?a=1&amp;b=2\">a</a>"),
        ("<iframe src=\"https://x\"></iframe>t", "t"),
        ("<svg><a xlink:href='x'></a></svg>t", "t"),
        ("<meta http-equiv=refresh content='0;url=x'><base href=x><link rel=stylesheet href=x>t", "t"),
        ("<form action=x><input name=q>t</form>", "t"),
        ("<b title=\"&quot;><script>\">t</b>", "<b title=\"&quot;&gt;&lt;script&gt;\">t</b>"),
        ("<div style=\"background:url(https://x/y.png);color:red\">t</div>", "<div style=\"background:none;color:red\">t</div>"),
        ("<div style=\"background:u\\72l(https://x)\">t</div>", "<div>t</div>"),
        ("<style>@import 'https://x'; p{color:red;background:url( 'https://x' )}</style>", "<style> p{color:red;background:none}</style>"),
        ("<style>p{}</style><!-- <script> -->t", "<style>p{}</style>t"),
        ("1 < 2 and <3", "1 &lt; 2 and &lt;3"),
        ("<body bgcolor=red>t", "<div bgcolor=\"red\">t</div>"),
        ("</div></td>t<b>u", "t<b>u</b>"),
        ("<script>never closed", ""),
        ("<p", "<p></p>"),
    ] {
        assert_eq!(safe(bad), good, "{bad}");
    }
}

#[test]
fn remote_pictures_wait_to_be_asked_for_and_tracking_pixels_never_load() {
    let mail = "<img src=\"http://shop.example/hat.jpg\" width=300 alt=Hat><img src=\"https://t.example/open.gif?u=1\" width=1 height=1><img src=\"cid:logo@x\"><img src=\"data:image/png;base64,AA==\">";
    let shut = sanitize(mail, false, &|c| (c == "logo@x").then(|| "data:image/png;base64,QUI=".into()));
    assert_eq!(shut.blocked, 1);
    assert!(!shut.html.contains("http") && shut.html.contains("base64,QUI=") && shut.html.contains("alt=\"Hat\""));
    let open = sanitize(mail, true, &|_| None);
    assert_eq!(open.blocked, 0);
    assert!(open.html.contains("src=\"https://shop.example/hat.jpg\"") && !open.html.contains("t.example"));
    assert!(page(&shut.html, false).contains("img-src data:;") && page("", false).contains("default-src 'none'"));
}

#[test]
fn html_reads_as_text() {
    let h = "<html><head><title>x</title><style>p{}</style></head><body><h1>Hello&nbsp;Ada</h1><p>One<br>two &amp; <b>three</b></p><ul><li>a<li>b</ul><table><tr><td>c</td><td>d</td></tr></table><script>no</script></body></html>";
    assert_eq!(to_text(h), "Hello Ada\n\nOne\ntwo & three\n\n\u{2022} a\n\u{2022} b\n\nc d");
    assert_eq!(decode_entities("&lt;&#39;&#x1F600;&bogus; &amp &"), "<'\u{1F600}&bogus; &amp &");
}

#[test]
fn the_preview_is_what_was_written_this_time() {
    assert_eq!(preview("Yes, 3 pm.\n\nOn Tue 3 Nov 2026 at 14:05, Ada wrote:\n> Shall we?"), "Yes, 3 pm.");
    assert_eq!(preview("Thanks\n-- \nAda\nCEO"), "Thanks");
    assert_eq!(preview("> only a quote"), "> only a quote");
    assert!(preview(&"word ".repeat(100)).ends_with("word…"));
    assert_eq!(unflow("a long \r\nline\r\n> quoted \r\n> too\r\n-- \r\nAda", false), "a long line\n> quoted too\n-- \nAda");
}

#[test]
fn plain_text_is_shown_with_its_links_and_nothing_of_its_own() {
    let h = from_plain("See https://x.org/a?b=1&c=2.\n<script>alert(1)</script>\n> old");
    assert!(h.contains("<a href=\"https://x.org/a?b=1&amp;c=2\">https://x.org/a?b=1&amp;c=2</a>."));
    assert!(h.contains("&lt;script&gt;") && !h.contains("<script"));
}

#[test]
fn dates_both_ways() {
    let t = parse_date("Tue, 3 Nov 2026 14:05:09 +0000").unwrap();
    assert_eq!(format_date(t, 330), "Tue, 3 Nov 2026 19:35:09 +0530");
    assert_eq!(parse_date(&format_date(t, -210)), Some(t));
    assert_eq!(parse_internal_date(" 3-Nov-2026 14:05:09 +0000"), Some(t));
    assert_eq!(quote_date(t, 0), "Tue 3 Nov 2026 at 14:05");
    assert_eq!(format_date(951_782_400, 0), "Tue, 29 Feb 2000 00:00:00 +0000");
}

fn who(a: &str, n: Option<&str>) -> EmailAddress {
    EmailAddress { address: a.into(), name: n.map(Into::into) }
}

#[test]
fn addresses_as_people_type_them() {
    let l = parse_addresses("Ada <ada@x.org>, \"Lovelace, B.\" <b@y.org>; c@z.org, ADA@x.org,").unwrap();
    assert_eq!(l, [who("ada@x.org", Some("Ada")), who("b@y.org", Some("Lovelace, B.")), who("c@z.org", None)]);
    assert_eq!(parse_addresses(&render(&l)).unwrap(), l);
    for bad in ["ada", "ada@", "@x", "a b@x.org", "a@b@c", "a@x.org\r\nBcc: z@z.org"] {
        assert!(parse_addresses(bad).is_err(), "{bad}");
    }
}

fn source() -> Source {
    Source {
        from: Some(who("bob@y.org", Some("Bob"))), reply_to: vec![], to: vec![who("ada@x.org", None), who("carol@z.org", None)], cc: vec![who("dan@z.org", None)], subject: "RE: Fwd: Plans".into(),
        date: 1_793_714_709, text: "Shall we?\n\n> earlier".into(), message_id: Some("m2@y".into()), references: vec!["m1@y".into()],
    }
}

#[test]
fn a_reply_goes_to_the_right_people_and_quotes() {
    let r = reply(&source(), "ADA@x.org", false, 0);
    assert_eq!((render(&r.to).as_str(), render(&r.cc).as_str(), r.subject.as_str()), ("Bob <bob@y.org>", "", "Re: Plans"));
    assert_eq!(r.text, "\n\nOn Tue 3 Nov 2026 at 14:05, Bob wrote:\n> Shall we?\n>\n>> earlier");
    assert_eq!((r.in_reply_to.as_deref(), r.references), (Some("m2@y"), vec!["m1@y".to_string(), "m2@y".into()]));
    assert_eq!(render(&reply(&source(), "ada@x.org", true, 0).cc), "carol@z.org, dan@z.org");
    let mine = Source { from: Some(who("ada@x.org", None)), to: vec![who("bob@y.org", None)], cc: vec![], ..source() };
    assert_eq!(render(&reply(&mine, "ada@x.org", false, 0).to), "bob@y.org");
    let f = forward(&source(), 0);
    assert!(f.subject == "Fwd: Plans" && f.text.contains("From: Bob <bob@y.org>\nDate: Tue 3 Nov 2026 at 14:05\nSubject: RE: Fwd: Plans\nTo: ada@x.org, carol@z.org\n"));
}

#[test]
fn a_message_goes_out_well_formed_and_without_its_bcc() {
    let m = Outgoing {
        from: who("ada@x.org", Some("Ada Löv")), to: vec![who("b@y.org", None)], cc: vec![], bcc: vec![who("secret@z.org", None)], subject: "Grüße\r\nBcc: evil@z.org".into(), text: "Hi\n From here \nFrom there".into(),
        in_reply_to: None, references: (0..9).map(|i| format!("a-rather-long-message-id-{i}@example.org")).collect(), message_id: new_message_id("ada@x.org"), date: 0, offset: 0,
        attachments: vec![Attachment { name: "Zahlen ü.csv".into(), mime: "text/csv".into(), bytes: b"1,2".to_vec() }],
    };
    let wire = String::from_utf8(m.build(false)).unwrap();
    assert!(!wire.contains("secret@z.org") && String::from_utf8(m.build(true)).unwrap().contains("Bcc: secret@z.org\r\n"));
    let (head, body) = wire.split_once("\r\n\r\n").unwrap();
    assert!(head.lines().all(|l| l.chars().count() <= 78), "{head}");
    assert!(!head.contains("\r\nBcc:") && head.contains("From: =?UTF-8?B?") && head.contains("Content-Type: multipart/mixed; boundary="));
    assert!(body.contains("\r\n From here\r\n From there\r\n") || body.contains("Hi\r\n  From here\r\n From there\r\n"), "{body}");
    assert!(body.contains("filename*=UTF-8''Zahlen%20%C3%BC.csv") && body.contains("MSwy\r\n"));
    assert_eq!(m.recipients(), ["b@y.org", "secret@z.org"]);
}

#[test]
fn mailto_fills_in_only_what_can_be_seen() {
    let m = mailto("mailto:a@x.org,b@y.org?subject=Hi%20there&cc=c@z.org&attach=/etc/passwd&body=One%0ATwo").unwrap();
    assert_eq!((m["to"].as_str(), m["cc"].as_str(), m["subject"].as_str(), m["body"].as_str()), ("a@x.org,b@y.org", "c@z.org", "Hi there", "One\nTwo"));
    assert_eq!(m.len(), 4);
    assert!(mailto("https://x").is_none());
}
