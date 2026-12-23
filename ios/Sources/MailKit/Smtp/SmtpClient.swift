import Foundation

/// Sending: RFC 5321 submission over TLS from the first byte (465) or after STARTTLS (587).
/// Port of `mail-core/smtp/SmtpClient.kt`.
public final class SmtpClient: @unchecked Sendable {
    private let stream: MailStream
    private let host: String
    private var buffer: [UInt8] = []
    private var extensions: [String] = []

    private struct Reply {
        let code: Int
        let lines: [String]
        var text: String { lines.joined(separator: " ") }
        @discardableResult
        func expect(_ code: Int) throws -> Reply {
            guard self.code == code else { throw MailError.smtp(code: self.code, text: text) }
            return self
        }
    }

    public static func connect(_ connector: Connector, _ to: Endpoint) async throws -> SmtpClient {
        try await SmtpClient(connector.open(to, .smtp), host: to.host)
    }

    public init(_ opened: Opened, host: String) async throws {
        stream = opened.stream
        self.host = host
        if !opened.greeted { try await read().expect(220) }
        extensions = try await command("EHLO [127.0.0.1]").expect(250).lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
    }

    deinit { stream.close() }

    private func offer(_ name: String) -> String? {
        extensions.first { $0 == name || $0.hasPrefix(name + " ") }.map { String($0.dropFirst(name.count)).trimmingCharacters(in: .whitespaces) }
    }

    public func login(user: String, password: String) async throws {
        let offered = (offer("AUTH") ?? "").split(separator: " ")
        func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
        let reply: Reply
        if offered.contains("PLAIN") || offered.isEmpty {
            reply = try await command("AUTH PLAIN " + b64("\0\(user)\0\(password)"))
        } else if offered.contains("LOGIN") {
            try await command("AUTH LOGIN").expect(334)
            try await command(b64(user)).expect(334)
            reply = try await command(b64(password))
        } else {
            throw MailError.auth("\(host) takes no password for sending")
        }
        guard reply.code == 235 else { throw MailError.auth(reply.text) }
    }

    /// One message to everyone it is for. If the server turns one recipient down nothing is sent: a message that
    /// quietly skipped someone is worse than one that visibly failed.
    public func send(from: String, to recipients: [String], message: [UInt8]) async throws {
        guard !recipients.isEmpty else { throw MailError.input("There is nobody to send this to.") }
        if let limit = offer("SIZE").flatMap({ Int($0) }), limit > 0, message.count > limit {
            throw MailError.smtp(code: 552, text: "This message is \(message.count / 1024) KB and \(host) accepts at most \(limit / 1024) KB")
        }
        let everyone = [from] + recipients
        let foreign = everyone.contains { $0.utf8.contains { $0 > 126 } }
        if foreign, offer("SMTPUTF8") == nil { throw MailError.smtp(code: 553, text: "\(host) cannot send to an address with these letters in it") }
        guard !everyone.contains(where: { $0.unicodeScalars.contains { "<> \r\n".unicodeScalars.contains($0) } }) else { throw MailError.input("One of the addresses isn't one.") }
        var params = ""
        if offer("SIZE") != nil { params += " SIZE=\(message.count)" }
        if message.contains(where: { $0 > 127 }), offer("8BITMIME") != nil { params += " BODY=8BITMIME" }
        if foreign { params += " SMTPUTF8" }
        try await command("MAIL FROM:<\(from)>\(params)").expect(250)
        for r in recipients {
            let reply = try await command("RCPT TO:<\(r)>")
            guard reply.code == 250 || reply.code == 251 else {
                _ = try? await command("RSET")
                throw MailError.smtp(code: reply.code, text: "\(r) was refused: \(reply.text)")
            }
        }
        try await command("DATA").expect(354)
        let answer: Reply
        do {
            try await stream.write(Self.dotStuff(message) + Array(".\r\n".utf8))
            answer = try await read()
        } catch { throw MailError.maybeSent }
        try answer.expect(250)
    }

    public func quit() async {
        _ = try? await command("QUIT")
        stream.close()
    }

    @discardableResult
    private func command(_ line: String) async throws -> Reply {
        try await stream.write(Array((line + "\r\n").utf8))
        return try await read()
    }

    private func read() async throws -> Reply {
        var lines: [String] = []
        while true {
            let line = try await self.line()
            guard let code = Int(line.prefix(3)) else { throw MailError.unreadable("not a sending server's reply") }
            lines.append(String(line.dropFirst(4)))
            if line.dropFirst(3).first != "-" { return Reply(code: code, lines: lines) }
        }
    }

    private func line() async throws -> String {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer.removeSubrange(...end)
                return line
            }
            if buffer.count > 1 << 20 { throw MailError.unreadable("an over-long line") }
            buffer += try await stream.read()
        }
    }

    /// CRLF line ends, and a second dot before a line that starts with one (RFC 5321 section 4.5.2).
    static func dotStuff(_ message: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(message.count + 64)
        var start = true
        var i = 0
        while i < message.count {
            let b = message[i]
            if start, b == 46 { out.append(46) }
            if b == 13 || b == 10 {
                out += [13, 10]
                if b == 13, i + 1 < message.count, message[i + 1] == 10 { i += 1 }
                start = true
            } else {
                out.append(b)
                start = false
            }
            i += 1
        }
        if !start { out += [13, 10] }
        return out
    }
}
