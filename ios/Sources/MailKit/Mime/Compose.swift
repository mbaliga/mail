import Foundation

/// Addresses as people type them.
public enum Addresses {
    /// "Ada <ada@x.org>, bob@y.org; carol@z.org". What has no address in it is an error.
    public static func parse(_ raw: String) throws -> [EmailAddress] {
        var parts = [""]
        var quoted = false, angle = false
        for c in raw {
            switch c {
            case "\"": quoted.toggle()
            case "<" where !quoted: angle = true
            case ">" where !quoted: angle = false
            default: break
            }
            if !quoted, !angle, c == "," || c == ";" || c.isNewline { parts.append("") } else { parts[parts.count - 1].append(c) }
        }
        var out: [EmailAddress] = []
        for p in parts.map({ $0.trimmingCharacters(in: .whitespaces) }) where !p.isEmpty {
            var name = "", address = p
            if let a = p.lastIndex(of: "<"), let b = p.lastIndex(of: ">"), a < b {
                name = p[..<a].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).replacingOccurrences(of: "\\\"", with: "\"").trimmingCharacters(in: .whitespaces)
                address = p[p.index(after: a)..<b].trimmingCharacters(in: .whitespaces)
            }
            let halves = address.split(separator: "@", omittingEmptySubsequences: false)
            let odd = address.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) || "<>,".unicodeScalars.contains($0) }
            guard halves.count == 2, !halves[0].isEmpty, !halves[1].isEmpty, !halves[1].hasPrefix("."), !halves[1].hasSuffix("."), !odd else { throw MailError.input("\"\(p)\" isn't an email address.") }
            if !out.contains(where: { $0.normalized == address.lowercased() }) { out.append(EmailAddress(address: address, name: name.isEmpty ? nil : name)) }
        }
        return out
    }

    public static func render(_ list: [EmailAddress]) -> String {
        list.map { a in
            guard let n = a.name, !n.trimmingCharacters(in: .whitespaces).isEmpty else { return a.address }
            return (n.contains { ",;\"<>@".contains($0) } ? "\"\(n.replacingOccurrences(of: "\"", with: "\\\""))\"" : n) + " <\(a.address)>"
        }.joined(separator: ", ")
    }

    static func header(_ list: [EmailAddress]) -> String {
        list.map { a in
            guard let n = a.name, !n.trimmingCharacters(in: .whitespaces).isEmpty else { return a.address }
            return "\(EncodedWords.encodePhrase(Outgoing.oneLine(n))) <\(a.address)>"
        }.joined(separator: ", ")
    }
}

public struct OutgoingFile: Sendable {
    public let name: String
    public let mime: String
    public let bytes: Data
    public init(name: String, mime: String, bytes: Data) {
        self.name = name
        self.mime = mime
        self.bytes = bytes
    }
}

/// A message on its way out, and the RFC 5322 bytes of it. Port of `mail-core/mime/MimeBuilder.kt`.
public struct Outgoing: Sendable {
    public var from: EmailAddress
    public var to: [EmailAddress]
    public var cc: [EmailAddress] = []
    public var bcc: [EmailAddress] = []
    public var subject = ""
    public var text = ""
    public var inReplyTo: String?
    public var references: [String] = []
    public var messageId: String
    public var date = Date()
    public var zone = TimeZone.current
    public var files: [OutgoingFile] = []

    static func randomHex(_ bytes: Int) -> String { (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
    static func newMessageId(_ from: String) -> String { "ygm.\(randomHex(14))@\(from.split(separator: "@").last.map(String.init) ?? "localhost")" }

    /// No header value may carry a line break of its own: that would be a header the person did not write.
    static func oneLine(_ s: String) -> String { s.components(separatedBy: .controlCharacters).filter { !$0.isEmpty }.joined(separator: " ") }

    public var recipients: [String] {
        var out: [String] = []
        for a in to + cc + bcc where !out.contains(where: { $0.caseInsensitiveCompare(a.address) == .orderedSame }) { out.append(a.address) }
        return out
    }

    /// `withBcc` is for the copy kept in Sent. On the way out a Bcc header would defeat the point of Bcc.
    public func build(withBcc: Bool) -> [UInt8] {
        var out = ""
        func header(_ k: String, _ v: String) { out += Self.fold("\(k): \(v)") + "\r\n" }
        header("Date", MailDates.header(date, in: zone))
        header("From", Addresses.header([from]))
        if !to.isEmpty { header("To", Addresses.header(to)) }
        if !cc.isEmpty { header("Cc", Addresses.header(cc)) }
        if withBcc, !bcc.isEmpty { header("Bcc", Addresses.header(bcc)) }
        header("Message-ID", "<\(messageId)>")
        if let id = inReplyTo { header("In-Reply-To", "<\(Self.oneLine(id))>") }
        if !references.isEmpty { header("References", references.map { "<\(Self.oneLine($0))>" }.joined(separator: " ")) }
        header("Subject", EncodedWords.encode(Self.oneLine(subject)))
        header("MIME-Version", "1.0")
        header("User-Agent", "You've got Mail")
        let body = "Content-Type: text/plain; charset=UTF-8; format=flowed\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n\(TransferEncoding.encodeQuotedPrintable(Self.spaceStuff(text)))\r\n"
        if files.isEmpty { return Array((out + body).utf8) }
        let boundary = "=_ygm_\(Self.randomHex(12))"
        out += "Content-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n\r\n--\(boundary)\r\n\(body)"
        for f in files {
            let mime = f.mime.contains("/") && !f.mime.contains { $0.isWhitespace || $0 == ";" } ? f.mime : "application/octet-stream"
            out += "--\(boundary)\r\n" + Self.fold("Content-Type: \(mime); \(Self.fileParam("name", f.name))") + "\r\nContent-Transfer-Encoding: base64\r\n"
            out += Self.fold("Content-Disposition: attachment; \(Self.fileParam("filename", f.name))") + "\r\n\r\n" + TransferEncoding.encodeBase64Lines([UInt8](f.bytes))
        }
        return Array((out + "--\(boundary)--\r\n").utf8)
    }

    /// `filename="a.txt"`, or RFC 2231 when the name is not plain ASCII.
    private static func fileParam(_ key: String, _ name: String) -> String {
        let name = oneLine(name)
        if EncodedWords.isPlainAscii(name) { return "\(key)=\"\(name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\"" }
        let plain = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_".utf8)
        return "\(key)*=UTF-8''" + name.utf8.map { plain.contains($0) ? String(UnicodeScalar($0)) : String(format: "%%%02X", $0) }.joined()
    }

    /// RFC 3676: a line that starts with a space or "From " gets one more; a trailing space would mean "goes on".
    private static func spaceStuff(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { line in
            if line == "-- " { return line }
            var l = Substring(line)
            while l.last?.isWhitespace == true { l = l.dropLast() }
            return (l.hasPrefix(" ") || l.hasPrefix("From ") ? " " : "") + l
        }.joined(separator: "\n")
    }

    /// Header lines of at most 78 columns, broken at spaces (RFC 5322 section 2.2.3).
    static func fold(_ line: String) -> String {
        line.components(separatedBy: "\r\n").map { segment -> String in
            var out = ""
            var column = 0
            for (i, word) in segment.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                let length = word.count + (i > 0 ? 1 : 0)
                if column + length > 78, column > 0, !word.isEmpty {
                    out += "\r\n " + word
                    column = length
                } else {
                    out += (i > 0 ? " " : "") + word
                    column += length
                }
            }
            return out
        }.joined(separator: "\r\n")
    }
}

/// Replies and forwards, as the Android app's `Drafts.kt` builds them.
public enum Quoting {
    /// The message being answered or passed on.
    public struct Source {
        public var from: EmailAddress?
        public var replyTo: [EmailAddress] = []
        public var to: [EmailAddress] = []
        public var cc: [EmailAddress] = []
        public var subject = ""
        public var date = Date()
        public var text = ""
        public var messageId: String?
        public var references: [String] = []
    }
    public struct Draft: Equatable {
        public var to: [EmailAddress] = []
        public var cc: [EmailAddress] = []
        public var subject: String
        public var text: String
        public var inReplyTo: String?
        public var references: [String]
    }

    static func baseSubject(_ s: String) -> String {
        var s = Substring(s.trimmingCharacters(in: .whitespaces))
        again: while true {
            for p in ["re", "fwd", "fw", "aw", "wg", "tr", "sv", "vs", "antw"] where s.lowercased().hasPrefix(p) {
                var rest = s.dropFirst(p.count).drop { $0 == " " }
                if rest.hasPrefix("["), let end = rest.firstIndex(of: "]"), rest[rest.index(after: rest.startIndex)..<end].allSatisfy(\.isNumber) { rest = rest[rest.index(after: end)...].drop { $0 == " " } }
                if rest.hasPrefix(":") {
                    s = rest.dropFirst().drop { $0 == " " }
                    continue again
                }
            }
            return String(s)
        }
    }

    private static func thread(_ s: Source) -> [String] {
        var refs = s.references
        if let id = s.messageId, !refs.contains(id) { refs.append(id) }
        // The first one names the thread; of the rest the newest matter.
        return refs.count > 20 ? [refs[0]] + refs.suffix(19) : refs
    }

    public static func reply(_ s: Source, me: String, all: Bool, zone: TimeZone = .current) -> Draft {
        let me = me.lowercased()
        let fromMe = s.from?.normalized == me
        // Answering something I sent carries on to the people I sent it to.
        let first = fromMe ? s.to : s.replyTo.isEmpty ? [s.from].compactMap { $0 } : s.replyTo
        var to: [EmailAddress] = []
        for a in first where (fromMe || a.normalized != me) && !to.contains(where: { $0.normalized == a.normalized }) { to.append(a) }
        var cc: [EmailAddress] = []
        if all { for a in s.to + s.cc where a.normalized != me && !(to + cc).contains(where: { $0.normalized == a.normalized }) { cc.append(a) } }
        let quoted = trimEnd(s.text).components(separatedBy: "\n").map { $0.isEmpty ? ">" : $0.hasPrefix(">") ? ">" + $0 : "> " + $0 }.joined(separator: "\n")
        return Draft(to: to, cc: cc, subject: "Re: " + baseSubject(s.subject), text: "\n\nOn \(MailDates.quote(s.date, in: zone)), \(s.from?.displayName() ?? "someone") wrote:\n\(quoted)", inReplyTo: s.messageId, references: thread(s))
    }

    public static func forward(_ s: Source, zone: TimeZone = .current) -> Draft {
        var h = "---------- Forwarded message ----------\nFrom: \(Addresses.render([s.from].compactMap { $0 }))\nDate: \(MailDates.quote(s.date, in: zone))\nSubject: \(s.subject)\n"
        if !s.to.isEmpty { h += "To: \(Addresses.render(s.to))\n" }
        if !s.cc.isEmpty { h += "Cc: \(Addresses.render(s.cc))\n" }
        return Draft(subject: "Fwd: " + baseSubject(s.subject), text: "\n\n\(h)\n\(trimEnd(s.text))", inReplyTo: nil, references: thread(s))
    }

    private static func trimEnd(_ s: String) -> String {
        var s = Substring(s)
        while s.last?.isWhitespace == true { s = s.dropLast() }
        return String(s)
    }
}
