import Foundation

public struct Endpoint: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var security: Security
    public init(host: String, port: Int, security: Security) {
        self.host = host
        self.port = port
        self.security = security
    }
    public init(_ t: ServerTemplate) { self.init(host: t.host, port: t.port, security: t.security) }
}

public enum MailProtocol: Sendable { case imap, smtp }

public protocol MailStream: AnyObject, Sendable {
    /// At least one byte, or `MailError.closed`.
    func read() async throws -> [UInt8]
    func write(_ bytes: [UInt8]) async throws
    func close()
}

public struct Opened: Sendable {
    public let stream: MailStream
    /// With STARTTLS the server greeted us before the encryption began and will not do so again.
    public let greeted: Bool
    public init(stream: MailStream, greeted: Bool) {
        self.stream = stream
        self.greeted = greeted
    }
}

/// Getting to a server. It hands back a stream that is already encrypted, or an error: there is no way to ask
/// for an unencrypted one, and STARTTLS happens before anything else can be said.
public protocol Connector: Sendable {
    func open(_ to: Endpoint, _ proto: MailProtocol) async throws -> Opened
}

/// Everything said in the clear before STARTTLS: the greeting, "can we encrypt?", "yes". Fed a line at a time so
/// that nothing after the go-ahead is ever read here: it belongs to the encrypted connection.
public struct StartTlsTalk {
    public enum Step: Equatable { case wait, say(String), go, refuse(MailError) }
    private let host: String
    private let proto: MailProtocol
    private var stage = 0
    private var offered = false

    public init(host: String, proto: MailProtocol) {
        self.host = host
        self.proto = proto
    }

    public mutating func heard(_ line: String) -> Step {
        let upper = line.uppercased()
        if proto == .imap {
            if stage == 0 {
                guard upper.hasPrefix("* OK") else { return .refuse(.refused("the server turned the connection away")) }
                stage = 1
                return .say("S1 STARTTLS\r\n")
            }
            guard upper.hasPrefix("S1 ") else { return .wait }
            return upper.hasPrefix("S1 OK") ? .go : .refuse(.noStartTls(host))
        }
        guard line.utf8.count >= 3, let code = Int(line.prefix(3)) else { return .refuse(.unreadable("not a mail server")) }
        let more = line.dropFirst(3).first == "-"
        let text = String(line.dropFirst(4))
        if stage == 1, text.trimmingCharacters(in: .whitespaces).uppercased() == "STARTTLS" { offered = true }
        if more { return .wait }
        switch stage {
        case 0:
            guard code == 220 else { return .refuse(.smtp(code: code, text: text)) }
            stage = 1
            return .say("EHLO [127.0.0.1]\r\n")
        case 1:
            guard code == 250, offered else { return .refuse(.noStartTls(host)) }
            stage = 2
            return .say("STARTTLS\r\n")
        default:
            return code == 220 ? .go : .refuse(.noStartTls(host))
        }
    }
}
