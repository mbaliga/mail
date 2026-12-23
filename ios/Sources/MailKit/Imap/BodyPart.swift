import Foundation

/// BODYSTRUCTURE: what a message is made of, so that only the parts a person reads are fetched.
/// Part ids follow RFC 3501 section 6.4.5.
public struct BodyPart: Equatable, Sendable {
    public var id = ""
    /// Lower case, "text/plain".
    public var mime = ""
    public var charset: String?
    public var fileName: String?
    public var contentId: String?
    public var disposition: String?
    public var encoding = ""
    public var size: Int64 = 0
    public var flowed = false
    public var delSp = false
    public var children: [BodyPart] = []

    public static func parse(_ v: ImapValue) -> BodyPart? { node(v, "", 0) }

    private static func node(_ v: ImapValue, _ prefix: String, _ depth: Int) -> BodyPart? {
        let f = v.items
        guard let first = f.first, depth <= 24 else { return nil }
        if case .list = first {
            let kids = f.prefix { if case .list = $0 { return true } else { return false } }
            var p = BodyPart()
            p.id = prefix
            p.mime = "multipart/" + ((f.count > kids.count ? f[kids.count].text : nil) ?? "mixed").lowercased()
            p.children = kids.enumerated().compactMap { node($1, prefix.isEmpty ? "\($0 + 1)" : "\(prefix).\($0 + 1)", depth + 1) }
            return p
        }
        func text(_ i: Int) -> String? { i < f.count ? f[i].text : nil }
        guard let type = text(0) else { return nil }
        var p = BodyPart()
        p.id = prefix.isEmpty ? "1" : prefix
        p.mime = "\(type)/\(text(1) ?? "")".lowercased()
        let named = params(f.count > 2 ? f[2] : .null)
        // The fields after the size differ by type: text has lines, an attached message has an envelope, a body and lines.
        let after = p.mime == "message/rfc822" ? 10 : p.mime.hasPrefix("text/") ? 8 : 7
        let disposition = f.count > after + 1 ? f[after + 1].items : []
        let placed = params(disposition.count > 1 ? disposition[1] : .null)
        func filled(_ s: String?) -> String? { s.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
        p.charset = filled(named["charset"])
        p.fileName = filled(placed["filename"]) ?? filled(named["name"])
        p.contentId = filled(text(3)?.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t")))
        p.disposition = disposition.first?.text?.lowercased()
        p.encoding = (text(5) ?? "").lowercased()
        p.size = f.count > 6 ? f[6].long ?? 0 : 0
        p.flowed = named["format"]?.lowercased() == "flowed"
        p.delSp = named["delsp"]?.lowercased() == "yes"
        return p
    }

    /// `("name" "value" ...)`, with RFC 2231 continuations and charsets put back together.
    private static func params(_ v: ImapValue) -> [String: String] {
        let items = v.items
        var out: [String: String] = [:]
        var extended: [String: [(n: Int, encoded: Bool, value: String)]] = [:]
        var i = 0
        while i + 1 < items.count {
            defer { i += 2 }
            guard let key = items[i].text?.lowercased(), let value = items[i + 1].text else { continue }
            guard let star = key.firstIndex(of: "*") else { out[key] = EncodedWords.decode(value); continue }
            let rest = key[key.index(after: star)...]
            extended[String(key[..<star]), default: []].append((Int(rest.filter { $0 != "*" }) ?? 0, rest.isEmpty || rest.hasSuffix("*"), value))
        }
        for (name, pieces) in extended {
            var bytes: [UInt8] = []
            var charset: String?
            for p in pieces.sorted(by: { $0.n < $1.n }) {
                var value = p.value
                if p.encoded, p.n == 0 {
                    let quoted = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                    if quoted.count == 3 { charset = String(quoted[0]); value = String(quoted[2]) }
                }
                bytes += p.encoded ? Percent.decode(value) : Array(value.utf8)
            }
            out[name] = MailCharsets.decode(bytes, charset: charset)
        }
        return out
    }

    public var isMultipart: Bool { mime.hasPrefix("multipart/") }

    public var isAttachment: Bool {
        if isMultipart { return false }
        if disposition == "attachment" || mime == "message/rfc822" { return true }
        if mime.hasPrefix("text/"), fileName == nil { return false }
        // A picture the HTML shows is part of the body, not something attached to it.
        if contentId != nil, mime.hasPrefix("image/") { return false }
        return fileName != nil || !mime.hasPrefix("text/")
    }

    public var leaves: [BodyPart] { isMultipart ? children.flatMap(\.leaves) : [self] }
    public var attachments: [BodyPart] { leaves.filter(\.isAttachment) }
    public var inlineImages: [BodyPart] { leaves.filter { $0.contentId != nil && $0.mime.hasPrefix("image/") && !$0.isAttachment } }

    /// The parts that make up the text of the message.
    public var body: (plain: BodyPart?, html: BodyPart?) {
        var found: [BodyPart] = []
        collect(&found)
        return (found.first { $0.mime == "text/plain" }, found.first { $0.mime == "text/html" })
    }

    private func collect(_ out: inout [BodyPart]) {
        if mime == "multipart/alternative" {
            // Later alternatives are richer (RFC 2046 section 5.1.4); keep both kinds reachable.
            children.last { $0.mime == "text/html" || $0.isMultipart }?.collect(&out)
            if let plain = children.first(where: { $0.mime == "text/plain" }) { out.append(plain) }
        } else if isMultipart {
            for c in children { c.collect(&out) }
        } else if mime.hasPrefix("text/"), !isAttachment {
            out.append(self)
        }
    }

    /// BODYSTRUCTURE counts the bytes as sent; base64 makes them a third more.
    public var decodedSize: Int64 { encoding == "base64" ? size * 57 / 78 : size }
}

public enum Percent {
    public static func decode(_ s: String) -> [UInt8] {
        let b = Array(s.utf8)
        func hex(_ c: UInt8) -> UInt8? { Character(UnicodeScalar(c)).hexDigitValue.map(UInt8.init) }
        var out: [UInt8] = []
        var i = 0
        while i < b.count {
            if b[i] == UInt8(ascii: "%"), i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) {
                out.append(h * 16 + l)
                i += 3
            } else {
                out.append(b[i])
                i += 1
            }
        }
        return out
    }
}
