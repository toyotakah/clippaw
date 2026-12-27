import Foundation

/// `{{name}}` placeholder parsing and filling for snippets.
enum Placeholders {
    static let builtins: Set<String> = ["date", "time", "clipboard"]

    struct Token: Equatable {
        var name: String
        var range: Range<String.Index>
    }

    /// All well-formed tokens in order of appearance.
    static func tokens(in text: String) -> [Token] {
        var result: [Token] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let open = text.range(of: "{{", range: searchStart..<text.endIndex) {
            guard let close = text.range(of: "}}", range: open.upperBound..<text.endIndex) else { break }
            let rawName = text[open.upperBound..<close.lowerBound]
            let name = rawName.trimmingCharacters(in: .whitespaces)
            let valid = !name.isEmpty
                && !name.contains("{") && !name.contains("}")
                && !name.contains("\n") && name.count <= 64
            if valid {
                result.append(Token(name: name, range: open.lowerBound..<close.upperBound))
                searchStart = close.upperBound
            } else {
                // Skip past the first "{" so "{{{x}}" still finds "{{x}}".
                searchStart = text.index(after: open.lowerBound)
            }
        }
        return result
    }

    /// Unique placeholder names in order of first appearance.
    static func names(in text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in tokens(in: text) where !seen.contains(t.name) {
            seen.insert(t.name)
            out.append(t.name)
        }
        return out
    }

    /// Names the user must fill in (excludes built-ins, case-insensitively).
    static func customNames(in text: String) -> [String] {
        names(in: text).filter { !builtins.contains($0.lowercased()) }
    }

    static func hasPlaceholders(_ text: String) -> Bool { !tokens(in: text).isEmpty }

    static func dateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// Replace every token. Built-ins are resolved from `now` / `clipboard`;
    /// custom names come from `values`. A custom name with no value (the
    /// multi-paste / drag paths, where no form is shown) is left as-is
    /// instead of silently becoming an empty string; the form passes an
    /// explicit empty string when the user leaves a field blank.
    static func fill(_ text: String, values: [String: String], now: Date = Date(), clipboard: String = "") -> String {
        let toks = tokens(in: text)
        if toks.isEmpty { return text }
        var out = ""
        var cursor = text.startIndex
        for t in toks {
            out += text[cursor..<t.range.lowerBound]
            switch t.name.lowercased() {
            case "date" where values[t.name] == nil: out += dateString(now)
            case "time" where values[t.name] == nil: out += timeString(now)
            case "clipboard" where values[t.name] == nil: out += clipboard
            default: out += values[t.name] ?? String(text[t.range])
            }
            cursor = t.range.upperBound
        }
        out += text[cursor..<text.endIndex]
        return out
    }
}
