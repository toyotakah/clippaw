import Foundation
import CryptoKit

/// Content hashing used for history de-duplication.
enum ContentHash {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Text, links and colors share the same namespace: copying the same string
    /// is the same item regardless of how it was classified.
    static func forText(_ text: String) -> String {
        sha256Hex(Data(("text:" + text).utf8))
    }

    static func forFiles(_ paths: [String]) -> String {
        sha256Hex(Data(("file:" + paths.joined(separator: "\u{0}")).utf8))
    }

    static func forImageData(_ data: Data) -> String {
        var d = Data("image:".utf8)
        d.append(data)
        return sha256Hex(d)
    }
}
