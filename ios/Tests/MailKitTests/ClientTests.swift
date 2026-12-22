import XCTest
@testable import MailKit

/// The IMAP and SMTP sessions against scripted streams (no network).
final class ClientTests: XCTestCase {
    func testFullSessionLoginSelectFetch() async throws {
        let s = Script("* OK IMAP ready\r\n* CAPABILITY IMAP4rev1\r\nA1 OK\r\n+ go\r\n+ go\r\nA2 OK LOGIN completed\r\n* CAPABILITY IMAP4rev1 MOVE\r\nA3 OK\r\n"
            + "* 2 EXISTS\r\n* OK [UIDVALIDITY 7] x\r\nA4 OK [READ-WRITE] done\r\n"
            + "* 1 FETCH (UID 10 FLAGS () INTERNALDATE \"02-Nov-2026 10:00:00 +0000\" ENVELOPE (\"Mon, 2 Nov 2026 10:00:00 +0000\" \"first\" ((\"A\" NIL \"a\" \"x.org\")) NIL NIL NIL NIL NIL NIL \"<m1@x>\") BODY[HEADER.FIELDS (REFERENCES)] {23}\r\nReferences: <r1> <r2>\r\n)\r\n"
            + "* 2 FETCH (UID 11 FLAGS (\\Seen \\Flagged))\r\nA5 OK FETCH done\r\nA6 OK bye\r\n")
        let c = try await ImapClient(s.opened)
        try await c.login(user: "ada@x.org", password: "p\"w")
        XCTAssertTrue(c.has("move"))
        let sel = try await c.select("INBOX")
        XCTAssertEqual(sel.exists, 2)
        XCTAssertEqual(sel.uidValidity, 7)
        let f = try await c.fetch("1:*", "UID FLAGS", byUid: false)
        XCTAssertEqual(f.map(\.uid), [10, 11])
        XCTAssertEqual(f.map(\.flags), [[], [.seen, .flagged]])
        XCTAssertEqual(f[0].envelope?.subject, "first")
        XCTAssertEqual(f[0].received, Date(timeIntervalSince1970: 1_793_613_600))
        XCTAssertEqual(f[0].references, ["r1", "r2"])
        await c.logout()
        XCTAssertTrue(s.said.contains("LOGIN {9}\r\nada@x.org {3}\r\np\"w\r\n"), s.said)
    }

    func testARefusedPasswordIsReportedWithoutRepeatingIt() async throws {
        let c = try await ImapClient(Script("* OK hi\r\n* CAPABILITY IMAP4rev1 AUTH=PLAIN SASL-IR\r\nA1 OK\r\nA2 NO [AUTHENTICATIONFAILED] Invalid credentials\r\n").opened)
        do {
            try await c.login(user: "ada", password: "hunter2-secret")
            XCTFail("signed in")
        } catch {
            XCTAssertEqual(error as? MailError, .auth("Invalid credentials"))
            XCTAssertFalse("\(error) \(String(reflecting: error))".contains("hunter2"))
        }
    }

    func testGreetingRefusalEarlyCloseAndLineBreaksInCredentials() async throws {
        await XCTAssertThrows(try await ImapClient(Script("* BYE go away\r\n").opened)) { if case .refused = $0 { return true } else { return false } }
        let c = try await ImapClient(Script("* OK hi\r\n").opened)
        await XCTAssertThrows(try await c.list()) { $0 == .closed }
        let s = Script("* OK hi\r\n")
        let d = try await ImapClient(s.opened)
        await XCTAssertThrows(try await d.login(user: "a\r\nA9 LOGOUT", password: "x")) { if case .input = $0 { return true } else { return false } }
        XCTAssertEqual(s.said, "")
    }

    func testWithoutMoveItCopiesAndWithoutUidplusItNeverExpunges() async throws {
        let s = Script("* OK hi\r\nA1 OK [COPYUID 5 3:4 8:9] copied\r\nA2 OK\r\n")
        let map = try await ImapClient(s.opened).move("3:4", to: "Archive")
        XCTAssertEqual(map, [3: 8, 4: 9])
        XCTAssertEqual(s.said, "A1 UID COPY 3:4 \"Archive\"\r\nA2 UID STORE 3:4 +FLAGS.SILENT (\\Deleted)\r\n")
    }

    /// Plays a server's lines to the talk before encryption; answers what was said and how it ended.
    private func talk(_ proto: MailProtocol, _ lines: [String]) -> (said: [String], end: StartTlsTalk.Step) {
        var t = StartTlsTalk(host: "x", proto: proto)
        var said: [String] = []
        for l in lines {
            let step = t.heard(l)
            switch step {
            case .wait: continue
            case .say(let s): said.append(s)
            default: return (said, step)
            }
        }
        return (said, .wait)
    }

    func testEncryptionIsAskedForBeforeAnythingIsSaidAndRefusalEndsIt() {
        var r = talk(.imap, ["* OK ready", "* CAPABILITY IMAP4rev1 STARTTLS", "S1 OK go ahead"])
        XCTAssertEqual(r.said, ["S1 STARTTLS\r\n"])
        XCTAssertEqual(r.end, .go)
        XCTAssertEqual(talk(.imap, ["* OK ready", "S1 BAD unknown command"]).end, .refuse(.noStartTls("x")))
        r = talk(.smtp, ["220 hi", "250-x", "250 STARTTLS", "220 go"])
        XCTAssertEqual(r.said, ["EHLO [127.0.0.1]\r\n", "STARTTLS\r\n"])
        XCTAssertEqual(r.end, .go)
        // A server, or someone in the middle, that says it cannot: nothing more is said.
        r = talk(.smtp, ["220 hi", "250-x", "250 AUTH PLAIN"])
        XCTAssertEqual(r.said, ["EHLO [127.0.0.1]\r\n"])
        XCTAssertEqual(r.end, .refuse(.noStartTls("x")))
    }

    func testSmtpSendsToEveryoneOrNobody() async throws {
        var s = Script("220 hi\r\n250-x\r\n250-SIZE 1000\r\n250 AUTH PLAIN\r\n235 ok\r\n250 ok\r\n250 ok\r\n250 ok\r\n354 go\r\n250 queued\r\n")
        var c = try await SmtpClient(s.opened, host: "smtp.x")
        try await c.login(user: "ada", password: "pw")
        try await c.send(from: "ada@x.org", to: ["b@y.org", "c@z.org"], message: Array("Subject: x\n\n.hidden\n".utf8))
        XCTAssertTrue(s.said.hasSuffix("MAIL FROM:<ada@x.org> SIZE=20\r\nRCPT TO:<b@y.org>\r\nRCPT TO:<c@z.org>\r\nDATA\r\nSubject: x\r\n\r\n..hidden\r\n.\r\n"), s.said)

        s = Script("220 hi\r\n250 x\r\n250 ok\r\n250 ok\r\n550 no such person\r\n250 reset\r\n")
        c = try await SmtpClient(s.opened, host: "smtp.x")
        await XCTAssertThrows(try await c.send(from: "ada@x.org", to: ["b@y.org", "nobody@z.org"], message: Array("x\n".utf8))) { $0 == .smtp(code: 550, text: "nobody@z.org was refused: no such person") }
        XCTAssertFalse(s.said.contains("DATA"))
    }

    func testAConnectionLostAfterTheMessageWentIsNotTriedAgain() async throws {
        let c = try await SmtpClient(Script("220 hi\r\n250 x\r\n250 ok\r\n250 ok\r\n354 go\r\n").opened, host: "smtp.x")
        await XCTAssertThrows(try await c.send(from: "ada@x.org", to: ["b@y.org"], message: Array("x\n".utf8))) { $0 == .maybeSent && $0?.isTemporary == false }
    }

    func testSmtpRefusesAnAddressThatWouldStartAnotherCommandAndAMessageTooBig() async throws {
        let s = Script("220 hi\r\n250-x\r\n250 SIZE 5\r\n")
        let c = try await SmtpClient(s.opened, host: "smtp.x")
        await XCTAssertThrows(try await c.send(from: "a@x", to: ["b@y>\r\nRCPT TO:<z@z"], message: [120])) { if case .input = $0 { return true } else { return false } }
        await XCTAssertThrows(try await c.send(from: "a@x", to: ["b@y"], message: Array("0123456789".utf8))) { if case .smtp(552, _) = $0 { return true } else { return false } }
        XCTAssertEqual(s.said, "EHLO [127.0.0.1]\r\n")
    }
}
