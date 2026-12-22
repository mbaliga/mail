import XCTest
@testable import MailKit

/// The whole engine against a real Dovecot and SMTP server instead of our own idea of one. Runs when MAIL_DOVECOT
/// names the directory `scripts/dovecot-test-server.sh start` was given; CI fails if it did not run. On macOS it
/// goes over TLS with the app's own connector, on Linux (no Network.framework) over the server's plain ports.
final class RealServerTests: XCTestCase {
    private let me = "ada@example.test"
    private let password = "correct horse"

    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MAIL_DOVECOT"] == nil, "MAIL_DOVECOT is not set: nothing was tested")
    }

    private var connector: Connector {
        #if canImport(Network)
        return AppleConnector()
        #else
        return PlainConnector()
        #endif
    }
    private func at(_ port: Int, _ s: Security) -> Endpoint { Endpoint(host: "localhost", port: port, security: s) }
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("ygm-\(UUID().uuidString).db") }
    private func new(_ imap: Endpoint, _ smtp: Endpoint, _ password: String? = nil) -> NewAccount {
        NewAccount(email: me, name: "Ada", provider: "custom", username: me, password: password ?? self.password, imap: imap, smtp: smtp)
    }
    private func phone(_ secrets: SecretStore = MemorySecrets(), at url: URL? = nil) throws -> MailEngine {
        let e = try MailEngine(path: (url ?? file()).path, secrets: secrets, connector: connector)
        e.sentCopyWait = 0
        return e
    }
    private func signedIn(_ secrets: SecretStore = MemorySecrets(), at url: URL? = nil) async throws -> (MailEngine, String) {
        let e = try phone(secrets, at: url)
        return (e, try await e.signIn(new(at(10993, .sslTls), at(10587, .startTls))).id)
    }
    private func find(_ e: MailEngine, _ role: String?, _ subject: String) throws -> [Message] { try e.list(Filter(role: role, query: "subject:\"\(subject)\""), limit: 100) }
    private func unique(_ s: String) -> String { "\(s) \(Outgoing.randomHex(5))" }
    /// Makes everything queued due now, as if the undo time had passed.
    private func hurry(_ e: MailEngine) throws {
        try e.store.db.run("UPDATE op SET due = 0")
        try e.store.db.run("UPDATE outgoing SET due = 0")
    }
    private func flush(_ e: MailEngine) async throws { if let w = try await e.flush().wrong { throw w } }

    #if canImport(Network)
    func testSignsInOverTlsAndStartTlsAndAWrongPasswordIsSaidToBeOne() async throws {
        let e = try phone()
        _ = try await e.signIn(new(at(10993, .sslTls), at(10587, .startTls)))
        _ = try await e.signIn(new(at(10143, .startTls), at(10465, .sslTls)))
        // The same address signed in again is the same account.
        XCTAssertEqual(try e.accounts().count, 1)
        await XCTAssertThrows(try await e.signIn(self.new(self.at(10993, .sslTls), self.at(10587, .startTls), "wrong"))) { if case .auth = $0 { return true } else { return false } }
        // No server there, and a server that speaks TLS where the talk before STARTTLS was expected.
        await XCTAssertThrows(try await e.signIn(self.new(self.at(10999, .sslTls), self.at(10587, .startTls)))) { if case .unreachable = $0 { return true } else { return false } }
    }

    func testTheRightCertificateForTheWrongNameIsRefused() async throws {
        for (port, s) in [(10993, Security.sslTls), (10143, .startTls)] {
            await XCTAssertThrows(try await ImapClient.connect(self.connector, Endpoint(host: "localhost.localdomain.test.invalid", port: port, security: s))) { $0 != nil }
            await XCTAssertThrows(try await ImapClient.connect(self.connector, Endpoint(host: "127.0.0.2", port: port, security: s))) { $0 != nil }
        }
    }
    #endif

    func testSendsReceivesReadsRepliesActsAndTheServerAgrees() async throws {
        let (e, a) = try await signedIn()
        try await e.sync(a)
        let subject = unique("Übergabe"), text = "Grüße aus Köln.\n.a line that starts with a dot\nFrom the start"
        var d = try e.draft(.new, account: a)
        d.to = "Ada <ada@example.test>"
        d.subject = subject
        d.text = text
        d.id = try e.save(d)
        try e.attach(OutgoingFile(name: "zahlen ü.csv", mime: "text/csv", bytes: Data("numbers, 1, 2\n".utf8)), to: d.id)
        try e.send(d, hold: 0)
        try await flush(e)
        XCTAssertTrue(try e.letters().isEmpty)

        var n = try await e.sync(a)
        XCTAssertEqual(n, 1)
        let got = try XCTUnwrap(find(e, "inbox", subject).first)
        XCTAssertTrue(got.hasBody && !got.seen && got.preview.hasPrefix("Grüße aus Köln."), got.preview)
        XCTAssertEqual(got.who, "Ada")
        XCTAssertEqual(try e.show(got.id, pictures: false).text.trimmingCharacters(in: .whitespacesAndNewlines), text)
        XCTAssertEqual(got.files.map(\.name), ["zahlen ü.csv"])
        let f = try await e.attachment(got.id, got.files[0].id)
        XCTAssertEqual(f.bytes, Data("numbers, 1, 2\n".utf8))

        // A copy is in Sent, once.
        let sent = try XCTUnwrap(e.store.mailbox(a, role: "sent")).id
        try await e.sync(a, also: sent)
        XCTAssertEqual(try find(e, "sent", subject).count, 1)

        // Reply, and the message it answers is marked.
        var r = try e.draft(.reply, of: got.id)
        XCTAssertEqual(r.subject, "Re: \(subject)")
        r.text = "Danke!" + r.text
        r.to = me
        try e.send(r, hold: 0)
        try await flush(e)
        try await e.sync(a)
        let reply = try XCTUnwrap(find(e, "inbox", "Re: \(subject)").first)
        XCTAssertEqual(reply.references, [try XCTUnwrap(got.messageId)])
        XCTAssertEqual(reply.preview, "Danke!")

        // Forward it with its file.
        var w = try e.draft(.forward, of: got.id)
        w.to = me
        w.id = try e.save(w)
        let missing = try await e.carryAttachments(from: got.id, to: w.id)
        XCTAssertEqual(missing, 0)
        try e.send(w, hold: 0)
        try await flush(e)
        try await e.sync(a)
        XCTAssertEqual(try find(e, "inbox", "Fwd: \(subject)").first?.files.first?.name, "zahlen ü.csv")

        // Star, mark read and archive; a second phone starting from nothing sees all three.
        for action in [Act.star, .read, .archive] { XCTAssertEqual(try e.act([got.id], action).count, 1) }
        XCTAssertFalse(try find(e, "inbox", subject).contains { $0.id == got.id })
        try hurry(e)
        try await flush(e)
        let (other, b) = try await signedIn()
        let archive = try XCTUnwrap(other.store.mailbox(b, role: "archive")).id
        try await other.sync(b, also: archive)
        let there = try find(other, "archive", subject).filter { $0.subject == subject }
        XCTAssertEqual(there.count, 1)
        XCTAssertEqual(there.first?.flags.intersection([.seen, .flagged, .answered]), [.seen, .flagged, .answered])
        // And this one still has it, under its new number, without asking again.
        let here = try e.message(got.id)
        XCTAssertEqual(here.mailbox, try e.store.mailbox(a, role: "archive")?.id)
        XCTAssertEqual(here.uid, there.first?.uid)
        XCTAssertNil(here.movedTo)
        n = try await e.sync(a)
        XCTAssertEqual(n, 0)
    }

    func testUndoBeforeAndAfterTheServerHasHeard() async throws {
        let (e, a) = try await signedIn()
        let subject = unique("undo")
        var d = try e.draft(.new, account: a)
        d.to = me
        d.subject = subject
        try e.send(d, hold: 0)
        try await flush(e)
        try await e.sync(a)
        let id = try XCTUnwrap(find(e, "inbox", subject).first).id

        // Before: a sync in the meantime must not bring the old state back, nor tell the server.
        var t = try e.act([id], .trash)
        XCTAssertEqual(t.label, "Moved to Trash")
        let r = try e.act([id], .star)
        try await e.sync(a)
        XCTAssertTrue(try find(e, "inbox", subject).isEmpty)
        XCTAssertTrue(try e.message(id).starred)
        try e.undo(r.token)
        try e.undo(t.token)
        XCTAssertEqual(try find(e, "inbox", subject).first?.starred, false)

        // After: the opposite is done on the server.
        t = try e.act([id], .archive)
        try hurry(e)
        try await flush(e)
        try e.undo(t.token)
        XCTAssertEqual(try find(e, "inbox", subject).count, 1)
        try await flush(e)
        try await e.sync(a)
        XCTAssertEqual(try find(e, "inbox", subject).map(\.movedTo), [nil])

        // Trash, then delete for good from Trash.
        _ = try e.act([id], .trash)
        try hurry(e)
        try await flush(e)
        XCTAssertEqual(try e.act([id], .trash).label, "Deleted forever")
        try hurry(e)
        try await flush(e)
        let (other, b) = try await signedIn()
        try await other.sync(b, also: try other.store.mailbox(b, role: "trash")?.id)
        XCTAssertTrue(try find(other, "trash", subject).isEmpty && find(other, "inbox", subject).isEmpty)
    }

    func testWhatHappensElsewhereShowsHereAndOlderMailAndSearchReachTheRest() async throws {
        let (e, a) = try await signedIn()
        let gone = unique("gone"), read = unique("read"), word = unique("needle")
        let c = try await ImapClient.connect(connector, at(10993, .sslTls))
        try await c.login(user: me, password: password)
        for (subject, body) in [(word, "<p>An <b>old</b> letter &amp; its text</p>")] + (0..<120).map({ ("filler \($0)", "x") }) + [(gone, "x"), (read, "x")] {
            try await c.append("INBOX", Array("From: Böb <bob@y.org>\r\nTo: \(me)\r\nSubject: \(subject)\r\nMessage-ID: <\(Outgoing.randomHex(6))@y>\r\nDate: Tue, 3 Nov 2026 10:00:00 +0000\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(body)\r\n".utf8))
        }
        try await e.sync(a)
        let inbox = try XCTUnwrap(e.store.mailbox(a, role: "inbox"))
        XCTAssertEqual(try e.store.known(inbox.id).count, 100)
        XCTAssertFalse(inbox.complete)

        // Another app deletes one and marks another unread.
        let g = try XCTUnwrap(find(e, nil, gone).first), r = try XCTUnwrap(find(e, nil, read).first)
        XCTAssertTrue(r.seen)
        _ = try await c.select("INBOX")
        try await c.expunge("\(g.uid)")
        try await c.store("\(r.uid)", add: false, .seen)
        let n = try await e.sync(a)
        XCTAssertEqual(n, 0)
        XCTAssertTrue(try find(e, nil, gone).isEmpty)
        XCTAssertEqual(try find(e, nil, read).first?.seen, false)

        // An old one is found on the server, then "older" reaches it too without a second copy.
        XCTAssertTrue(try find(e, nil, word).isEmpty)
        let found = try await e.searchServer(a, word)
        XCTAssertEqual(found, 1)
        XCTAssertEqual(try find(e, nil, word).map(\.preview), ["An old letter & its text"])
        for _ in 0..<20 where try e.mailbox(inbox.id)?.complete == false { try await e.older(inbox.id) }
        let all = try await c.select("INBOX").exists
        XCTAssertEqual(try Int64(e.store.known(inbox.id).count), all)
        XCTAssertEqual(try find(e, nil, word).count, 1)
        // Leave the shared mailbox small again.
        try await c.expunge(SequenceSet.of(try await c.search(text: "filler")))
        await c.logout()
    }

    func testARestartWithNoNetworkKeepsEverythingAndRemovingTheAccountKeepsNothing() async throws {
        let url = file(), secrets = MemorySecrets(), subject = unique("kept")
        var recalled: Int64 = 0, account = ""
        do {
            let (e, a) = try await signedIn(secrets, at: url)
            account = a
            var d = try e.draft(.new, account: a)
            d.to = me
            d.subject = subject
            d.text = "zebrafish"
            try e.send(d, hold: 0)
            try await flush(e)
            try await e.sync(a)
            d.subject = "not yet"
            d.text = ""
            recalled = try e.send(d, hold: 10)
        }
        struct Nowhere: Connector { func open(_ to: Endpoint, _ proto: MailProtocol) async throws -> Opened { throw MailError.unreachable(host: to.host, port: to.port, why: "flight mode") } }
        let e = try MailEngine(path: url.path, secrets: secrets, connector: Nowhere())
        let m = try XCTUnwrap(find(e, "inbox", subject).first)
        XCTAssertEqual(try e.show(m.id, pictures: false).text.trimmingCharacters(in: .whitespacesAndNewlines), "zebrafish")
        XCTAssertEqual(try e.recall(recalled)?.subject, "not yet")
        await XCTAssertThrows(try await e.sync(account)) { if case .unreachable = $0 { return true } else { return false } }
        XCTAssertNotNil(try e.accounts().first?.error)
        func holds(_ needle: String) throws -> Bool { try ["", "-wal"].contains { (try? Data(contentsOf: URL(fileURLWithPath: url.path + $0)))?.range(of: Data(needle.utf8)) != nil } }
        // The mail file never holds the password.
        XCTAssertFalse(try holds(password))
        XCTAssertTrue(try holds("zebrafish"))
        try await e.removeAccount(account)
        XCTAssertFalse(try holds("zebrafish") || holds(me))
        XCTAssertNil(try secrets.get(account))
    }
}
