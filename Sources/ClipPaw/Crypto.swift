import Foundation
import CryptoKit
import Security

/// Storage key management. The 256-bit AES key lives in the login Keychain
/// (generic password). If the Keychain is unusable (e.g. denied), a 0600 key
/// file in Application Support is used as a fallback so the app keeps working.
enum KeyStore {
    static let service = "app.clippaw.mac"
    static let account = "storage-key-v1"

    private static var fallbackURL: URL { AppPaths.support.appendingPathComponent(".storage-key") }

    /// Result of obtaining the storage key. `.unavailable` means a key may
    /// exist but could not be read (Keychain denied/locked, corrupt item):
    /// the caller must NOT generate a replacement key or overwrite the
    /// encrypted data, or the existing history/snippets become unreadable.
    enum LoadResult {
        case key(SymmetricKey)
        case unavailable(OSStatus)
    }

    private static func readKeychain() -> (status: OSStatus, key: SymmetricKey?) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data, data.count == 32 {
            return (status, SymmetricKey(data: data))
        }
        return (status, nil)
    }

    static func loadOrCreateKey() -> LoadResult {
        let (status, existing) = readKeychain()
        if let existing { return .key(existing) }

        // A previous run may have fallen back to the key file. A readable
        // fallback key is safe to use even if the Keychain read failed.
        if let fileKey = readFallbackKey() { return .key(fileKey) }

        // Only a definite "no such item" (and no fallback file at all)
        // means first run. Any other failure — denied, locked, corrupt
        // item, unreadable fallback file — keeps the data untouched.
        let fallbackExists = FileManager.default.fileExists(atPath: fallbackURL.path)
        guard status == errSecItemNotFound, !fallbackExists else {
            NSLog("ClipPaw: storage key unavailable (status \(status), fallback file \(fallbackExists)); keeping existing data untouched")
            return .unavailable(status)
        }

        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrLabel as String: "ClipPaw storage key",
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess { return .key(key) }
        if addStatus == errSecDuplicateItem, let raced = readKeychain().key {
            return .key(raced)
        }
        NSLog("ClipPaw: SecItemAdd failed (\(addStatus)); using fallback key file")
        if writeFallbackKey(keyData) { return .key(key) }
        return .unavailable(addStatus)
    }

    private static func readFallbackKey() -> SymmetricKey? {
        guard let data = try? Data(contentsOf: fallbackURL), data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    @discardableResult
    private static func writeFallbackKey(_ data: Data) -> Bool {
        do {
            try data.write(to: fallbackURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackURL.path)
            return true
        } catch {
            NSLog("ClipPaw: failed to write fallback key: \(error)")
            return false
        }
    }
}

enum EncryptedFile {
    enum Failure: Error { case sealFailed }

    static func write(_ data: Data, to url: URL, key: SymmetricKey) throws {
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else { throw Failure.sealFailed }
        try combined.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(from url: URL, key: SymmetricKey) throws -> Data {
        let data = try Data(contentsOf: url)
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: key)
    }
}
