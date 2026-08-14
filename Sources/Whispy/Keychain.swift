import Foundation
import Security
import CryptoKit

/// Minimal Keychain wrapper used to hold the AES key that encrypts dictation
/// history on disk.
enum Keychain {
    private static let service = "com.stefanoswald.whispy"
    // v2: the v1 item was created by an ad-hoc-signed build, so properly
    // signed builds triggered keychain password prompts on every launch.
    // A fresh item created by the stable-signed app is silently readable.
    private static let account = "history-encryption-key-v2"

    static func historyKey() -> SymmetricKey {
        if let existing = readKeyData() {
            return SymmetricKey(data: existing)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        storeKeyData(data)
        return key
    }

    private static func readKeyData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return data
    }

    private static func storeKeyData(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }
}
