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

    static func loadOrCreateKey() -> SymmetricKey {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let data = out as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }

        // A previous run may have fallen back to the key file.
        if let fileKey = readFallbackKey() { return fileKey }

        if status == errSecItemNotFound {
            let key = SymmetricKey(size: .bits256)
            let keyData = key.withUnsafeBytes { Data($0) }
            query.removeValue(forKey: kSecReturnData as String)
            query.removeValue(forKey: kSecMatchLimit as String)
            query[kSecValueData as String] = keyData
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            query[kSecAttrLabel as String] = "ClipPaw storage key"
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            if addStatus == errSecSuccess { return key }
            NSLog("ClipPaw: SecItemAdd failed (\(addStatus)); using fallback key file")
            writeFallbackKey(keyData)
            return key
        }

        NSLog("ClipPaw: SecItemCopyMatching failed (\(status)); using fallback key file")
        let key = SymmetricKey(size: .bits256)
        writeFallbackKey(key.withUnsafeBytes { Data($0) })
        return key
    }

    private static func readFallbackKey() -> SymmetricKey? {
        guard let data = try? Data(contentsOf: fallbackURL), data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    private static func writeFallbackKey(_ data: Data) {
        do {
            try data.write(to: fallbackURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackURL.path)
        } catch {
            NSLog("ClipPaw: failed to write fallback key: \(error)")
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
