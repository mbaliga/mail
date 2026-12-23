import Foundation

/// Where passwords live: the Keychain in the app, memory in tests. Never the database.
public protocol SecretStore: Sendable {
    func get(_ account: String) throws -> String?
    func put(_ account: String, _ password: String) throws
    func remove(_ account: String) throws
}

public struct NewAccount: Sendable {
    public var email: String
    public var name: String
    public var provider: String
    public var username: String
    public var password: String
    public var imap: Endpoint
    public var smtp: Endpoint?
    public init(email: String, name: String, provider: String, username: String, password: String, imap: Endpoint, smtp: Endpoint?) {
        self.email = email
        self.name = name
        self.provider = provider
        self.username = username
        self.password = password
        self.imap = imap
        self.smtp = smtp
    }
}

public enum Act: String, Sendable { case read, unread, star, unstar, archive, trash, inbox }

/// An action that was taken, for "undo".
public struct Done: Equatable, Sendable {
    public let token: Int64
    public let label: String
    public let count: Int
}

/// A message ready to be looked at.
public struct Shown: Sendable {
    public let message: Message
    public let page: String
    public let text: String
    /// Pictures that would have to be loaded from the sender.
    public let blocked: Int
    /// The text, or pictures that came with it, are still on the server.
    public let incomplete: Bool
    public let otp: String?
}

/// One conversation with an account's server at a time, first come first served.
actor Line {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func take() async {
        if !busy { busy = true } else { await withCheckedContinuation { waiting.append($0) } }
    }
    func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}

/// The mail app without its screens: signing in, keeping the phone level with the server, acting on mail with
/// undo, and sending. Everything a person does is applied here at once and made true on the server later.
/// The same design, step for step, as `ubuntu-touch/core/src/engine.rs`.
public final class MailEngine: @unchecked Sendable {
    /// How many messages a folder starts with, and how many more "older" brings.
    public static let window: Int64 = 100
    /// How long an action waits before the server hears of it, so that undo is simply not telling it.
    public static let undoSeconds: TimeInterval = 6
    private static let headers = "UID FLAGS INTERNALDATE ENVELOPE BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (REFERENCES)]"
    /// Text longer than this waits until the message is opened.
    private static let prefetch: Int64 = 256 * 1024
    private static let largestText: Int64 = 8 * 1024 * 1024
    private static let largestPicture: Int64 = 3 * 1024 * 1024

    let store: MailStore
    private let secrets: SecretStore
    private let connector: Connector
    private let lock = NSLock()
    private var lines: [String: Line] = [:]
    /// How long a server is given to file its own copy in Sent before one is put there.
    public var sentCopyWait: TimeInterval = 1.5

    /// `path` is the database file, in the app's own container.
    public init(path: String, secrets: SecretStore, connector: Connector) throws {
        store = try MailStore(path)
        try store.forgetOldOps()
        self.secrets = secrets
        self.connector = connector
    }

    private func line(_ account: String) -> Line {
        lock.withLock {
            if let l = lines[account] { return l }
            let l = Line()
            lines[account] = l
            return l
        }
    }

    private func alone<T>(_ account: String, _ f: () async throws -> T) async throws -> T {
        let line = self.line(account)
        await line.take()
        do {
            let v = try await f()
            await line.release()
            return v
        } catch {
            await line.release()
            throw error
        }
    }

    private func imap(_ a: Account) async throws -> ImapClient {
        guard let password = try secrets.get(a.id) else { throw MailError.noPassword }
        let c = try await ImapClient.connect(connector, a.imap)
        try await c.login(user: a.username, password: password)
        return c
    }

    private func account(_ id: String) throws -> Account {
        guard let a = try store.account(id) else { throw MailError.input("That account is no longer here.") }
        return a
    }

    // MARK: what is here

    public func accounts() throws -> [Account] { try store.accounts() }
    public func mailboxes(_ account: String) throws -> [Mailbox] { try store.mailboxes(account) }
    public func mailbox(_ id: Int64) throws -> Mailbox? { try store.mailbox(id) }
    public func list(_ f: Filter, limit: Int, offset: Int = 0) throws -> [Message] { try store.list(f, limit: limit, offset: offset) }
    public func count(_ f: Filter) throws -> (total: Int, unread: Int) { try store.count(f) }
    public func letters() throws -> [Letter] { try store.letters() }
    public func attached(_ letter: Int64) throws -> [AttachedFile] { try store.attached(letter) }

    // MARK: signing in

    /// Proves the servers and the password, for reading and for sending, before anything is kept.
    public func signIn(_ n: NewAccount) async throws -> Account {
        let imap = try await ImapClient.connect(connector, n.imap)
        try await imap.login(user: n.username, password: n.password)
        let folders = try await self.folders(imap)
        await imap.logout()
        if let e = n.smtp {
            do {
                let s = try await SmtpClient.connect(connector, e)
                try await s.login(user: n.username, password: n.password)
                await s.quit()
            } catch let err as MailError {
                switch err {
                case .auth(let t): throw MailError.sending(host: e.host, serverText: t, why: "it refused the sign-in")
                case .tls, .noStartTls: throw err
                default: throw MailError.sending(host: e.host, serverText: nil, why: err.description)
                }
            }
        }
        let email = n.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let at = EmailAddress(address: email)
        let known = try store.accounts().first { $0.email.lowercased() == at.normalized && $0.imap.host == n.imap.host }
        let name = n.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = Account(id: known?.id ?? Outgoing.randomHex(8), email: email, name: name.isEmpty ? at.localPart : name, provider: n.provider,
                        label: Providers.byId(n.provider)?.name ?? at.domain, username: n.username, imap: n.imap, smtp: n.smtp, lastSync: nil, error: nil)
        try secrets.put(a.id, n.password)
        do {
            try store.save(a)
            try store.save(folders: folders, of: a.id)
        } catch {
            try? secrets.remove(a.id)
            throw error
        }
        return a
    }

    /// Its mail, drafts, unsent messages and password leave the phone; nothing is touched on the server.
    public func removeAccount(_ id: String) async throws {
        try await alone(id) {
            try secrets.remove(id)
            try store.removeAccount(id)
        }
    }

    private func folders(_ c: ImapClient) async throws -> [(raw: String, name: String, role: String)] {
        let list = try await c.list()
        // What the server says a folder is for beats what its name suggests, wherever it comes in the list.
        let said = list.map { Roles.said($0.attributes) }
        var taken = Set(said.filter { !$0.isEmpty })
        var out: [(raw: String, name: String, role: String)] = []
        for (l, said) in zip(list, said) where !l.attributes.contains("\\noselect") && !l.attributes.contains("\\nonexistent") {
            var role = said
            let leaf = l.delimiter.flatMap { d in l.name.split(separator: d, omittingEmptySubsequences: false).last.map(String.init) } ?? l.name
            if l.name.uppercased() == "INBOX" { role = "inbox" } else if role.isEmpty {
                let guess = Roles.guess(leaf)
                if !guess.isEmpty, taken.insert(guess).inserted { role = guess }
            }
            out.append((l.raw, role == "inbox" ? "Inbox" : leaf, role))
        }
        return out
    }

    // MARK: keeping level with the server

    /// Sends what is waiting, then brings the inbox, and the folder being looked at, up to date.
    /// Answers how many messages are new.
    @discardableResult
    public func sync(_ account: String, also: Int64? = nil) async throws -> Int {
        try await alone(account) {
            let a = try self.account(account)
            do {
                let n = try await syncNow(a, also)
                try store.noteSync(account, error: nil)
                return n
            } catch {
                // Being stopped because the app went away is not something wrong with the account.
                if !(error is CancellationError) { try store.noteSync(account, error: (error as? MailError)?.description ?? error.localizedDescription) }
                throw error
            }
        }
    }

    private func syncNow(_ a: Account, _ also: Int64?) async throws -> Int {
        let c = try await imap(a)
        try await flushOps(a, c)
        try store.save(folders: try await folders(c), of: a.id)
        var boxes = [try store.mailbox(a.id, role: "inbox")].compactMap { $0 }
        if let also, let m = try store.mailbox(also), m.account == a.id, !boxes.contains(where: { $0.id == m.id }) { boxes.append(m) }
        var fresh = 0
        for b in boxes { fresh += try await sync(b, c) }
        await c.logout()
        try await sendDue(a)
        return fresh
    }

    private func sync(_ b: Mailbox, _ c: ImapClient) async throws -> Int {
        let sel = try await c.select(b.raw)
        var floor = b.floor
        if b.uidValidity != 0, b.uidValidity != sel.uidValidity {
            try store.forgetMessages(b.id)
            floor = 0
        }
        let known = try store.known(b.id)
        let first = floor == 0
        var complete = b.complete && !first
        var fetched: [Fetched] = []
        if first {
            if sel.exists > 0 { fetched = try await c.fetch("\(max(1, sel.exists - Self.window + 1)):*", Self.headers, byUid: false) }
            complete = sel.exists <= Self.window
            floor = fetched.map(\.uid).min() ?? 1
        } else {
            let from = floor
            let server = Self.flags(try await c.fetch("\(from):*", "UID FLAGS")).filter { $0.key >= from }
            try applyServerFlags(known.filter { $0.uid >= from }, server)
            let have = Set(known.map(\.uid))
            var new = server.keys.filter { !have.contains($0) }.sorted(by: >)
            if new.count > 500 {
                // Away for a long time: take the newest and let "older" reach the rest.
                new = Array(new.prefix(500))
                floor = new[499]
                complete = false
            }
            for set in SequenceSet.chunked(new, maxPerChunk: 100) { fetched += try await c.fetch(set, Self.headers) }
        }
        // Older messages that a search or a move brought here.
        let old = known.filter { $0.uid < floor }
        for start in stride(from: 0, to: old.count, by: 500) {
            let some = Array(old[start..<min(start + 500, old.count)])
            try applyServerFlags(some, Self.flags(try await c.fetch(SequenceSet.of(some.map(\.uid)), "UID FLAGS")))
        }
        let added = try await keep(c, b.account, b.id, fetched)
        try store.setWindow(b.id, uidValidity: sel.uidValidity, floor: floor, complete: complete)
        return first ? 0 : added
    }

    private static func flags(_ f: [Fetched]) -> [Int64: MailFlags] { Dictionary(f.map { ($0.uid, $0.flags ?? []) }, uniquingKeysWith: { _, b in b }) }

    private func applyServerFlags(_ asked: [MailStore.Known], _ server: [Int64: MailFlags]) throws {
        try store.db.together {
            for k in asked {
                // A change made here that the server has not heard of yet wins.
                if let f = server[k.uid] { if f != k.flags, !k.changing { try store.setFlags(k.id, f) } } else { try store.delete(k.id) }
            }
        }
    }

    private struct Wanted { let id: Int64, uid: Int64, structure: BodyPart? }

    /// Stores new messages and the text of those that are not enormous.
    private func keep(_ c: ImapClient, _ account: String, _ mailbox: Int64, _ fetched: [Fetched]) async throws -> Int {
        var added: [Wanted] = []
        try store.db.together {
            for f in fetched { if let id = try store.insert(f, account: account, mailbox: mailbox) { added.append(Wanted(id: id, uid: f.uid, structure: f.structure)) } }
        }
        try await fetchText(c, added, limit: Self.prefetch)
        return added.count
    }

    /// Fetches the readable parts of these messages from the selected folder, those with the same shape together.
    private func fetchText(_ c: ImapClient, _ messages: [Wanted], limit: Int64) async throws {
        var wanted: [String: [Int64]] = [:]
        var plans: [(id: Int64, uid: Int64, plain: BodyPart?, html: BodyPart?)] = []
        for m in messages {
            guard let s = m.structure else { continue }
            let body = s.body
            let both = [body.plain, body.html].compactMap { $0 }
            if both.contains(where: { $0.size > limit }) { continue }
            for p in both { wanted[p.id, default: []].append(m.uid) }
            plans.append((m.id, m.uid, body.plain, body.html))
        }
        var got: [String: [UInt8]] = [:]
        for (part, uids) in wanted {
            for start in stride(from: 0, to: uids.count, by: 25) {
                for f in try await c.fetch(SequenceSet.of(Array(uids[start..<min(start + 25, uids.count)])), "UID BODY.PEEK[\(part)]") { got["\(f.uid) \(part)"] = f.section(part) }
            }
        }
        try store.db.together {
            for p in plans {
                func text(_ part: BodyPart?) -> String? { part.flatMap { q in got["\(p.uid) \(q.id)"].map { Self.decode(q, $0) } } }
                let plain = text(p.plain), html = text(p.html)
                var readable = html.map(Html.toText) ?? ""
                if let plain, html == nil || !plain.allSatisfy(\.isWhitespace) { readable = plain }
                try store.saveBody(p.id, text: readable, html: html)
            }
        }
    }

    static func decode(_ p: BodyPart, _ raw: [UInt8]) -> String {
        let bytes = TransferEncoding.decode(raw, encoding: p.encoding)
        // Many senders say US-ASCII and then don't keep to it.
        let ascii = p.charset?.lowercased() == "us-ascii" && bytes.contains { $0 > 127 }
        let text = MailCharsets.decode(bytes, charset: (ascii ? nil : p.charset) ?? MailCharsets.sniff(bytes)).replacingOccurrences(of: "\r\n", with: "\n")
        return p.flowed ? Html.unflow(text, delSp: p.delSp) : text
    }

    /// Fetches the text of one message, and the pictures that came inside it.
    public func complete(_ id: Int64) async throws {
        let m = try message(id)
        guard m.uid > 0 else { return }
        try await alone(m.account) {
            let c = try await imap(try account(m.account))
            try await selectChecked(c, m.mailbox)
            if !m.hasBody {
                guard let f = try await c.fetch("\(m.uid)", "UID BODYSTRUCTURE").first(where: { $0.uid == m.uid }) else { throw MailError.refused("this message is no longer on the server") }
                try await fetchText(c, [Wanted(id: id, uid: m.uid, structure: f.structure)], limit: Self.largestText)
                if try !message(id).hasBody { try store.saveBody(id, text: "This message is too large to show here.", html: nil) }
            }
            let have = try store.pictures(id)
            for p in m.parts where p.size <= Self.largestPicture {
                guard let cid = p.cid, have[cid] == nil else { continue }
                if let b = try await c.fetch("\(m.uid)", "UID BODY.PEEK[\(p.id)]").lazy.compactMap({ $0.section(p.id) }).first {
                    try store.savePicture(id, cid: cid, mime: p.mime, bytes: Data(TransferEncoding.decode(b, encoding: p.encoding)))
                }
            }
            await c.logout()
        }
    }

    /// The bytes of an attached file.
    public func attachment(_ id: Int64, _ part: String) async throws -> OutgoingFile {
        let m = try message(id)
        guard let p = m.parts.first(where: { $0.id == part }) else { throw MailError.input("That file is no longer there.") }
        return try await alone(m.account) {
            let c = try await imap(try account(m.account))
            try await selectChecked(c, m.mailbox)
            guard let b = try await c.fetch("\(m.uid)", "UID BODY.PEEK[\(part)]").lazy.compactMap({ $0.section(part) }).first else { throw MailError.refused("the file is no longer on the server") }
            await c.logout()
            return OutgoingFile(name: p.name, mime: p.mime, bytes: Data(TransferEncoding.decode(b, encoding: p.encoding)))
        }
    }

    /// Selects a folder and makes sure the UIDs known here still mean the same messages there.
    private func selectChecked(_ c: ImapClient, _ mailbox: Int64) async throws {
        guard let b = try store.mailbox(mailbox) else { throw MailError.refused("that folder is no longer on the server") }
        let sel = try await c.select(b.raw)
        if b.uidValidity != 0, sel.uidValidity != b.uidValidity {
            try store.forgetMessages(b.id)
            throw MailError.refused("the server renumbered this folder; check for mail again")
        }
        if b.uidValidity == 0 { try store.setWindow(b.id, uidValidity: sel.uidValidity, floor: b.floor, complete: b.complete) }
    }

    /// The next hundred before the oldest message here. Answers how many came.
    @discardableResult
    public func older(_ mailbox: Int64) async throws -> Int {
        guard let account = try store.mailbox(mailbox)?.account else { throw MailError.input("That folder is no longer here.") }
        return try await alone(account) {
            guard let b = try store.mailbox(mailbox) else { return 0 }
            let c = try await imap(try self.account(account))
            if b.floor == 0 {
                _ = try await sync(b, c)
                await c.logout()
                return try store.known(b.id).count
            }
            try await selectChecked(c, mailbox)
            let before = try await b.floor > 1 ? c.search(uids: "1:\(b.floor - 1)").sorted(by: >) : []
            let some = Array(before.prefix(Int(Self.window)))
            var n = 0
            if let floor = some.last {
                n = try await keep(c, account, b.id, try await c.fetch(SequenceSet.of(some), Self.headers))
                try store.setWindow(b.id, uidValidity: b.uidValidity, floor: floor, complete: some.count == before.count)
            } else {
                try store.setWindow(b.id, uidValidity: b.uidValidity, floor: b.floor, complete: true)
            }
            await c.logout()
            return n
        }
    }

    /// Asks the server for matches that are not on the phone, in the inbox and the archive. Answers how many came.
    @discardableResult
    public func searchServer(_ account: String, _ query: String) async throws -> Int {
        let words = Filter.terms(query).filter { !$0.hasPrefix("is:") && !$0.hasPrefix("has:") }.map { t -> String in
            for f in ["from:", "to:", "subject:"] where t.hasPrefix(f) { return String(t.dropFirst(f.count)) }
            return t
        }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return 0 }
        return try await alone(account) {
            let c = try await imap(try self.account(account))
            var n = 0
            for b in [try store.mailbox(account, role: "inbox"), try store.archive(account)].compactMap({ $0 }) {
                try await selectChecked(c, b.id)
                var hits: Set<Int64>?
                for w in words {
                    let more = Set(try await c.search(text: w))
                    hits = hits.map { $0.intersection(more) } ?? more
                }
                let new = Array((hits ?? []).subtracting(try store.known(b.id).map(\.uid)).sorted(by: >).prefix(50))
                if !new.isEmpty { n += try await keep(c, account, b.id, try await c.fetch(SequenceSet.of(new), Self.headers)) }
            }
            await c.logout()
            return n
        }
    }

    // MARK: reading

    public func message(_ id: Int64) throws -> Message {
        guard let m = try store.message(id) else { throw MailError.input("That message is no longer here.") }
        return m
    }

    public func show(_ id: Int64, pictures: Bool) throws -> Shown {
        let m = try message(id)
        let inside = try store.pictures(id)
        var incomplete = !m.hasBody
        let text = m.text ?? ""
        var body = Html.Safe(html: Html.fromPlain(text), blocked: 0)
        if let h = m.html, !h.allSatisfy(\.isWhitespace) {
            let lower = h.lowercased()
            if m.parts.contains(where: { p in p.size <= Self.largestPicture && p.cid.map { lower.contains("cid:" + $0.lowercased()) && inside[$0] == nil } ?? false }) { incomplete = true }
            body = Html.sanitize(h, remote: pictures) { cid in inside[cid].map { "data:\($0.mime);base64,\($0.bytes.base64EncodedString())" } }
        }
        return Shown(message: m, page: Html.page(body.html, remote: pictures), text: text, blocked: body.blocked, incomplete: incomplete, otp: OtpExtractor.find(subject: m.subject, text: text, fromName: m.from?.displayName())?.code)
    }

    // MARK: acting, with undo

    public func act(_ ids: [Int64], _ action: Act) throws -> Done {
        try store.db.together {
            let token = try store.nextToken()
            let due = Date(timeIntervalSinceNow: Self.undoSeconds)
            var count = 0, label = ""
            for id in ids {
                guard let m = try store.message(id) else { continue }
                let here = m.here
                func flags(_ add: MailFlags, _ remove: MailFlags, _ l: String) throws {
                    let after = m.flags.subtracting(remove).union(add)
                    guard after != m.flags else { return }
                    try store.setFlags(id, after)
                    try store.queue(token, m, "flags", add: add, remove: remove, due: due)
                    count += 1
                    label = l
                }
                func move(_ dest: Mailbox?, _ role: String, _ l: String) throws {
                    guard dest?.id != here else { return }
                    try store.setMoved(id, dest?.id ?? -1)
                    try store.queue(token, m, "move", dest: dest?.id, destRole: role, due: due)
                    count += 1
                    label = l
                }
                switch action {
                case .read: try flags(.seen, [], "Marked read")
                case .unread: try flags([], .seen, "Marked unread")
                case .star: try flags(.flagged, [], "Starred")
                case .unstar: try flags([], .flagged, "Unstarred")
                case .archive: try move(try store.archive(m.account), "archive", "Archived")
                case .inbox: try move(try store.mailbox(m.account, role: "inbox"), "inbox", "Moved to Inbox")
                case .trash:
                    if try store.mailbox(here)?.role == "trash" {
                        try store.setMoved(id, -1)
                        try store.queue(token, m, "delete", due: due)
                        count += 1
                        label = "Deleted forever"
                    } else {
                        try move(try store.mailbox(m.account, role: "trash"), "trash", "Moved to Trash")
                    }
                }
            }
            return Done(token: token, label: label, count: count)
        }
    }

    /// Takes an action back: not telling the server if it has not heard, and telling it the opposite if it has.
    public func undo(_ token: Int64) throws {
        try store.db.together {
            for (op, done, origin) in try store.ops(of: token) {
                guard let m = try store.message(op.message) else { continue }
                if op.kind == "flags" {
                    try store.setFlags(m.id, m.flags.subtracting(op.add).union(op.remove))
                    if done { try store.queue(0, m, "flags", add: op.remove, remove: op.add, due: Date()) }
                } else if done {
                    try store.setMoved(m.id, origin)
                    try store.queue(0, m, "move", dest: origin, due: Date())
                } else {
                    try store.setMoved(m.id, origin == m.mailbox ? nil : origin)
                }
                try store.drop(op: op.id)
            }
        }
    }

    /// Does what is due now, for every account. Answers when something else will be, and what went wrong.
    public func flush() async throws -> (next: Date?, wrong: Error?) {
        var wrong: Error?
        for id in try store.work().accounts {
            do {
                try await alone(id) {
                    guard let a = try store.account(id) else { return }
                    if try !store.dueOps(id).isEmpty {
                        let c = try await imap(a)
                        try await flushOps(a, c)
                        await c.logout()
                    }
                    try await sendDue(a)
                }
            } catch { wrong = error }
        }
        return (try store.work().next, wrong)
    }

    private func flushOps(_ a: Account, _ c: ImapClient) async throws {
        let ops = try store.dueOps(a.id)
        // Runs of the same thing in the same folder go as one command, and the order between runs is kept.
        var i = 0
        while i < ops.count {
            var j = i + 1
            while j < ops.count, j - i < 200, ops[i].isSame(as: ops[j]), !ops[i..<j].contains(where: { $0.message == ops[j].message }) { j += 1 }
            let group = Array(ops[i..<j])
            do { try await perform(a, c, group) } catch MailError.refused {
                for o in group {
                    if o.attempts >= 4 {
                        // The server will not have it. Show what is true there instead of what was wished here.
                        if o.kind != "flags" { try store.setMoved(o.message, nil) }
                        try store.drop(op: o.id)
                    } else {
                        try store.delay(op: o.id, until: Date(timeIntervalSinceNow: Double(30 << o.attempts)))
                    }
                }
            }
            i = j
        }
    }

    private func perform(_ a: Account, _ c: ImapClient, _ group: [Op]) async throws {
        // An earlier change in this round may have moved a message: go by where it is now.
        var ops: [Op] = []
        for var o in group {
            guard let m = try store.message(o.message), m.uid > 0 else { continue }
            o.uid = m.uid
            o.mailbox = m.mailbox
            if ops.isEmpty || ops[0].mailbox == o.mailbox { ops.append(o) }
        }
        guard let first = ops.first else { return }
        let uids = SequenceSet.of(ops.map(\.uid))
        // A folder to put things in that the server doesn't have yet.
        var dest = try first.dest.flatMap { try store.mailbox($0) }
        if first.kind == "move", dest == nil {
            let role = first.destRole ?? "archive"
            func find() throws -> Mailbox? { try (role == "archive" ? store.archive(a.id) : store.mailbox(a.id, role: role)) }
            dest = try find()
            if dest == nil {
                try await c.create(role == "trash" ? "Trash" : "Archive")
                try store.save(folders: try await folders(c), of: a.id)
                dest = try find()
            }
        }
        try await selectChecked(c, first.mailbox)
        switch first.kind {
        case "flags":
            if !first.add.isEmpty { try await c.store(uids, add: true, first.add) }
            if !first.remove.isEmpty { try await c.store(uids, add: false, first.remove) }
            for o in ops { try store.finish(op: o.id) }
        case "delete":
            try await c.expunge(uids)
            for o in ops { try store.delete(o.message) }
        default:
            guard let dest else { throw MailError.refused("there is no folder to move this to") }
            if dest.id == first.mailbox {
                for o in ops {
                    try store.setMoved(o.message, nil)
                    try store.finish(op: o.id)
                }
                return
            }
            let went = try await c.move(uids, to: dest.raw)
            try store.db.together {
                for o in ops {
                    if let uid = went[o.uid] {
                        try store.finish(op: o.id)
                        try store.arrived(o.message, mailbox: dest.id, uid: uid)
                    } else {
                        // The server doesn't say what it is called there; it will turn up when that folder is opened.
                        try store.delete(o.message)
                    }
                }
            }
        }
    }

    // MARK: writing

    /// A draft that is not kept until it is saved.
    public func draft(_ kind: Letter.Kind, of source: Int64? = nil, account: String? = nil) throws -> Letter {
        guard let source, kind != .new else {
            let all = try store.accounts()
            guard let a = all.first(where: { $0.id == account }) ?? all.first else { throw MailError.input("Add an account first.") }
            return Letter(account: a.id)
        }
        let m = try message(source)
        let s = Quoting.Source(from: m.from, replyTo: m.people.replyTo, to: m.people.to, cc: m.people.cc, subject: m.subject, date: m.date, text: m.text ?? m.preview, messageId: m.messageId, references: m.references)
        let me = try self.account(m.account).email
        let d = kind == .forward ? Quoting.forward(s) : Quoting.reply(s, me: me, all: kind == .replyAll)
        var l = Letter(account: m.account, kind: kind)
        l.to = Addresses.render(d.to)
        l.cc = Addresses.render(d.cc)
        l.subject = d.subject
        l.text = d.text
        l.inReplyTo = d.inReplyTo
        l.references = d.references
        l.source = source
        return l
    }

    @discardableResult
    public func save(_ l: Letter) throws -> Int64 {
        var l = l
        l.updated = Date()
        return try store.save(l)
    }
    public func discard(_ letter: Int64) throws { try store.deleteLetter(letter) }
    @discardableResult
    public func attach(_ f: OutgoingFile, to letter: Int64) throws -> Int64 { try store.attach(f, to: letter) }
    public func detach(_ file: Int64) throws { try store.detach(file) }

    /// Fetches the files of a message being forwarded into its draft. Answers how many could not be had.
    public func carryAttachments(from source: Int64, to letter: Int64) async throws -> Int {
        var missing = 0
        for p in try message(source).files {
            do { try store.attach(try await attachment(source, p.id), to: letter) } catch is MailError { missing += 1 }
        }
        return missing
    }

    /// Checks a draft and queues it. It goes after `hold` seconds, or when `flush` is next called after that.
    @discardableResult
    public func send(_ l: Letter, hold: TimeInterval) throws -> Int64 {
        guard try account(l.account).smtp != nil else { throw MailError.input("This account has no sending server, so it can only read mail.") }
        guard try [l.to, l.cc, l.bcc].contains(where: { try !Addresses.parse($0).isEmpty }) else { throw MailError.input("Say who this is for.") }
        _ = try [l.to, l.cc, l.bcc].map(Addresses.parse)
        var l = l
        l.state = .queued
        l.error = nil
        l.attempts = 0
        l.due = Date(timeIntervalSinceNow: hold)
        return try save(l)
    }

    /// Takes a message back before it goes. Nil once it has.
    public func recall(_ id: Int64) throws -> Letter? {
        try store.db.together {
            guard var l = try store.letter(id), l.state == .queued || l.state == .failed else { return nil }
            l.state = .draft
            try store.save(l)
            return l
        }
    }

    private func sendDue(_ a: Account) async throws {
        var wrong: Error?
        for var l in try store.dueLetters(a.id) {
            guard try store.claim(l.id) else { continue }
            do {
                try await sendOne(a, l)
                try store.deleteLetter(l.id)
            } catch {
                l.error = (error as? MailError)?.description ?? error.localizedDescription
                l.attempts += 1
                l.state = (error as? MailError)?.isTemporary == true && l.attempts < 8 ? .queued : .failed
                l.due = Date(timeIntervalSinceNow: Double(60 << min(l.attempts, 6)))
                try store.save(l)
                wrong = error
            }
        }
        if let wrong { throw wrong }
    }

    private func sendOne(_ a: Account, _ l: Letter) async throws {
        guard let smtp = a.smtp else { throw MailError.input("This account has no sending server.") }
        guard let password = try secrets.get(a.id) else { throw MailError.noPassword }
        var m = Outgoing(from: EmailAddress(address: a.email, name: a.name.isEmpty ? nil : a.name), to: try Addresses.parse(l.to), messageId: Outgoing.newMessageId(a.email))
        m.cc = try Addresses.parse(l.cc)
        m.bcc = try Addresses.parse(l.bcc)
        m.subject = l.subject
        m.text = l.text
        m.inReplyTo = l.inReplyTo
        m.references = l.references
        m.files = try store.attached(l.id).map { OutgoingFile(name: $0.name, mime: $0.mime, bytes: try store.attachedBytes($0.id)) }
        let c = try await SmtpClient.connect(connector, smtp)
        try await c.login(user: a.username, password: password)
        try await c.send(from: a.email, to: m.recipients, message: m.build(withBcc: false))
        await c.quit()
        // It has gone. Nothing below may make it look as if it had not.
        try? await afterSending(a, l, m)
    }

    /// Files a copy in Sent unless the server did, and marks what was answered.
    private func afterSending(_ a: Account, _ l: Letter, _ m: Outgoing) async throws {
        if let source = l.source, let was = try store.message(source) {
            let flag: MailFlags = l.kind == .forward ? .forwarded : .answered
            try store.setFlags(source, was.flags.union(flag))
            try store.queue(0, was, "flags", add: flag, due: Date())
        }
        let c = try await imap(a)
        if let sent = try store.mailbox(a.id, role: "sent") {
            try await Task.sleep(nanoseconds: UInt64(sentCopyWait * 1_000_000_000))
            _ = try await c.select(sent.raw)
            if try await c.search(messageId: m.messageId).isEmpty { try await c.append(sent.raw, m.build(withBcc: true)) }
        }
        try await flushOps(a, c)
        await c.logout()
    }
}

/// Which part a folder plays: what the server says first, then the names servers use.
enum Roles {
    private static let attributes = ["\\inbox": "inbox", "\\sent": "sent", "\\drafts": "drafts", "\\trash": "trash", "\\junk": "junk", "\\spam": "junk", "\\archive": "archive", "\\all": "all",
                                     "\\allmail": "all", "\\flagged": "flagged", "\\starred": "flagged", "\\important": "important"]
    static func said(_ a: [String]) -> String { a.lazy.compactMap { attributes[$0] }.first ?? "" }
    static func guess(_ leaf: String) -> String {
        let leaf = leaf.trimmingCharacters(in: .whitespaces).lowercased()
        return names.first { $0.1.contains(leaf) }?.0 ?? ""
    }
    private static let names: [(String, [String])] = [
        ("sent", ["sent", "sent items", "sent mail", "sent messages", "gesendet", "gesendete elemente", "gesendete objekte", "envoyés", "éléments envoyés", "messages envoyés", "enviados", "elementos enviados", "inviati", "posta inviata", "verzonden", "verzonden items", "skickat", "sendt", "lähetetyt", "отправленные", "已发送", "送信済み", "보낸편지함"]),
        ("drafts", ["drafts", "draft", "entwürfe", "brouillons", "borradores", "bozze", "concepten", "utkast", "kladder", "luonnokset", "черновики", "草稿", "下書き", "임시보관함"]),
        ("trash", ["trash", "deleted", "deleted items", "deleted messages", "bin", "papierkorb", "gelöschte elemente", "corbeille", "éléments supprimés", "papelera", "elementos eliminados", "cestino", "posta eliminata", "prullenbak", "verwijderde items", "papperskorgen", "papirkurv", "roskakori", "корзина", "удаленные", "已删除", "ゴミ箱", "휴지통"]),
        ("junk", ["junk", "spam", "junk e-mail", "junk email", "bulk mail", "bulk", "spamverdacht", "courrier indésirable", "indésirables", "correo no deseado", "posta indesiderata", "ongewenste e-mail", "skräppost", "uønsket post", "roskaposti", "спам", "垃圾邮件", "迷惑メール", "스팸편지함"]),
        ("archive", ["archive", "archives", "archiv", "archivo", "archivio", "archief", "arkiv", "arkisto", "архив", "存档", "アーカイブ", "보관함"]),
    ]
}
