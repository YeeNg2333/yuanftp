import Foundation
import CryptoKit

/// Local AES-GCM encrypted credential vault stored under `~/Library/Application Support/YuanFTP/` with `0600` permissions.
/// Avoids repeated macOS Keychain authorization popups on locally ad-hoc signed builds.
public final class CredentialVault: @unchecked Sendable {
    private let keyURL: URL
    private let vaultURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL? = nil) {
        let dir: URL
        if let directoryURL {
            dir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            dir = appSupport.appendingPathComponent("YuanFTP", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.keyURL = dir.appendingPathComponent(".vault.key")
        self.vaultURL = dir.appendingPathComponent("credentials.enc")
    }

    public func setSecret(_ secret: String, for accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        var dict = loadAllLocked()
        if secret.isEmpty {
            dict.removeValue(forKey: accountID)
        } else {
            dict[accountID] = secret
        }
        saveAllLocked(dict)
    }

    public func getSecret(for accountID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadAllLocked()[accountID]
    }

    public func removeSecret(for accountID: String) {
        lock.lock()
        defer { lock.unlock() }
        var dict = loadAllLocked()
        dict.removeValue(forKey: accountID)
        saveAllLocked(dict)
    }

    private func loadOrCreateKeyLocked() -> SymmetricKey {
        if let existing = try? Data(contentsOf: keyURL), existing.count == 32 {
            return SymmetricKey(data: existing)
        }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        try? raw.write(to: keyURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return key
    }

    private func loadAllLocked() -> [String: String] {
        guard let combined = try? Data(contentsOf: vaultURL) else { return [:] }
        let key = loadOrCreateKeyLocked()
        guard let box = try? AES.GCM.SealedBox(combined: combined),
              let plaintext = try? AES.GCM.open(box, using: key),
              let dict = try? JSONDecoder().decode([String: String].self, from: plaintext) else {
            return [:]
        }
        return dict
    }

    private func saveAllLocked(_ dict: [String: String]) {
        let key = loadOrCreateKeyLocked()
        guard let plaintext = try? JSONEncoder().encode(dict),
              let box = try? AES.GCM.seal(plaintext, using: key),
              let combined = box.combined else {
            return
        }
        try? combined.write(to: vaultURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }
}
