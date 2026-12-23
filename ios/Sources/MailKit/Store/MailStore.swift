import Foundation

public struct Account: Equatable, Identifiable, Sendable {
    public var id: String
    public var email: String
    public var name: String
    public var provider: String
    public var label: String
    public var username: String
    public var imap: Endpoint
    public var smtp: Endpoint?
    public var lastSync: Date?
    public var error: String?
}

public struct Mailbox: Equatable, Identifiable, Sendable, Hashable {
    public var id: Int64
    public var account: String
    var raw: String
    public var name: String
    /// "inbox", "sent", "drafts", "archive", "all", "junk", "trash", "flagged", "important" or "".
    public var role: String
    var uidValidity: Int64
    /// Every message from this UID up is known here; older ones only if they were searched for.
    var floor: Int64
    public var complete: Bool
    public var opened: Bool { floor > 0 }
}

/// A file attached to a message, or a picture inside it (`cid`).
public struct Part: Equatable, Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var mime: String
    public var size: Int64
    var encoding: String
    var cid: String?
}

public struct People: Equatable, Codable, Sendable {
    struct One: Equatable, Codable, Sendable { var a: String; var n: String? }
    var t: [One] = [], c: [One] = [], r: [One] = []
    private static func open(_ l: [One]) -> [EmailAddress] { l.map { EmailAddress(address: $0.a, name: $0.n) } }
    private static func close(_ l: [EmailAddress]) -> [One] { l.map { One(a: $0.address, n: $0.name) } }
    public var to: [EmailAddress] { Self.open(t) }
    public var cc: [EmailAddress] { Self.open(c) }
    public var replyTo: [EmailAddress] { Self.open(r) }
    init(to: [EmailAddress] = [], cc: [EmailAddress] = [], replyTo: [EmailAddress] = []) { t = Self.close(to); c = Self.close(cc); r = Self.close(replyTo) }
}

public struct Message: Equatable, Identifiable, Sendable {
    public var id: Int64
    public var account: String
    var mailbox: Int64
    var uid: Int64
    var movedTo: Int64?
    public var flags: MailFlags
    public var date: Date
    public var subject: String
    public var from: EmailAddress?
    public var people: People
    var messageId: String?
    var references: [String]
    var parts: [Part]
    public var hasBody: Bool
    public var preview: String
    public var text: String?
    var html: String?

    /// The folder it is in as far as the person is concerned.
    public var here: Int64 { movedTo ?? mailbox }
    public var seen: Bool { flags.contains(.seen) }
    public var starred: Bool { flags.contains(.flagged) }
    public var who: String { from?.displayName() ?? "(no sender)" }
    public var files: [Part] { parts.filter { $0.cid == nil } }
}

struct Op {
    var id: Int64
    var message: Int64
    var uid: Int64
    var mailbox: Int64
    var kind: String
    var add: MailFlags
    var remove: MailFlags
    var dest: Int64?
    var destRole: String?
    var attempts: Int64
    func isSame(as o: Op) -> Bool { mailbox == o.mailbox && kind == o.kind && add == o.add && remove == o.remove && dest == o.dest && destRole == o.destRole }
}

/// A draft, or a message on its way.
public struct Letter: Equatable, Identifiable, Sendable {
    public enum State: String, Sendable { case draft, queued, sending, failed }
    public enum Kind: String, Sendable { case new, reply, replyAll, forward }
    public var id: Int64 = 0
    public var account: String
    public var state: State = .draft
    public var kind: Kind = .new
    public var to = "", cc = "", bcc = "", subject = "", text = ""
    var inReplyTo: String?
    var references: [String] = []
    public var source: Int64?
    var due = Date(timeIntervalSince1970: 0)
    var attempts: Int64 = 0
    public var error: String?
    public var updated = Date()
}

/// What a list shows: which accounts, which folder, which words.
public struct Filter: Equatable, Sendable {
    /// Nil means every account.
    public var account: String?
    public var mailbox: Int64?
    /// Used when there is no `mailbox`: "inbox" in every account asked for.
    public var role: String?
    public var query: String
    public init(account: String? = nil, mailbox: Int64? = nil, role: String? = nil, query: String = "") {
        self.account = account
        self.mailbox = mailbox
        self.role = role
        self.query = query
    }

    /// Words, and "words in quotes" as one.
    static func terms(_ q: String) -> [String] {
        var out = [""]
        var quoted = false
        for c in q {
            if c == "\"" || c == "\u{201c}" || c == "\u{201d}" { quoted.toggle() } else if c.isWhitespace, !quoted { out.append("") } else { out[out.count - 1].append(c) }
        }
        return out.filter { !$0.allSatisfy(\.isWhitespace) }
    }

    fileprivate func sql() -> (String, [Database.Value]) {
        let here = MailStore.here
        var w = ["m.flags & \(MailFlags.deleted.rawValue) = 0"]
        var a: [Database.Value] = []
        if let account {
            w.append("m.account = ?")
            a.append(.text(account))
        }
        if let mailbox {
            w.append("\(here) = ?")
            a.append(.int(mailbox))
        } else if let role {
            w.append("\(here) IN (SELECT id FROM mailbox WHERE role = ?)")
            a.append(.text(role))
        } else {
            // A search looks everywhere but in what was thrown away.
            w.append("\(here) IN (SELECT id FROM mailbox WHERE role NOT IN ('trash', 'junk'))")
        }
        for term in Self.terms(query).map({ $0.lowercased() }) {
            func field(_ name: String) -> String? { term.hasPrefix(name) && term.count > name.count ? String(term.dropFirst(name.count)) : nil }
            switch term {
            case "is:unread": w.append("m.flags & 1 = 0")
            case "is:read": w.append("m.flags & 1 != 0")
            case "is:starred": w.append("m.flags & 2 != 0")
            case "has:attachment": w.append("m.files > 0")
            default:
                // The l_ columns are in lower case already: SQLite's own LOWER knows only the English letters.
                let columns: [String], v: String
                if let f = field("from:") { (columns, v) = (["l_from"], f) } else if let f = field("subject:") { (columns, v) = (["l_subject"], f) } else if let f = field("to:") { (columns, v) = (["l_to"], f) } else { (columns, v) = (["l_subject", "l_from", "l_to", "l_text"], term) }
                let like = "%" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
                w.append("(" + columns.map { "m.\($0) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")")
                a += columns.map { _ in .text(like) }
            }
        }
        return (w.joined(separator: " AND "), a)
    }
}

/// What is kept between runs: accounts (never their passwords), folders, messages, the changes still to be made on
/// the server, and what is waiting to be sent.
final class MailStore: @unchecked Sendable {
    let db: Database

    private static let schema = """
    CREATE TABLE account(id TEXT PRIMARY KEY, email TEXT NOT NULL, name TEXT NOT NULL, provider TEXT NOT NULL, label TEXT NOT NULL,
      imap_host TEXT NOT NULL, imap_port INTEGER NOT NULL, imap_security TEXT NOT NULL, username TEXT NOT NULL,
      smtp_host TEXT, smtp_port INTEGER, smtp_security TEXT, last_sync INTEGER NOT NULL DEFAULT 0, error TEXT, added INTEGER NOT NULL);
    CREATE TABLE mailbox(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE, raw TEXT NOT NULL, name TEXT NOT NULL,
      role TEXT NOT NULL, uid_validity INTEGER NOT NULL DEFAULT 0, floor INTEGER NOT NULL DEFAULT 0, complete INTEGER NOT NULL DEFAULT 0, UNIQUE(account, raw));
    CREATE TABLE message(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
      mailbox INTEGER NOT NULL REFERENCES mailbox(id) ON DELETE CASCADE, uid INTEGER NOT NULL, moved_to INTEGER, flags INTEGER NOT NULL, date INTEGER NOT NULL,
      subject TEXT NOT NULL, from_name TEXT, from_address TEXT, people TEXT NOT NULL, message_id TEXT, refs TEXT NOT NULL, parts TEXT NOT NULL, files INTEGER NOT NULL,
      has_body INTEGER NOT NULL DEFAULT 0, text TEXT, html TEXT, preview TEXT NOT NULL DEFAULT '',
      l_subject TEXT NOT NULL, l_from TEXT NOT NULL, l_to TEXT NOT NULL, l_text TEXT NOT NULL DEFAULT '', UNIQUE(mailbox, uid));
    CREATE INDEX message_by_date ON message(mailbox, date);
    CREATE INDEX message_moved ON message(moved_to) WHERE moved_to IS NOT NULL;
    CREATE TABLE picture(message INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE, cid TEXT NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY(message, cid));
    CREATE TABLE op(id INTEGER PRIMARY KEY, token INTEGER NOT NULL, account TEXT NOT NULL, message INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE,
      kind TEXT NOT NULL, add_flags INTEGER NOT NULL DEFAULT 0, remove_flags INTEGER NOT NULL DEFAULT 0, dest INTEGER, dest_role TEXT, origin INTEGER,
      due INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, done INTEGER NOT NULL DEFAULT 0);
    CREATE INDEX op_message ON op(message) WHERE done = 0;
    CREATE TABLE outgoing(id INTEGER PRIMARY KEY, account TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE, state TEXT NOT NULL, kind TEXT NOT NULL, to_ TEXT NOT NULL,
      cc TEXT NOT NULL, bcc TEXT NOT NULL, subject TEXT NOT NULL, text TEXT NOT NULL, in_reply_to TEXT, refs TEXT NOT NULL, source INTEGER,
      due INTEGER NOT NULL DEFAULT 0, attempts INTEGER NOT NULL DEFAULT 0, error TEXT, updated INTEGER NOT NULL);
    CREATE TABLE attachment(id INTEGER PRIMARY KEY, outgoing INTEGER NOT NULL REFERENCES outgoing(id) ON DELETE CASCADE, name TEXT NOT NULL, mime TEXT NOT NULL, bytes BLOB NOT NULL);
    """
    /// Where a message is as far as the person is concerned: a move shows at once, before the server knows.
    static let here = "COALESCE(m.moved_to, m.mailbox)"

    init(_ path: String) throws {
        db = try Database(path)
        if try db.rows("PRAGMA user_version").first?[0].int == 0 {
            try db.together {
                try db.batch(Self.schema)
                try db.batch("PRAGMA user_version = 1")
            }
        }
        // The app was closed in the middle of a send: whether it went cannot be known from here.
        try db.run("UPDATE outgoing SET state = 'failed', error = ? WHERE state = 'sending'", [.text("The app closed while this was being sent. It may have gone: look in Sent before you send it again.")])
    }

    static func time(_ d: Date) -> Database.Value { .int(Int64(d.timeIntervalSince1970)) }
    private static func date(_ v: Database.Value) -> Date { Date(timeIntervalSince1970: Double(v.int)) }

    // MARK: accounts

    private static let accountColumns = "SELECT id, email, name, provider, label, username, imap_host, imap_port, imap_security, smtp_host, smtp_port, smtp_security, last_sync, error FROM account"
    private static func endpoint(_ r: [Database.Value], _ i: Int) -> Endpoint? {
        guard let host = r[i].optText, let s = Security(rawValue: r[i + 2].text) else { return nil }
        return Endpoint(host: host, port: Int(r[i + 1].int), security: s)
    }
    private static func readAccount(_ r: [Database.Value]) -> Account? {
        guard let imap = endpoint(r, 6) else { return nil }
        return Account(id: r[0].text, email: r[1].text, name: r[2].text, provider: r[3].text, label: r[4].text, username: r[5].text, imap: imap, smtp: endpoint(r, 9), lastSync: r[12].int > 0 ? date(r[12]) : nil, error: r[13].optText)
    }
    func accounts() throws -> [Account] { try db.rows(Self.accountColumns + " ORDER BY added").compactMap(Self.readAccount) }
    func account(_ id: String) throws -> Account? { try db.rows(Self.accountColumns + " WHERE id = ?", [.text(id)]).first.flatMap(Self.readAccount) }
    func save(_ a: Account) throws {
        try db.run("""
        INSERT INTO account(id, email, name, provider, label, username, imap_host, imap_port, imap_security, smtp_host, smtp_port, smtp_security, added) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET name = excluded.name, provider = excluded.provider, label = excluded.label, username = excluded.username, imap_host = excluded.imap_host,
          imap_port = excluded.imap_port, imap_security = excluded.imap_security, smtp_host = excluded.smtp_host, smtp_port = excluded.smtp_port, smtp_security = excluded.smtp_security, error = NULL
        """, [.text(a.id), .text(a.email), .text(a.name), .text(a.provider), .text(a.label), .text(a.username), .text(a.imap.host), .whole(a.imap.port), .text(a.imap.security.rawValue),
              .words(a.smtp?.host), .whole(a.smtp?.port), .words(a.smtp?.security.rawValue), Self.time(Date())])
    }
    func removeAccount(_ id: String) throws {
        try db.run("DELETE FROM account WHERE id = ?", [.text(id)])
        // What was deleted must not live on in the journal or in the file's free pages.
        try db.batch("PRAGMA wal_checkpoint(TRUNCATE)")
    }
    func noteSync(_ id: String, error: String?) throws {
        if let error { try db.run("UPDATE account SET error = ? WHERE id = ?", [.text(error), .text(id)]) } else { try db.run("UPDATE account SET last_sync = ?, error = NULL WHERE id = ?", [Self.time(Date()), .text(id)]) }
    }

    // MARK: folders

    private static let mailboxColumns = "SELECT id, account, raw, name, role, uid_validity, floor, complete FROM mailbox"
    private static func readMailbox(_ r: [Database.Value]) -> Mailbox { Mailbox(id: r[0].int, account: r[1].text, raw: r[2].text, name: r[3].text, role: r[4].text, uidValidity: r[5].int, floor: r[6].int, complete: r[7].int != 0) }
    func mailboxes(_ account: String) throws -> [Mailbox] {
        try db.rows(Self.mailboxColumns + " WHERE account = ? ORDER BY CASE role WHEN 'inbox' THEN 0 WHEN 'flagged' THEN 1 WHEN 'drafts' THEN 3 WHEN 'sent' THEN 4 WHEN 'archive' THEN 5 WHEN 'all' THEN 6 WHEN 'junk' THEN 7 WHEN 'trash' THEN 8 ELSE 100 END, name COLLATE NOCASE", [.text(account)]).map(Self.readMailbox)
    }
    func mailbox(_ id: Int64) throws -> Mailbox? { try db.rows(Self.mailboxColumns + " WHERE id = ?", [.int(id)]).first.map(Self.readMailbox) }
    func mailbox(_ account: String, role: String) throws -> Mailbox? { try db.rows(Self.mailboxColumns + " WHERE account = ? AND role = ? ORDER BY id LIMIT 1", [.text(account), .text(role)]).first.map(Self.readMailbox) }
    /// Where "archive" puts things: the server's archive folder, or on Gmail everything that isn't in the inbox.
    func archive(_ account: String) throws -> Mailbox? { try mailbox(account, role: "archive") ?? mailbox(account, role: "all") }
    /// Every folder there is now; the others are forgotten.
    func save(folders: [(raw: String, name: String, role: String)], of account: String) throws {
        try db.together {
            for f in folders { try db.run("INSERT INTO mailbox(account, raw, name, role) VALUES(?,?,?,?) ON CONFLICT(account, raw) DO UPDATE SET name = excluded.name, role = excluded.role", [.text(account), .text(f.raw), .text(f.name), .text(f.role)]) }
            for m in try mailboxes(account) where !folders.contains(where: { $0.raw == m.raw }) { try db.run("DELETE FROM mailbox WHERE id = ?", [.int(m.id)]) }
        }
    }
    func setWindow(_ mailbox: Int64, uidValidity: Int64, floor: Int64, complete: Bool) throws {
        try db.run("UPDATE mailbox SET uid_validity = ?, floor = ?, complete = ? WHERE id = ?", [.int(uidValidity), .int(floor), .flag(complete), .int(mailbox)])
    }
    /// The server renumbered this folder: nothing known about it can be matched to it any more.
    func forgetMessages(_ mailbox: Int64) throws {
        try db.run("DELETE FROM message WHERE mailbox = ?", [.int(mailbox)])
        try setWindow(mailbox, uidValidity: 0, floor: 0, complete: false)
    }

    // MARK: messages

    struct Known { let uid: Int64, id: Int64, flags: MailFlags, changing: Bool }
    func known(_ mailbox: Int64) throws -> [Known] {
        try db.rows("SELECT uid, id, flags, EXISTS(SELECT 1 FROM op WHERE op.message = message.id AND done = 0 AND kind = 'flags') FROM message WHERE mailbox = ?", [.int(mailbox)])
            .map { Known(uid: $0[0].int, id: $0[1].int, flags: MailFlags(rawValue: $0[2].int), changing: $0[3].int != 0) }
    }

    private static func lower(_ people: [EmailAddress]) -> Database.Value { .text(people.map { "\($0.name ?? "") \($0.address)" }.joined(separator: ", ").lowercased()) }
    private static func json<T: Encodable>(_ v: T) -> Database.Value { .text((try? JSONEncoder().encode(v)).map { String(decoding: $0, as: UTF8.self) } ?? "") }
    private static func from<T: Decodable>(_ v: Database.Value, _ or: T) -> T { (try? JSONDecoder().decode(T.self, from: Data(v.text.utf8))) ?? or }

    /// Adds a message; nil when it is already here.
    func insert(_ f: Fetched, account: String, mailbox: Int64) throws -> Int64? {
        let e = f.envelope ?? Envelope()
        let from = e.from.first ?? e.sender.first
        let files = (f.structure?.attachments ?? []).map { Part(id: $0.id, name: $0.fileName ?? ($0.mime == "message/rfc822" ? "message.eml" : "attachment"), mime: $0.mime, size: $0.decodedSize, encoding: $0.encoding, cid: nil) }
        let pictures = (f.structure?.inlineImages ?? []).map { Part(id: $0.id, name: $0.fileName ?? "", mime: $0.mime, size: $0.decodedSize, encoding: $0.encoding, cid: $0.contentId) }
        let refs = f.references.isEmpty ? [e.inReplyTo].compactMap { $0 } : f.references
        let added = try db.run("""
        INSERT OR IGNORE INTO message(account, mailbox, uid, flags, date, subject, from_name, from_address, people, message_id, refs, parts, files, l_subject, l_from, l_to) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [.text(account), .int(mailbox), .int(f.uid), .int(f.flags?.rawValue ?? 0), Self.time(f.received ?? e.date ?? Date(timeIntervalSince1970: 0)), .text(e.subject), .words(from?.name), .words(from?.address),
              Self.json(People(to: e.to, cc: e.cc, replyTo: e.replyTo)), .words(e.messageId), .text(refs.joined(separator: " ")), Self.json(files + pictures), .whole(files.count),
              .text(e.subject.lowercased()), Self.lower([from].compactMap { $0 }), Self.lower(e.to + e.cc)])
        guard added > 0 else { return nil }
        return try db.rows("SELECT id FROM message WHERE mailbox = ? AND uid = ?", [.int(mailbox), .int(f.uid)]).first?[0].int
    }

    func saveBody(_ id: Int64, text: String, html: String?) throws {
        // Enough of a very long message; the rest can be searched for on the server.
        try db.run("UPDATE message SET has_body = 1, text = ?, html = ?, preview = ?, l_text = ? WHERE id = ?", [.text(text), .words(html), .text(Html.preview(text)), .text(String(text.prefix(100_000)).lowercased()), .int(id)])
    }
    func savePicture(_ message: Int64, cid: String, mime: String, bytes: Data) throws {
        try db.run("INSERT OR REPLACE INTO picture(message, cid, mime, bytes) VALUES(?,?,?,?)", [.int(message), .text(cid), .text(mime), .blob(bytes)])
    }
    func pictures(_ message: Int64) throws -> [String: (mime: String, bytes: Data)] {
        var out: [String: (mime: String, bytes: Data)] = [:]
        for r in try db.rows("SELECT cid, mime, bytes FROM picture WHERE message = ?", [.int(message)]) { out[r[0].text] = (r[1].text, r[2].data) }
        return out
    }

    private static let messageColumns = "SELECT m.id, m.account, m.mailbox, m.uid, m.moved_to, m.flags, m.date, m.subject, m.from_name, m.from_address, m.people, m.message_id, m.refs, m.parts, m.has_body, m.preview"
    private static func readMessage(_ r: [Database.Value]) -> Message {
        Message(id: r[0].int, account: r[1].text, mailbox: r[2].int, uid: r[3].int, movedTo: r[4].optInt, flags: MailFlags(rawValue: r[5].int), date: date(r[6]), subject: r[7].text,
                from: r[9].optText.map { EmailAddress(address: $0, name: r[8].optText) }, people: from(r[10], People()), messageId: r[11].optText, references: r[12].text.split(separator: " ").map(String.init),
                parts: from(r[13], []), hasBody: r[14].int != 0, preview: r[15].text, text: r.count > 16 ? r[16].optText : nil, html: r.count > 17 ? r[17].optText : nil)
    }
    func message(_ id: Int64) throws -> Message? { try db.rows(Self.messageColumns + ", m.text, m.html FROM message m WHERE m.id = ?", [.int(id)]).first.map(Self.readMessage) }
    func list(_ f: Filter, limit: Int, offset: Int = 0) throws -> [Message] {
        let (w, a) = f.sql()
        return try db.rows(Self.messageColumns + " FROM message m WHERE \(w) ORDER BY m.date DESC, m.id DESC LIMIT ? OFFSET ?", a + [.whole(limit), .whole(offset)]).map(Self.readMessage)
    }
    func count(_ f: Filter) throws -> (total: Int, unread: Int) {
        let (w, a) = f.sql()
        let r = try db.rows("SELECT COUNT(*), COALESCE(SUM(m.flags & 1 = 0), 0) FROM message m WHERE \(w)", a)[0]
        return (Int(r[0].int), Int(r[1].int))
    }
    func setFlags(_ id: Int64, _ flags: MailFlags) throws { try db.run("UPDATE message SET flags = ? WHERE id = ?", [.int(flags.rawValue), .int(id)]) }
    func setMoved(_ id: Int64, _ to: Int64?) throws { try db.run("UPDATE message SET moved_to = ? WHERE id = ?", [.ref(to), .int(id)]) }
    /// The server has moved it and said where to. If it is on its way somewhere else already, that still shows.
    func arrived(_ id: Int64, mailbox: Int64, uid: Int64) throws {
        try db.run("DELETE FROM message WHERE mailbox = ? AND uid = ? AND id != ?", [.int(mailbox), .int(uid), .int(id)])
        try db.run("UPDATE message SET mailbox = ?, uid = ?, moved_to = CASE WHEN EXISTS(SELECT 1 FROM op WHERE op.message = message.id AND done = 0 AND kind != 'flags') THEN moved_to END WHERE id = ?", [.int(mailbox), .int(uid), .int(id)])
    }
    func delete(_ id: Int64) throws { try db.run("DELETE FROM message WHERE id = ?", [.int(id)]) }

    // MARK: changes to make on the server

    func queue(_ token: Int64, _ m: Message, _ kind: String, add: MailFlags = [], remove: MailFlags = [], dest: Int64? = nil, destRole: String? = nil, due: Date) throws {
        try db.run("INSERT INTO op(token, account, message, kind, add_flags, remove_flags, dest, dest_role, origin, due) VALUES(?,?,?,?,?,?,?,?,?,?)",
                   [.int(token), .text(m.account), .int(m.id), .text(kind), .int(add.rawValue), .int(remove.rawValue), .ref(dest), .words(destRole), .int(m.here), Self.time(due)])
    }
    func nextToken() throws -> Int64 { try db.rows("SELECT COALESCE(MAX(token), 0) + 1 FROM op")[0][0].int }
    private static let opColumns = "SELECT op.id, op.message, m.uid, m.mailbox, op.kind, op.add_flags, op.remove_flags, op.dest, op.dest_role, op.attempts, op.done, op.origin FROM op JOIN message m ON m.id = op.message"
    private static func readOp(_ r: [Database.Value]) -> Op { Op(id: r[0].int, message: r[1].int, uid: r[2].int, mailbox: r[3].int, kind: r[4].text, add: .init(rawValue: r[5].int), remove: .init(rawValue: r[6].int), dest: r[7].optInt, destRole: r[8].optText, attempts: r[9].int) }
    func dueOps(_ account: String) throws -> [Op] { try db.rows(Self.opColumns + " WHERE op.account = ? AND op.done = 0 AND op.due <= ? ORDER BY op.id", [.text(account), Self.time(Date())]).map(Self.readOp) }
    /// Each change of an action, whether the server has it already, and where the message was.
    func ops(of token: Int64) throws -> [(op: Op, done: Bool, origin: Int64)] { try db.rows(Self.opColumns + " WHERE op.token = ? ORDER BY op.id", [.int(token)]).map { (Self.readOp($0), $0[10].int != 0, $0[11].int) } }
    func finish(op: Int64) throws { try db.run("UPDATE op SET done = 1 WHERE id = ?", [.int(op)]) }
    func drop(op: Int64) throws { try db.run("DELETE FROM op WHERE id = ?", [.int(op)]) }
    func delay(op: Int64, until: Date) throws { try db.run("UPDATE op SET attempts = attempts + 1, due = ? WHERE id = ?", [Self.time(until), .int(op)]) }
    func forgetOldOps() throws { try db.run("DELETE FROM op WHERE done = 1 AND due < ?", [Self.time(Date(timeIntervalSinceNow: -3600))]) }
    /// Accounts with something to do now, and when the next thing after that is due.
    func work() throws -> (accounts: [String], next: Date?) {
        let all = "SELECT account, due FROM op WHERE done = 0 UNION ALL SELECT account, due FROM outgoing WHERE state = 'queued'"
        let now = Self.time(Date())
        let due = try db.rows("SELECT DISTINCT account FROM (\(all)) WHERE due <= ?", [now]).map { $0[0].text }
        let next = try db.rows("SELECT MIN(due) FROM (\(all)) WHERE due > ?", [now]).first?[0].optInt
        return (due, next.map { Date(timeIntervalSince1970: Double($0)) })
    }

    // MARK: drafts and what is waiting to go

    private static let letterColumns = "SELECT id, account, state, kind, to_, cc, bcc, subject, text, in_reply_to, refs, source, due, attempts, error, updated FROM outgoing"
    private static func readLetter(_ r: [Database.Value]) -> Letter {
        Letter(id: r[0].int, account: r[1].text, state: .init(rawValue: r[2].text) ?? .draft, kind: .init(rawValue: r[3].text) ?? .new, to: r[4].text, cc: r[5].text, bcc: r[6].text, subject: r[7].text, text: r[8].text,
               inReplyTo: r[9].optText, references: r[10].text.split(separator: " ").map(String.init), source: r[11].optInt, due: date(r[12]), attempts: r[13].int, error: r[14].optText, updated: date(r[15]))
    }
    @discardableResult
    func save(_ l: Letter) throws -> Int64 {
        let v: [Database.Value] = [.text(l.account), .text(l.state.rawValue), .text(l.kind.rawValue), .text(l.to), .text(l.cc), .text(l.bcc), .text(l.subject), .text(l.text), .words(l.inReplyTo), .text(l.references.joined(separator: " ")),
                                   .ref(l.source), Self.time(l.due), .int(l.attempts), .words(l.error), Self.time(l.updated)]
        if l.id == 0 { return try db.insert("INSERT INTO outgoing(account, state, kind, to_, cc, bcc, subject, text, in_reply_to, refs, source, due, attempts, error, updated) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", v) }
        try db.run("UPDATE outgoing SET account=?, state=?, kind=?, to_=?, cc=?, bcc=?, subject=?, text=?, in_reply_to=?, refs=?, source=?, due=?, attempts=?, error=?, updated=? WHERE id=?", v + [.int(l.id)])
        return l.id
    }
    func letter(_ id: Int64) throws -> Letter? { try db.rows(Self.letterColumns + " WHERE id = ?", [.int(id)]).first.map(Self.readLetter) }
    func letters() throws -> [Letter] { try db.rows(Self.letterColumns + " ORDER BY updated DESC").map(Self.readLetter) }
    func dueLetters(_ account: String) throws -> [Letter] { try db.rows(Self.letterColumns + " WHERE account = ? AND state = 'queued' AND due <= ? ORDER BY due", [.text(account), Self.time(Date())]).map(Self.readLetter) }
    /// Claims a queued message for sending; false if it was taken back in the meantime.
    func claim(_ id: Int64) throws -> Bool { try db.run("UPDATE outgoing SET state = 'sending' WHERE id = ? AND state = 'queued'", [.int(id)]) == 1 }
    func deleteLetter(_ id: Int64) throws { try db.run("DELETE FROM outgoing WHERE id = ?", [.int(id)]) }
    @discardableResult
    func attach(_ f: OutgoingFile, to letter: Int64) throws -> Int64 { try db.insert("INSERT INTO attachment(outgoing, name, mime, bytes) VALUES(?,?,?,?)", [.int(letter), .text(f.name), .text(f.mime), .blob(f.bytes)]) }
    func detach(_ id: Int64) throws { try db.run("DELETE FROM attachment WHERE id = ?", [.int(id)]) }
    func attached(_ letter: Int64) throws -> [AttachedFile] { try db.rows("SELECT id, name, mime, LENGTH(bytes) FROM attachment WHERE outgoing = ? ORDER BY id", [.int(letter)]).map { AttachedFile(id: $0[0].int, name: $0[1].text, mime: $0[2].text, size: $0[3].int) } }
    func attachedBytes(_ id: Int64) throws -> Data { try db.rows("SELECT bytes FROM attachment WHERE id = ?", [.int(id)]).first?[0].data ?? Data() }
}

public struct AttachedFile: Equatable, Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let mime: String
    public let size: Int64
}
