import Foundation
import MailKit
import Security

/// Passwords live only in the Keychain, on this device, readable while it is unlocked, never synced or backed up to
/// another one (kSecAttrAccessibleWhenUnlockedThisDeviceOnly). The counterpart of security/KeystoreSecret on Android.
struct Keychain: SecretStore {
    private let service = "com.asoc.youvegotmail.secrets"

    private func item(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    private func failed(_ status: OSStatus) -> MailError { .store("the Keychain would not do it (\(status))") }

    func put(_ account: String, _ password: String) throws {
        try remove(account)
        var add = item(account)
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw failed(status) }
    }

    func get(_ account: String) throws -> String? {
        var q = item(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let d = out as? Data else { throw failed(status) }
        return String(data: d, encoding: .utf8)
    }

    func remove(_ account: String) throws {
        let status = SecItemDelete(item(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failed(status) }
    }

    /// The Keychain outlives the app: what an earlier installation left has no account to belong to any more.
    func keepOnly(_ accounts: [String]) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let all = out as? [[String: Any]] else { return }
        for case let id as String in all.map({ $0[kSecAttrAccount as String] as Any }) where !accounts.contains(id) { try? remove(id) }
    }
}
