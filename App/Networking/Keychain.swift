import Foundation
import Security

/// Minimal Keychain wrapper for the user's own login credentials.
/// Credentials are stored only on-device, only after a successful login,
/// and are used solely for silent re-login when the Laravel session expires.
enum Keychain {
    private static let service = "com.harry.eudr.credentials"

    static func save(email: String, password: String) {
        save(value: email, account: "email")
        save(value: password, account: "password")
    }

    static func load() -> (email: String, password: String)? {
        guard let email = load(account: "email"),
              let password = load(account: "password"),
              !email.isEmpty, !password.isEmpty else { return nil }
        return (email, password)
    }

    static func clear() {
        delete(account: "email")
        delete(account: "password")
    }

    private static func save(value: String, account: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
