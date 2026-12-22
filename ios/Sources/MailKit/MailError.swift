import Foundation

/// What can go wrong, in words a person can act on. No case ever carries a password or mail text.
public enum MailError: Error, Equatable {
    /// Nothing answered at `host:port`.
    case unreachable(host: String, port: Int, why: String)
    /// The server cannot be talked to privately, so nothing was sent.
    case noStartTls(String)
    case tls(host: String, why: String)
    /// The sign-in was refused; what the server said, if anything.
    case auth(String?)
    /// Reading works and sending does not: a different server or password is the fix.
    case sending(host: String, serverText: String?, why: String)
    /// The server answered NO or BAD.
    case refused(String)
    /// An SMTP reply that was not success. 5xx means trying the same thing again will not help.
    case smtp(code: Int, text: String)
    case closed
    /// The connection dropped after the message was handed over and before the server said it had it.
    case maybeSent
    case unreadable(String)
    case input(String)
    case store(String)
    case noPassword

    /// Worth trying again later without anyone changing anything.
    public var isTemporary: Bool {
        switch self {
        case .unreachable, .closed: return true
        case .smtp(let code, _): return code < 500
        default: return false
        }
    }
    public var isAboutSending: Bool {
        switch self {
        case .sending, .smtp, .maybeSent: return true
        default: return false
        }
    }
}

extension MailError: LocalizedError, CustomStringConvertible {
    public var errorDescription: String? { description }
    public var description: String {
        func said(_ t: String?) -> String? {
            let t = t?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        switch self {
        case .unreachable(let host, let port, let why): return "Could not reach \(host):\(port): \(why)"
        case .noStartTls(let host): return "\(host) does not offer an encrypted connection, so nothing was sent."
        case .tls(let host, let why): return "Secure connection to \(host) failed: \(why). Nothing was sent."
        case .auth(let t):
            guard let t = said(t) else { return "The server didn't accept that sign-in." }
            return "The server didn't accept that sign-in: \(t.hasSuffix(".") ? String(t.dropLast()) : t)."
        case .sending(let host, let t, let why): return "Reading mail works, but the sending server (\(host)) said no: \(why)" + (said(t).map { " (\($0))" } ?? "")
        case .refused(let t): return "The server refused: \(t)"
        case .smtp(let code, let t): return "\(t) (\(code))"
        case .closed: return "The server closed the connection."
        case .maybeSent: return "The connection dropped while this was being sent. It may have gone: look in Sent before you send it again."
        case .unreadable(let t): return "The server's answer could not be read: \(t)"
        case .input(let t): return t
        case .store(let t): return "The mail kept on this device could not be read: \(t)"
        case .noPassword: return "The password for this account is missing. Remove the account and add it again."
        }
    }
}
