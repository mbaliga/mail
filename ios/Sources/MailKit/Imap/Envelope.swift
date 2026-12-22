import Foundation

/// RFC 3501 ENVELOPE, decoded. Port of `Envelope` (mail-core/imap/FetchModel.kt).
public struct Envelope: Equatable, Sendable {
    public var date: Date?
    public var subject: String
    public var from: [EmailAddress]
    public var sender: [EmailAddress]
    public var replyTo: [EmailAddress]
    public var to: [EmailAddress]
    public var cc: [EmailAddress]
    public var bcc: [EmailAddress]
    public var inReplyTo: String?
    public var messageId: String?

    public init(date: Date? = nil, subject: String = "", from: [EmailAddress] = [], sender: [EmailAddress] = [], replyTo: [EmailAddress] = [], to: [EmailAddress] = [], cc: [EmailAddress] = [], bcc: [EmailAddress] = [], inReplyTo: String? = nil, messageId: String? = nil) {
        self.date = date
        self.subject = subject
        self.from = from
        self.sender = sender
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.inReplyTo = inReplyTo
        self.messageId = messageId
    }

    public static func parse(_ v: ImapValue) -> Envelope? {
        let f = v.items
        guard f.count >= 10 else { return nil }
        let subject = f[1].text.map {
            EncodedWords.decode($0)
                .components(separatedBy: CharacterSet(charactersIn: "\r\n\t"))
                .filter { !$0.isEmpty }.joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
        } ?? ""
        return Envelope(
            date: f[0].text.flatMap(MailDates.parse),
            subject: subject,
            from: addresses(f[2]), sender: addresses(f[3]), replyTo: addresses(f[4]),
            to: addresses(f[5]), cc: addresses(f[6]), bcc: addresses(f[7]),
            inReplyTo: f[8].text.flatMap { MessageIds.parse($0).first },
            messageId: f[9].text.flatMap { MessageIds.parse($0).first }
        )
    }

    /// `((name adl mailbox host) ...)`; host NIL marks an RFC 2822 group start/end, which we skip.
    private static func addresses(_ v: ImapValue) -> [EmailAddress] {
        v.items.compactMap { a in
            let p = a.items
            guard p.count >= 4, let mailbox = p[2].text, let host = p[3].text else { return nil }
            let name = p[0].text.map { EncodedWords.decode($0).trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            return EmailAddress(address: "\(mailbox)@\(host)", name: name)
        }
    }
}

public enum MessageIds {
    /// Every `<id>` in a header value, brackets removed.
    public static func parse(_ raw: String) -> [String] {
        var out = [String]()
        var rest = Substring(raw)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let id = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !id.isEmpty { out.append(id) }
            rest = rest[rest.index(after: close)...]
        }
        return out
    }
}

public enum MailDates {
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let zones = ["EST": -5, "EDT": -4, "CST": -6, "CDT": -5, "MST": -7, "MDT": -6, "PST": -8, "PDT": -7]

    /// RFC 5322 dates. Tolerates a missing or wrong weekday, a trailing `(UTC)` comment, no seconds, two-digit years
    /// and the common zone names.
    public static func parse(_ raw: String) -> Date? {
        var s = Substring(raw)
        if let p = s.firstIndex(of: "(") { s = s[..<p] }
        if let c = s.firstIndex(of: ",") { s = s[s.index(after: c)...] }
        let parts = s.split(whereSeparator: { $0.isWhitespace })
        guard parts.count >= 4, let day = Int(parts[0]), let month = months.firstIndex(where: { parts[1].lowercased().hasPrefix($0) }), var year = Int(parts[2]) else { return nil }
        if parts[2].count <= 2 { year += year < 50 ? 2000 : 1900 }
        let t = parts[3].split(separator: ":").compactMap { Int($0) }
        guard t.count >= 2 else { return nil }
        var offset = 0
        if parts.count > 4 {
            let z = String(parts[4])
            if z.count == 5, let n = Int(z.dropFirst()), z.hasPrefix("+") || z.hasPrefix("-") { offset = (z.hasPrefix("-") ? -1 : 1) * (n / 100 * 3600 + n % 100 * 60) } else { offset = (zones[z.uppercased()] ?? 0) * 3600 }
        }
        // Days since 1970 (Howard Hinnant's days_from_civil).
        let m = month + 1
        let y = m <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + day - 1
        let days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
        return Date(timeIntervalSince1970: Double(days * 86400 + t[0] * 3600 + t[1] * 60 + (t.count > 2 ? t[2] : 0) - offset))
    }

    /// IMAP's INTERNALDATE, "17-Jul-1996 02:44:25 -0700".
    public static func parseInternal(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard let space = s.firstIndex(of: " ") else { return nil }
        return parse(s[..<space].replacingOccurrences(of: "-", with: " ") + s[space...])
    }

    private static func format(_ d: Date, _ pattern: String, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: d)
    }
    /// The Date header of an outgoing message.
    public static func header(_ d: Date, in zone: TimeZone) -> String { format(d, "EEE, d MMM yyyy HH:mm:ss Z", zone) }
    /// "Tue 3 Nov 2026 at 14:05", for the line above a quoted message.
    public static func quote(_ d: Date, in zone: TimeZone) -> String { format(d, "EEE d MMM yyyy 'at' HH:mm", zone) }
}
