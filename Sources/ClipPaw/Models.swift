import Foundation

// Pure model types. No AppKit imports here so they stay unit-testable.

enum ClipKind: String, Codable, CaseIterable {
    case text, link, image, file, color
}

struct ClipItem: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: ClipKind
    /// Payload for text / link / color items.
    var text: String?
    /// File name (not path) inside the images directory.
    var imageFile: String?
    var imageWidth: Int?
    var imageHeight: Int?
    /// Absolute paths for file items.
    var filePaths: [String]?
    var ocrText: String?
    var linkTitle: String?
    /// File name inside the favicons directory (link items).
    var faviconFile: String?
    var sourceAppName: String?
    var sourceBundleID: String?
    var createdAt: Date
    var updatedAt: Date
    var pinned: Bool
    var contentHash: String

    init(id: UUID = UUID(),
         kind: ClipKind,
         text: String? = nil,
         imageFile: String? = nil,
         imageWidth: Int? = nil,
         imageHeight: Int? = nil,
         filePaths: [String]? = nil,
         sourceAppName: String? = nil,
         sourceBundleID: String? = nil,
         date: Date = Date(),
         pinned: Bool = false,
         contentHash: String) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFile = imageFile
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.filePaths = filePaths
        self.ocrText = nil
        self.linkTitle = nil
        self.faviconFile = nil
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.createdAt = date
        self.updatedAt = date
        self.pinned = pinned
        self.contentHash = contentHash
    }

    /// Everything the panel search should match against.
    var searchableText: String {
        var parts: [String] = []
        if let text { parts.append(text) }
        if let ocrText { parts.append(ocrText) }
        if let linkTitle { parts.append(linkTitle) }
        if let filePaths { parts.append(contentsOf: filePaths) }
        if let sourceAppName { parts.append(sourceAppName) }
        return parts.joined(separator: "\n")
    }

    /// Short preview shown in rows.
    var previewText: String {
        switch kind {
        case .text, .color:
            return ClipItem.condense(text ?? "")
        case .link:
            if let linkTitle, !linkTitle.isEmpty {
                return linkTitle + "\n" + (text ?? "")
            }
            return text ?? ""
        case .image:
            if let ocrText, !ocrText.isEmpty { return ClipItem.condense(ocrText) }
            return ""
        case .file:
            let paths = filePaths ?? []
            let names = paths.map { ($0 as NSString).lastPathComponent }
            return names.joined(separator: ", ")
        }
    }

    static func condense(_ s: String, limit: Int = 400) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= limit { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}

enum ClipClassifier {
    /// Decides how a copied string is shown: hex colors → .color,
    /// a single http(s) URL → .link, everything else → .text.
    static func kind(for text: String) -> ClipKind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ColorParser.isHexColorText(t) { return .color }
        if isWebURL(t) { return .link }
        return .text
    }

    static func isWebURL(_ t: String) -> Bool {
        guard !t.isEmpty, !t.contains(where: { $0.isWhitespace }),
              let url = URL(string: t),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }
}

/// Anything that can be merged by id + updatedAt (snippet sync).
protocol SyncRecord {
    var id: UUID { get }
    var updatedAt: Date { get }
}

struct Snippet: Codable, Identifiable, Equatable, SyncRecord {
    var id: UUID
    var name: String
    var folder: String
    var text: String
    /// File name inside the images directory (image snippets).
    var imageFile: String?
    var createdAt: Date
    var updatedAt: Date
    /// Tombstone so deletions propagate through sync.
    var isDeleted: Bool

    init(id: UUID = UUID(), name: String, folder: String = "", text: String,
         imageFile: String? = nil, date: Date = Date()) {
        self.id = id
        self.name = name
        self.folder = folder
        self.text = text
        self.imageFile = imageFile
        self.createdAt = date
        self.updatedAt = date
        self.isDeleted = false
    }

    var searchableText: String { [name, folder, text].joined(separator: "\n") }
}

/// Portable snippet representation (import/export + iCloud file). Images are
/// embedded as PNG data (base64 in JSON).
struct SnippetTransfer: Codable, Equatable, SyncRecord {
    var id: UUID
    var name: String
    var folder: String
    var text: String
    var imagePNG: Data?
    var createdAt: Date
    var updatedAt: Date
    var isDeleted: Bool
}

struct SnippetArchive: Codable {
    var version: Int
    var exportedAt: Date
    var snippets: [SnippetTransfer]

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

enum SyncMerge {
    /// Merge two record lists by id; the record with the newer `updatedAt` wins.
    /// On ties the local record wins. Output order: local order first, then new remote records.
    static func merge<T: SyncRecord>(local: [T], remote: [T]) -> [T] {
        var remoteByID: [UUID: T] = [:]
        for r in remote {
            if let existing = remoteByID[r.id], existing.updatedAt >= r.updatedAt { continue }
            remoteByID[r.id] = r
        }
        var result: [T] = []
        var seen = Set<UUID>()
        for l in local where !seen.contains(l.id) {
            seen.insert(l.id)
            if let r = remoteByID[l.id], r.updatedAt > l.updatedAt {
                result.append(r)
            } else {
                result.append(l)
            }
        }
        for r in remote where !seen.contains(r.id) {
            seen.insert(r.id)
            if let best = remoteByID[r.id] { result.append(best) }
        }
        return result
    }
}
