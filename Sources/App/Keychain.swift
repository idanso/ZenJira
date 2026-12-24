#if canImport(AppKit)
import Foundation
import Security

/// The Jira token, kept in the macOS login Keychain.
enum Keychain {
    private static func query(_ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "jira2tab", kSecAttrAccount as String: host]
    }

    static func token(for host: String) -> String? {
        // The picture run on the build server has nobody to answer the Keychain's question.
        if host == "localhost" { return ProcessInfo.processInfo.environment["JIRA2TAB_TEST_TOKEN"] }
        var q = query(host)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Returns false if the Keychain refused.
    static func save(_ token: String, for host: String) -> Bool {
        SecItemDelete(query(host) as CFDictionary)
        var q = query(host)
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrLabel as String] = "jira2tab (\(host))"
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ host: String) { SecItemDelete(query(host) as CFDictionary) }
}
#endif
