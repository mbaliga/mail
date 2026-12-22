import XCTest
@testable import MailKit

/// What a message is made of, how it is shown, and how one is written.
final class MessageTests: XCTestCase {
    private func structure(_ s: String) throws -> BodyPart {
        let parsed = try XCTUnwrap(ImapResponseParser.parse(Array("* 1 FETCH (BODYSTRUCTURE \(s))\r\n".utf8)))
        guard case .data(_, _, let values) = parsed.0 else { throw MailError.unreadable("not data") }
        return try XCTUnwrap(BodyPart.parse(values[0].items[1]))
    }

    func testAPlainMessageIsPartOne() throws {
        let p = try structure(#"("TEXT" "PLAIN" ("CHARSET" "utf-8" "FORMAT" "flowed") NIL NIL "QUOTED-PRINTABLE" 120 4 NIL NIL NIL)"#)
        XCTAssertEqual([p.id, p.mime, p.charset ?? "", p.encoding], ["1", "text/plain", "utf-8", "quoted-printable"])
        XCTAssertTrue(p.flowed && p.body.plain?.id == "1" && p.attachments.isEmpty)
    }

    func testTheTextTheInlinePictureAndTheAttachmentsAreToldApart() throws {
        let p = try structure(#"((("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "7BIT" 10 1)(("TEXT" "HTML" ("CHARSET" "utf-8") NIL NIL "BASE64" 100 2 NIL NIL NIL)"#
            + #"("IMAGE" "PNG" ("NAME" "logo.png") "<logo@x>" NIL "BASE64" 7800 NIL ("INLINE" ("FILENAME" "logo.png")) NIL) "RELATED") "ALTERNATIVE")"#
            + #"("APPLICATION" "PDF" NIL NIL NIL "BASE64" 780 NIL ("ATTACHMENT" ("FILENAME*0*" "utf-8''%C3%9Cber" "FILENAME*1" "gabe.pdf")) NIL)"#
            + #"("TEXT" "PLAIN" ("NAME" "notes.txt") NIL NIL "7BIT" 5 1 NIL ("ATTACHMENT" NIL) NIL)"#
            + #"("MESSAGE" "RFC822" NIL NIL NIL "7BIT" 400 ("d" "s" NIL NIL NIL NIL NIL NIL NIL NIL) ("TEXT" "PLAIN" NIL NIL NIL "7BIT" 5 1) 9) "MIXED")"#)
        XCTAssertEqual(p.body.plain?.id, "1.1")
        XCTAssertEqual(p.body.html?.id, "1.2.1")
        XCTAssertEqual(p.attachments.map { "\($0.id) \($0.fileName ?? "-")" }, ["2 Übergabe.pdf", "3 notes.txt", "4 -"])
        XCTAssertEqual(p.inlineImages.first?.contentId, "logo@x")
    }

    /// The same cases hold the Ubuntu Touch app's sanitiser to the same answers.
    func testNothingThatCanRunOrLoadSurvives() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../scripts/html-cases.json").standardized
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(cases.count, 20)
        for c in cases { XCTAssertEqual(Html.sanitize(c[0], remote: false).html, c[1], c[0]) }
    }

    func testRemotePicturesWaitToBeAskedForAndTrackingPixelsNeverLoad() {
        let mail = "<img src=\"http://shop.example/hat.jpg\" width=300 alt=Hat><img src=\"https://t.example/open.gif?u=1\" width=1 height=1><img src=\"cid:logo@x\"><img src=\"data:image/png;base64,AA==\">"
        let shut = Html.sanitize(mail, remote: false) { $0 == "logo@x" ? "data:image/png;base64,QUI=" : nil }
        XCTAssertEqual(shut.blocked, 1)
        XCTAssertTrue(!shut.html.contains("http") && shut.html.contains("base64,QUI=") && shut.html.contains("<span>Hat</span>"), shut.html)
        let open = Html.sanitize(mail, remote: true)
        XCTAssertEqual(open.blocked, 0)
        XCTAssertTrue(open.html.contains("src=\"https://shop.example/hat.jpg\"") && !open.html.contains("t.example"), open.html)
        XCTAssertTrue(Html.page(shut.html, remote: false).contains("img-src data:;") && Html.page("", remote: false).contains("default-src 'none'"))
    }

    func testHtmlReadsAsText() {
        let h = "<html><head><title>x</title><style>p{}</style></head><body><h1>Hello&nbsp;Ada</h1><p>One<br>two &amp; <b>three</b></p><ul><li>a<li>b</ul><table><tr><td>c</td><td>d</td></tr></table><script>no</script></body></html>"
        XCTAssertEqual(Html.toText(h), "Hello Ada\n\nOne\ntwo & three\n\n\u{2022} a\n\u{2022} b\n\nc d")
        XCTAssertEqual(Html.decodeEntities("&lt;&#39;&#x1F600;&bogus; &amp &"), "<'\u{1F600}&bogus; &amp &")
    }

    func testThePreviewIsWhatWasWrittenThisTime() {
        XCTAssertEqual(Html.preview("Yes, 3 pm.\n\nOn Tue 3 Nov 2026 at 14:05, Ada wrote:\n> Shall we?"), "Yes, 3 pm.")
        XCTAssertEqual(Html.preview("Thanks\n-- \nAda\nCEO"), "Thanks")
        XCTAssertEqual(Html.preview("> only a quote"), "> only a quote")
        XCTAssertTrue(Html.preview(String(repeating: "word ", count: 100)).hasSuffix("word…"))
        XCTAssertEqual(Html.unflow("a long \r\nline\r\n> quoted \r\n> too\r\n-- \r\nAda", delSp: false), "a long line\n> quoted too\n-- \nAda")
    }

    func testPlainTextIsShownWithItsLinksAndNothingOfItsOwn() {
        let h = Html.fromPlain("See https://x.org/a?b=1&c=2.\n<script>alert(1)</script>\n> old")
        XCTAssertTrue(h.contains("<a href=\"https://x.org/a?b=1&amp;c=2\">https://x.org/a?b=1&amp;c=2</a>."), h)
        XCTAssertTrue(h.contains("&lt;script&gt;") && !h.contains("<script"), h)
    }

    func testDatesBothWays() throws {
        let t = try XCTUnwrap(MailDates.parse("Tue, 3 Nov 2026 14:05:09 +0000"))
        let india = try XCTUnwrap(TimeZone(secondsFromGMT: 330 * 60)), utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(MailDates.header(t, in: india), "Tue, 3 Nov 2026 19:35:09 +0530")
        XCTAssertEqual(MailDates.parseInternal(" 3-Nov-2026 14:05:09 +0000"), t)
        XCTAssertEqual(MailDates.quote(t, in: utc), "Tue 3 Nov 2026 at 14:05")
    }

    func testAddressesAsPeopleTypeThem() throws {
        let l = try Addresses.parse("Ada <ada@x.org>, \"Lovelace, B.\" <b@y.org>; c@z.org, ADA@x.org,")
        XCTAssertEqual(l, [EmailAddress(address: "ada@x.org", name: "Ada"), EmailAddress(address: "b@y.org", name: "Lovelace, B."), EmailAddress(address: "c@z.org")])
        XCTAssertEqual(try Addresses.parse(Addresses.render(l)), l)
        for bad in ["ada", "ada@", "@x", "a b@x.org", "a@b@c", "a@x.org\r\nBcc: z@z.org"] { XCTAssertThrowsError(try Addresses.parse(bad), bad) }
    }

    private var source: Quoting.Source {
        Quoting.Source(from: EmailAddress(address: "bob@y.org", name: "Bob"), to: [EmailAddress(address: "ada@x.org"), EmailAddress(address: "carol@z.org")], cc: [EmailAddress(address: "dan@z.org")], subject: "RE: Fwd: Plans",
                       date: Date(timeIntervalSince1970: 1_793_714_709), text: "Shall we?\n\n> earlier", messageId: "m2@y", references: ["m1@y"])
    }

    func testAReplyGoesToTheRightPeopleAndQuotes() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let r = Quoting.reply(source, me: "ADA@x.org", all: false, zone: utc)
        XCTAssertEqual([Addresses.render(r.to), Addresses.render(r.cc), r.subject], ["Bob <bob@y.org>", "", "Re: Plans"])
        XCTAssertEqual(r.text, "\n\nOn Tue 3 Nov 2026 at 14:05, Bob wrote:\n> Shall we?\n>\n>> earlier")
        XCTAssertEqual(r.inReplyTo, "m2@y")
        XCTAssertEqual(r.references, ["m1@y", "m2@y"])
        XCTAssertEqual(Addresses.render(Quoting.reply(source, me: "ada@x.org", all: true, zone: utc).cc), "carol@z.org, dan@z.org")
        var mine = source
        mine.from = EmailAddress(address: "ada@x.org")
        mine.to = [EmailAddress(address: "bob@y.org")]
        XCTAssertEqual(Addresses.render(Quoting.reply(mine, me: "ada@x.org", all: false, zone: utc).to), "bob@y.org")
        let f = Quoting.forward(source, zone: utc)
        XCTAssertEqual(f.subject, "Fwd: Plans")
        XCTAssertTrue(f.text.contains("From: Bob <bob@y.org>\nDate: Tue 3 Nov 2026 at 14:05\nSubject: RE: Fwd: Plans\nTo: ada@x.org, carol@z.org\n"), f.text)
    }

    func testAMessageGoesOutWellFormedAndWithoutItsBcc() throws {
        var m = Outgoing(from: EmailAddress(address: "ada@x.org", name: "Ada Löv"), to: [EmailAddress(address: "b@y.org")], messageId: Outgoing.newMessageId("ada@x.org"))
        m.bcc = [EmailAddress(address: "secret@z.org")]
        m.subject = "Grüße\r\nBcc: evil@z.org"
        m.text = "Hi\n From here \nFrom there"
        m.references = (0..<9).map { "a-rather-long-message-id-\($0)@example.org" }
        m.files = [OutgoingFile(name: "Zahlen ü.csv", mime: "text/csv", bytes: Data("1,2".utf8))]
        let wire = String(decoding: m.build(withBcc: false), as: UTF8.self)
        XCTAssertFalse(wire.contains("secret@z.org"))
        XCTAssertTrue(String(decoding: m.build(withBcc: true), as: UTF8.self).contains("Bcc: secret@z.org\r\n"))
        let gap = try XCTUnwrap(wire.range(of: "\r\n\r\n"))
        let head = String(wire[..<gap.lowerBound]), body = String(wire[gap.upperBound...])
        XCTAssertTrue(head.components(separatedBy: "\r\n").allSatisfy { $0.count <= 78 }, head)
        XCTAssertTrue(!head.contains("\r\nBcc:") && head.contains("From: =?UTF-8?B?") && head.contains("Content-Type: multipart/mixed; boundary="), head)
        XCTAssertTrue(body.contains("Hi\r\n  From here\r\n From there\r\n"), body)
        XCTAssertTrue(body.contains("filename*=UTF-8''Zahlen%20%C3%BC.csv") && body.contains("MSwy\r\n"), body)
        XCTAssertEqual(m.recipients, ["b@y.org", "secret@z.org"])
    }

    func testMailtoFillsInOnlyWhatCanBeSeen() {
        XCTAssertEqual(Html.mailto("mailto:a@x.org,b@y.org?subject=Hi%20there&cc=c@z.org&attach=/etc/passwd&body=One%0ATwo"), ["to": "a@x.org,b@y.org", "cc": "c@z.org", "subject": "Hi there", "body": "One\nTwo"])
        XCTAssertNil(Html.mailto("https://x"))
    }
}
