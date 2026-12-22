import Foundation

/// A mail provider and how it is signed in to. The table is written from the Android app's by
/// `scripts/port-providers.py`; what may be offered here follows `mail-core/discovery/SignIn.kt`.
public struct ProviderPreset: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let domains: [String]
    /// MX host suffixes that identify a custom domain hosted here (Google Workspace, Microsoft 365...).
    public let mxSuffixes: [String]
    public let imap: ServerTemplate?
    public let smtp: ServerTemplate?
    /// Sign-in methods, best first.
    public let auth: [AuthKind]
    public let oauthProvider: String?
    public let appPasswordUrl: String?
    public let setupSteps: [String]
    public let usernameIsLocalPart: Bool
    public let supported: Bool
    public let unsupportedReason: String?

    /// The secret this app can sign in with: an app password or a password, over IMAP and SMTP. Signing in on
    /// Google's or Microsoft's own page, and JMAP tokens, are not in this app.
    public var signInWith: AuthKind? {
        guard supported, imap != nil else { return nil }
        return auth.first { $0 == .appPassword || $0 == .password }
    }

    /// Why this provider cannot be added, or nil when it can.
    public var unavailable: String? {
        if !supported { return unsupportedReason ?? "\(name) doesn't allow other mail apps." }
        if signInWith != nil { return nil }
        if oauthProvider == "microsoft" {
            return "Microsoft lets mail apps in only through its own sign-in page, and this version of the app isn't registered with Microsoft yet. \(name) accounts can't be added for now."
        }
        return "\(name) accepts only a sign-in method this app doesn't have, so the account can't be added for now."
    }

    /// The provider's instructions that apply here: steps about an API token are no use without JMAP.
    public var steps: [String] {
        guard auth.contains(.apiToken) else { return setupSteps }
        return setupSteps.filter { !$0.contains("API token") }.map { s in
            guard s.hasPrefix("Or ") else { return s }
            let rest = s.dropFirst(3)
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
    }

    public func username(for email: String) -> String {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard usernameIsLocalPart, let at = e.firstIndex(of: "@") else { return e }
        return String(e[..<at])
    }
}

public enum Providers {
    public static func byId(_ id: String) -> ProviderPreset? { all.first { $0.id == id } }

    /// The well-known ones first.
    public static let inOrder: [ProviderPreset] = featuredIds.compactMap(byId) + all.filter { !featuredIds.contains($0.id) }

    public static func forDomain(_ domain: String) -> ProviderPreset? {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.first { $0.domains.contains(d) }
    }
    public static func forEmail(_ email: String) -> ProviderPreset? {
        email.lastIndex(of: "@").flatMap { forDomain(String(email[email.index(after: $0)...])) }
    }
    /// Most specific MX suffix wins (mail.protection.outlook.com before outlook.com).
    public static func forMx(_ host: String) -> ProviderPreset? {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        return all.flatMap { p in p.mxSuffixes.map { ($0, p) } }.sorted { $0.0.count > $1.0.count }.first { h == $0.0 || h.hasSuffix("." + $0.0) }?.1
    }

    /// Google prints app passwords as "abcd efgh ijkl mnop"; pasted with its spaces it is refused.
    public static func cleanSecret(_ raw: String, _ auth: AuthKind) -> String {
        guard auth == .appPassword else { return raw }
        let joined = raw.filter { !$0.isWhitespace }
        return joined.count == 16 ? joined : raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One or two sentences a person can act on, for a sign-in that did not work.
    public static func explain(_ e: Error, _ preset: ProviderPreset?, _ auth: AuthKind) -> String {
        guard let e = e as? MailError else { return "That didn't work: \(e.localizedDescription)" }
        guard case .auth = e else { return e.description }
        if auth == .appPassword { return "\(e) Check that this is the app password, not your usual one, and that it was copied whole." }
        if preset?.setupSteps.isEmpty == false { return "\(e) Check the password, and the steps above." }
        return "\(e) Check the address and password. Some providers want an app password for mail apps instead."
    }
}
