import Foundation
import CryptoKit

/// File-based key for history encryption, with owner-only (0600) permissions.
///
/// Earlier versions kept this key in the login keychain, but macOS ties
/// keychain access to the app's code hash — which changes on every rebuild of
/// a self-signed app — so it asked for the login password at every launch.
/// A local key file ends that permanently. FileVault already encrypts the
/// disk at rest; the AES layer on top keeps history unreadable to other
/// users and to anything that copies the history file alone.
enum HistoryKey {
    private static let url = SettingsStore.directory.appendingPathComponent("history.key")

    static func load() -> SymmetricKey {
        if let data = try? Data(contentsOf: url), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        try? data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return key
    }
}
