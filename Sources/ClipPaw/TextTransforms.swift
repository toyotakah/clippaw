import Foundation

enum TextTransform: String, CaseIterable, Identifiable {
    case trim
    case removeLineBreaks
    case collapseSpaces
    case uppercase
    case lowercase
    case titleCase
    case sortLines
    case dedupeLines
    case jsonPretty
    case jsonMinify
    case urlEncode
    case urlDecode
    case base64Encode
    case base64Decode
    case markdownQuote
    case markdownList

    var id: String { rawValue }

    /// L10n key for the menu title.
    var titleKey: String { "tf." + rawValue }

    /// Returns nil when the transform cannot be applied (e.g. invalid JSON / Base64).
    func apply(_ s: String) -> String? {
        switch self {
        case .trim:
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .removeLineBreaks:
            return TextTransform.joinLines(s)
        case .collapseSpaces:
            return s.replacingOccurrences(of: "[ \\t\\u3000]+", with: " ", options: .regularExpression)
        case .uppercase:
            return s.uppercased()
        case .lowercase:
            return s.lowercased()
        case .titleCase:
            return s.capitalized
        case .sortLines:
            return TextTransform.lines(s)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .joined(separator: "\n")
        case .dedupeLines:
            var seen = Set<String>()
            return TextTransform.lines(s).filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .jsonPretty:
            return TextTransform.reencodeJSON(s, pretty: true)
        case .jsonMinify:
            return TextTransform.reencodeJSON(s, pretty: false)
        case .urlEncode:
            return s.addingPercentEncoding(withAllowedCharacters: TextTransform.unreserved)
        case .urlDecode:
            return s.removingPercentEncoding
        case .base64Encode:
            return Data(s.utf8).base64EncodedString()
        case .base64Decode:
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            t = t.filter { !$0.isWhitespace }
            let rem = t.count % 4
            if rem > 0 { t += String(repeating: "=", count: 4 - rem) }
            guard let data = Data(base64Encoded: t) else { return nil }
            return String(data: data, encoding: .utf8)
        case .markdownQuote:
            return TextTransform.lines(s).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
        case .markdownList:
            return TextTransform.lines(s)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { "- " + $0 }
                .joined(separator: "\n")
        }
    }

    static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func lines(_ s: String) -> [String] {
        s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    static func isCJK(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x3000...0x9FFF).contains(v)
            || (0xF900...0xFAFF).contains(v)
            || (0xFF00...0xFFEF).contains(v)
            || (0xAC00...0xD7AF).contains(v)
            || (0x20000...0x2FA1F).contains(v)
    }

    /// Joins lines; inserts a space between lines unless either side is CJK
    /// (Japanese text should not gain spaces when unwrapped).
    static func joinLines(_ s: String) -> String {
        let parts = lines(s).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out = ""
        for p in parts {
            if let last = out.last, let first = p.first, !(isCJK(last) || isCJK(first)) {
                out += " "
            }
            out += p
        }
        return out
    }

    static func reencodeJSON(_ s: String, pretty: Bool) -> String? {
        guard let data = s.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        var opts: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        if pretty { opts.insert(.prettyPrinted) }
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: opts) else { return nil }
        return String(data: out, encoding: .utf8)
    }
}

struct TextStats: Equatable {
    var characters: Int
    var words: Int
    var lines: Int

    init(_ s: String) {
        characters = s.count
        var w = 0
        s.enumerateSubstrings(in: s.startIndex..<s.endIndex, options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            w += 1
        }
        words = w
        lines = s.isEmpty ? 0 : TextTransform.lines(s).count
    }
}
