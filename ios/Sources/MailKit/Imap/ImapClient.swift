import Foundation

public struct MailFlags: OptionSet, Equatable, Sendable {
    public let rawValue: Int64
    public init(rawValue: Int64) { self.rawValue = rawValue }
    public static let seen = MailFlags(rawValue: 1)
    public static let flagged = MailFlags(rawValue: 2)
    public static let answered = MailFlags(rawValue: 4)
    public static let forwarded = MailFlags(rawValue: 8)
    public static let deleted = MailFlags(rawValue: 16)

    private static let names: [(MailFlags, String)] = [(.seen, "\\Seen"), (.flagged, "\\Flagged"), (.answered, "\\Answered"), (.forwarded, "$Forwarded"), (.deleted, "\\Deleted")]
    var imap: String { Self.names.filter { contains($0.0) }.map(\.1).joined(separator: " ") }
    static func from(_ v: ImapValue) -> MailFlags {
        var out: MailFlags = []
        for f in v.items.compactMap({ $0.text?.lowercased() }) { if let n = names.first(where: { $0.1.lowercased() == f }) { out.insert(n.0) } }
        return out
    }
}

public struct ListedMailbox: Equatable, Sendable {
    /// As the server names it (modified UTF-7), which is what every later command must send.
    public let raw: String
    public let name: String
    public let delimiter: Character?
    public let attributes: [String]
}

public struct Fetched: Sendable {
    public var uid: Int64 = 0
    public var flags: MailFlags?
    public var received: Date?
    public var envelope: Envelope?
    public var structure: BodyPart?
    public var references: [String] = []
    /// `BODY[section]` contents by section name.
    var sections: [String: [UInt8]] = [:]

    public func section(_ name: String) -> [UInt8]? { sections[name.uppercased()] }

    static func from(_ values: [ImapValue]) -> Fetched? {
        let items = values.first?.items ?? []
        var out = Fetched()
        var i = 0
        while i + 1 < items.count {
            defer { i += 2 }
            let key = (items[i].text ?? "").uppercased()
            let v = items[i + 1]
            switch key {
            case "UID": out.uid = v.long ?? 0
            case "FLAGS": out.flags = MailFlags.from(v)
            case "INTERNALDATE": out.received = v.text.flatMap(MailDates.parseInternal)
            case "ENVELOPE": out.envelope = Envelope.parse(v)
            case "BODYSTRUCTURE": out.structure = BodyPart.parse(v)
            default:
                guard key.hasPrefix("BODY["), let end = key.firstIndex(of: "]") else { continue }
                let section = String(key[key.index(key.startIndex, offsetBy: 5)..<end])
                let bytes = v.bytes ?? []
                if section.hasPrefix("HEADER.FIELDS") {
                    let text = String(decoding: bytes, as: UTF8.self)
                    if let r = text.range(of: "references:", options: .caseInsensitive) { out.references = MessageIds.parse(String(text[r.upperBound...])) }
                }
                out.sections[section] = bytes
            }
        }
        return out.uid > 0 ? out : nil
    }
}

/// The IMAP session: sign in, list folders, fetch, move, flag, search, append. Works on any stream a `Connector`
/// gives, so the same code runs against scripted bytes, the test server and a provider. Credentials never reach
/// an error or a log; there is no log. One command at a time: the engine sees to that.
public final class ImapClient: @unchecked Sendable {
    private let stream: MailStream
    private var buffer: [UInt8] = []
    private var tags = 0
    private var capabilities: Set<String> = []

    private enum Arg { case text(String), literal([UInt8]) }

    public static func connect(_ connector: Connector, _ to: Endpoint) async throws -> ImapClient {
        try await ImapClient(connector.open(to, .imap))
    }

    public init(_ opened: Opened) async throws {
        stream = opened.stream
        if !opened.greeted {
            let greeting = try await nextResponse()
            guard greeting.isOk else { throw MailError.refused(Self.text(greeting)) }
        }
    }

    deinit { stream.close() }

    private static func text(_ r: ImapResponse) -> String {
        guard case .status(_, let kind, _, let text) = r else { return "an answer that isn't one" }
        return text.isEmpty ? kind : text
    }

    private func nextResponse() async throws -> ImapResponse {
        // A large message is not parsed again for every packet of it, only when it has grown by a quarter or a line ended.
        var wanted = 0
        while true {
            if buffer.count >= wanted {
                do {
                    if let (r, used) = try ImapResponseParser.parse(buffer) {
                        buffer.removeFirst(used)
                        return r
                    }
                } catch let e as ImapParseError { throw MailError.unreadable(e.message) }
                wanted = buffer.count + min(buffer.count / 4, 1 << 20)
            }
            buffer += try await stream.read()
            if buffer.count >= 2, buffer[buffer.count - 2] == 13, buffer[buffer.count - 1] == 10 { wanted = 0 }
            if buffer.count > 96 * 1024 * 1024 { throw MailError.unreadable("an answer larger than this app accepts") }
        }
    }

    private func run(_ parts: [Arg]) async throws -> (untagged: [ImapResponse], status: ImapResponse) {
        tags += 1
        let tag = "A\(tags)"
        var out = Array("\(tag) ".utf8)
        var untagged: [ImapResponse] = []
        for p in parts {
            switch p {
            case .text(let t): out += Array(t.utf8)
            case .literal(let b):
                out += Array("{\(b.count)}\r\n".utf8)
                try await stream.write(out)
                out = b
                waiting: while true {
                    let r = try await nextResponse()
                    if case .continuation = r { break waiting }
                    if Self.isTagged(r, tag) { throw MailError.refused(Self.text(r)) }
                    untagged.append(r)
                }
            }
        }
        try await stream.write(out + [13, 10])
        while true {
            let r = try await nextResponse()
            if Self.isTagged(r, tag) { return (untagged, r) }
            untagged.append(r)
        }
    }

    private static func isTagged(_ r: ImapResponse, _ tag: String) -> Bool {
        if case .status(let t, _, _, _) = r { return t == tag }
        return false
    }

    /// A command that must succeed.
    @discardableResult
    private func ok(_ parts: Arg...) async throws -> (untagged: [ImapResponse], status: ImapResponse) {
        let r = try await run(parts)
        guard r.status.isOk else { throw MailError.refused(Self.text(r.status)) }
        return r
    }

    public func has(_ capability: String) -> Bool { capabilities.contains(capability.uppercased()) }

    private func refreshCapabilities() async throws {
        for case .data(_, "CAPABILITY", let values) in try await ok(.text("CAPABILITY")).untagged { capabilities = Set(values.compactMap { $0.text?.uppercased() }) }
    }

    public func login(user: String, password: String) async throws {
        guard !(user + password).contains(where: { $0.isNewline || $0 == "\0" }) else { throw MailError.input("The username or password contains a line break.") }
        try await refreshCapabilities()
        let status: ImapResponse
        if has("AUTH=PLAIN") {
            status = try await saslPlain(user, password)
        } else {
            do { status = try await run([.text("LOGIN "), .literal(Array(user.utf8)), .text(" "), .literal(Array(password.utf8))]).status } catch MailError.refused(let t) { throw MailError.auth(t) }
        }
        guard status.isOk else { throw MailError.auth(Self.text(status)) }
        try await refreshCapabilities()
    }

    private func saslPlain(_ user: String, _ password: String) async throws -> ImapResponse {
        let secret = Data("\0\(user)\0\(password)".utf8).base64EncodedString()
        tags += 1
        let tag = "A\(tags)"
        var sent = has("SASL-IR")
        try await stream.write(Array("\(tag) AUTHENTICATE PLAIN\(sent ? " " + secret : "")\r\n".utf8))
        while true {
            let r = try await nextResponse()
            if case .continuation = r {
                try await stream.write(Array((sent ? "\r\n" : secret + "\r\n").utf8))
                sent = true
            } else if Self.isTagged(r, tag) { return r }
        }
    }

    public func list() async throws -> [ListedMailbox] {
        let command = has("SPECIAL-USE") && has("LIST-EXTENDED") ? "LIST \"\" \"*\" RETURN (SPECIAL-USE)" : "LIST \"\" \"*\""
        return try await ok(.text(command)).untagged.compactMap { r in
            guard case .data(_, let keyword, let v) = r, keyword == "LIST" || keyword == "XLIST", v.count > 2, let raw = v[2].text else { return nil }
            return ListedMailbox(raw: raw, name: ModifiedUtf7.decode(raw), delimiter: v[1].text?.first, attributes: v[0].items.compactMap { $0.text?.lowercased() })
        }
    }

    public func select(_ raw: String) async throws -> (exists: Int64, uidValidity: Int64) {
        var out: (exists: Int64, uidValidity: Int64) = (0, 0)
        for r in try await ok(.text("SELECT \(ImapQuote.quote(raw))")).untagged {
            if case .data(let n?, "EXISTS", _) = r { out.exists = n }
            if case .status(_, _, let code?, _) = r, code.name == "UIDVALIDITY" { out.uidValidity = code.arg(0).flatMap { Int64($0) } ?? 0 }
        }
        return out
    }

    public func create(_ name: String) async throws {
        let raw = ImapQuote.quote(ModifiedUtf7.encode(name))
        try await ok(.text("CREATE \(raw)"))
        _ = try await run([.text("SUBSCRIBE \(raw)")])
    }

    /// `set` is a sequence set of UIDs, or of positions when `byUid` is false.
    public func fetch(_ set: String, _ items: String, byUid: Bool = true) async throws -> [Fetched] {
        try await ok(.text("\(byUid ? "UID " : "")FETCH \(set) (\(items))")).untagged.compactMap { r in
            guard case .data(_, "FETCH", let values) = r else { return nil }
            return Fetched.from(values)
        }
    }

    public func store(_ uids: String, add: Bool, _ flags: MailFlags) async throws {
        try await ok(.text("UID STORE \(uids) \(add ? "+" : "-")FLAGS.SILENT (\(flags.imap))"))
    }

    /// Moves, and says where each message went when the server does. Without MOVE it is a copy and a delete.
    public func move(_ uids: String, to raw: String) async throws -> [Int64: Int64] {
        let dest = ImapQuote.quote(raw)
        if has("MOVE") {
            let r = try await ok(.text("UID MOVE \(uids) \(dest)"))
            return Self.copyUid(r.untagged + [r.status])
        }
        let r = try await ok(.text("UID COPY \(uids) \(dest)"))
        try await expunge(uids)
        return Self.copyUid(r.untagged + [r.status])
    }

    private static func copyUid(_ rs: [ImapResponse]) -> [Int64: Int64] {
        for case .status(_, _, let code?, _) in rs where code.name == "COPYUID" {
            let from = SequenceSet.parse(code.arg(1) ?? "", maxUid: 0), to = SequenceSet.parse(code.arg(2) ?? "", maxUid: 0)
            return Dictionary(zip(from, to), uniquingKeysWith: { a, _ in a })
        }
        return [:]
    }

    /// Deletes these messages for good. Without UIDPLUS they are only marked: a bare EXPUNGE would also remove
    /// whatever another app had marked, which nobody here asked for.
    public func expunge(_ uids: String) async throws {
        try await store(uids, add: true, .deleted)
        if has("UIDPLUS") { try await ok(.text("UID EXPUNGE \(uids)")) }
    }

    public func search(text: String) async throws -> [Int64] { Self.found(try await ok(.text("UID SEARCH CHARSET UTF-8 TEXT "), .literal(Array(text.utf8))).untagged) }
    public func search(uids: String) async throws -> [Int64] { Self.found(try await ok(.text("UID SEARCH UID \(uids)")).untagged) }
    public func search(messageId: String) async throws -> [Int64] { Self.found(try await ok(.text("UID SEARCH HEADER Message-ID \(ImapQuote.quote(messageId))")).untagged) }

    private static func found(_ rs: [ImapResponse]) -> [Int64] {
        rs.flatMap { r -> [Int64] in
            guard case .data(_, "SEARCH", let values) = r else { return [] }
            return values.compactMap(\.long)
        }
    }

    public func append(_ raw: String, _ message: [UInt8]) async throws {
        try await ok(.text("APPEND \(ImapQuote.quote(raw)) (\\Seen) "), .literal(message))
    }

    public func logout() async {
        _ = try? await run([.text("LOGOUT")])
        stream.close()
    }
}
