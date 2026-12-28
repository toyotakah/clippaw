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
    /// Deterministic serialization of the content (excluding `updatedAt`)
    /// used to break `updatedAt` ties the same way on every device, so
    /// two devices that edited in the same instant converge instead of
    /// each keeping its own copy forever.
    var tieBreakKey: String { get }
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
    /// Manual position within its folder (smaller = earlier). Optional so
    /// data written before manual ordering existed still decodes; nil
    /// snippets display after ordered ones, sorted by name, until
    /// `SnippetOrdering.materialized` assigns them a position.
    var sortOrder: Double?

    init(id: UUID = UUID(), name: String, folder: String = "", text: String,
         imageFile: String? = nil, date: Date = Date(), sortOrder: Double? = nil) {
        self.id = id
        self.name = name
        self.folder = folder
        self.text = text
        self.imageFile = imageFile
        self.createdAt = date
        self.updatedAt = date
        self.isDeleted = false
        self.sortOrder = sortOrder
    }

    var searchableText: String { [name, folder, text].joined(separator: "\n") }

    var tieBreakKey: String {
        [name, folder, text, imageFile ?? "", isDeleted ? "1" : "0",
         sortOrder.map { String($0) } ?? "",
         String(createdAt.timeIntervalSince1970)]
            .joined(separator: "\u{1F}")
    }
}

/// Display ordering for snippets: folder first (manual folder order when
/// set, else folder name), then the manual `sortOrder` within the folder.
/// Snippets without a `sortOrder` (legacy data) come after ordered ones in
/// the same folder, sorted by name.
enum SnippetOrdering {
    /// Gap between neighbouring positions; moves insert between existing
    /// values, so only the moved snippet needs a new position.
    static let step = 1024.0

    static func areInOrder(_ a: Snippet, _ b: Snippet, folderOrder: [String] = []) -> Bool {
        if a.folder != b.folder {
            return FolderOrdering.areInOrder(a.folder, b.folder, order: folderOrder)
        }
        switch (a.sortOrder, b.sortOrder) {
        case let (x?, y?) where x != y:
            return x < y
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            break
        }
        let byName = a.name.localizedStandardCompare(b.name)
        if byName != .orderedSame { return byName == .orderedAscending }
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return a.id.uuidString < b.id.uuidString
    }

    static func sorted(_ snippets: [Snippet], folderOrder: [String] = []) -> [Snippet] {
        snippets.sorted { areInOrder($0, $1, folderOrder: folderOrder) }
    }

    /// Gives every snippet lacking a position one, preserving the current
    /// display order: unordered snippets are appended after the ordered
    /// ones in their folder, in name order. Tombstones are left alone.
    static func materialized(_ snippets: [Snippet]) -> [Snippet] {
        var result = snippets
        let folders = Set(result.filter { !$0.isDeleted && $0.sortOrder == nil }.map { $0.folder })
        for folder in folders {
            let inFolder = result.indices.filter { result[$0].folder == folder && !result[$0].isDeleted }
            var next = (inFolder.compactMap { result[$0].sortOrder }.max() ?? -step) + step
            for i in inFolder.filter({ result[$0].sortOrder == nil })
                .sorted(by: { areInOrder(result[$0], result[$1]) }) {
                result[i].sortOrder = next
                next += step
            }
        }
        return result
    }

    /// Position for a snippet appended at the end of a folder list that is
    /// already in display order.
    static func nextOrder(after list: [Snippet]) -> Double {
        (list.compactMap { $0.sortOrder }.max() ?? -step) + step
    }

    /// The folder list after a drag (SwiftUI `onMove` semantics: `destination`
    /// is the index in the original list before which the moved items land).
    static func moved(_ list: [Snippet], from offsets: IndexSet, to destination: Int) -> [Snippet] {
        let moving = offsets.sorted().compactMap { list.indices.contains($0) ? list[$0] : nil }
        guard !moving.isEmpty else { return list }
        let movingIDs = Set(moving.map { $0.id })
        var remaining = list.filter { !movingIDs.contains($0.id) }
        let insertion = destination - offsets.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: min(max(insertion, 0), remaining.count))
        return remaining
    }

    /// Positions for `count` items inserted between two neighbours
    /// (nil = the edge of the list). Returns nil when the gap between the
    /// neighbours is too small to subdivide; the caller renumbers instead.
    static func orders(count: Int, after prev: Double?, before next: Double?) -> [Double]? {
        guard count > 0 else { return [] }
        switch (prev, next) {
        case (nil, nil):
            return (0..<count).map { Double($0) * step }
        case let (p?, nil):
            return (1...count).map { p + Double($0) * step }
        case let (nil, n?):
            return (0..<count).map { n - Double(count - $0) * step }
        case let (p?, n?):
            let gap = n - p
            guard gap > 1e-9 else { return nil }
            let result = (1...count).map { p + gap * Double($0) / Double(count + 1) }
            // A gap barely above the threshold can round back onto a
            // neighbour; only accept positions strictly inside it.
            guard result.allSatisfy({ $0 > p && $0 < n }),
                  zip(result, result.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
            return result
        }
    }

    /// New positions after a move, as snippet id → position. Normally only
    /// the moved snippets change. When the neighbours they land between are
    /// tied (e.g. two Macs appended at the same position before syncing),
    /// the window widens to include those neighbours — never the whole
    /// folder unless the whole folder is tied. `final` is the folder list
    /// in its new order, with every snippet already positioned.
    static func positionAssignments(final: [Snippet], movingIDs: Set<UUID>) -> [UUID: Double] {
        guard final.allSatisfy({ $0.sortOrder != nil }) else {
            return Dictionary(uniqueKeysWithValues:
                renumbered(final).map { ($0.id, $0.sortOrder ?? 0) })
        }
        guard let insertion = final.firstIndex(where: { movingIDs.contains($0.id) }) else { return [:] }
        var start = insertion
        var end = insertion + movingIDs.count
        while true {
            let prev = start > 0 ? final[start - 1].sortOrder : nil
            let next = end < final.count ? final[end].sortOrder : nil
            if let orders = orders(count: end - start, after: prev, before: next) {
                return Dictionary(uniqueKeysWithValues:
                    zip(final[start..<end], orders).map { ($0.id, $1) })
            }
            if start == 0 && end == final.count {
                // Whole folder tied: renumber it outright.
                return Dictionary(uniqueKeysWithValues:
                    renumbered(final).map { ($0.id, $0.sortOrder ?? 0) })
            }
            if start > 0 { start -= 1 }
            if end < final.count { end += 1 }
        }
    }

    /// Evenly spaced positions for a whole folder list, in list order.
    static func renumbered(_ list: [Snippet]) -> [Snippet] {
        list.enumerated().map { i, s in
            var s = s
            s.sortOrder = Double(i) * step
            return s
        }
    }
}

/// Manual ordering of the snippet folders themselves. The order is a list
/// of folder names ("" = No Folder may be included); folders not in the
/// list come after the listed ones in name order, except that an unlisted
/// "" keeps its traditional first place. An empty order means "not set"
/// and reproduces the legacy display order exactly (No Folder first, then
/// name order).
enum FolderOrdering {
    /// Drops duplicate names, keeping the first occurrence.
    static func normalized(_ order: [String]) -> [String] {
        var seen = Set<String>()
        return order.filter { seen.insert($0).inserted }
    }

    static func areInOrder(_ a: String, _ b: String, order: [String]) -> Bool {
        if !order.isEmpty {
            let rankA = order.firstIndex(of: a)
            let rankB = order.firstIndex(of: b)
            switch (rankA, rankB) {
            case let (x?, y?):
                return x < y
            case (_?, nil):
                // An unlisted No Folder still comes first.
                return b != ""
            case (nil, _?):
                return a == ""
            case (nil, nil):
                break
            }
        }
        return a.localizedStandardCompare(b) == .orderedAscending
    }

    /// `folders` (duplicates dropped) in display order for the given
    /// manual order.
    static func ordered(_ folders: [String], order: [String]) -> [String] {
        normalized(folders).sorted { areInOrder($0, $1, order: order) }
    }

    /// The folder list after a drag (SwiftUI `onMove` semantics, as in
    /// `SnippetOrdering.moved`).
    static func moved(_ list: [String], from offsets: IndexSet, to destination: Int) -> [String] {
        let moving = offsets.sorted().compactMap { list.indices.contains($0) ? list[$0] : nil }
        guard !moving.isEmpty else { return list }
        var remaining = list
        for i in offsets.sorted(by: >) where remaining.indices.contains(i) {
            remaining.remove(at: i)
        }
        let insertion = destination - offsets.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: min(max(insertion, 0), remaining.count))
        return remaining
    }

    /// Sync merge for the folder order: the side with the newer
    /// `updatedAt` wins, ties keep local. A remote order without a
    /// timestamp (written by a device that never reordered, or an old
    /// archive with no order at all) never replaces the local one, so an
    /// old version syncing the same file cannot erase a custom order.
    static func merged(localOrder: [String], localUpdatedAt: Date?,
                       remoteOrder: [String]?, remoteUpdatedAt: Date?)
        -> (order: [String], updatedAt: Date?, adoptedRemote: Bool) {
        guard let remoteOrder, let remoteUpdatedAt,
              remoteUpdatedAt > (localUpdatedAt ?? .distantPast) else {
            return (localOrder, localUpdatedAt, false)
        }
        return (normalized(remoteOrder), remoteUpdatedAt, true)
    }
}

/// Where snippets sync to: iCloud Drive (default) or a user-chosen
/// folder (Google Drive / OneDrive / Dropbox etc.), whose
/// `snippets.json` is merged two-way exactly like the iCloud file.
/// A custom folder is needed when iCloud cannot be used — e.g. a
/// Managed Apple Account, which cannot sign in to iCloud for Windows.
enum SyncTarget: Equatable {
    case iCloud(file: URL)
    case customFolder(folder: URL, file: URL)

    var file: URL {
        switch self {
        case .iCloud(let file): return file
        case .customFolder(_, let file): return file
        }
    }

    var isICloud: Bool {
        if case .iCloud = self { return true }
        return false
    }

    /// Empty (or whitespace-only) custom path = iCloud, preserving the
    /// behaviour of existing installs. A custom path may contain `~`.
    static func resolve(customFolderPath: String, iCloudFile: URL) -> SyncTarget {
        let trimmed = customFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .iCloud(file: iCloudFile) }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let folder = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        return .customFolder(folder: folder,
                             file: folder.appendingPathComponent("snippets.json"))
    }
}

/// Portable snippet representation (import/export + sync file). Images are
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
    /// Manual position within the folder; nil in archives written before
    /// manual ordering existed.
    var sortOrder: Double?

    var tieBreakKey: String {
        [name, folder, text, isDeleted ? "1" : "0",
         sortOrder.map { String($0) } ?? "",
         String(createdAt.timeIntervalSince1970),
         imagePNG?.base64EncodedString() ?? ""]
            .joined(separator: "\u{1F}")
    }
}

struct SnippetArchive: Codable {
    var version: Int
    var exportedAt: Date
    var snippets: [SnippetTransfer]
    /// Manual folder order ("" = No Folder included); nil in archives
    /// written before folder ordering existed. A device that never
    /// reordered writes its current display order with a nil
    /// `folderOrderUpdatedAt`, which never wins a merge.
    var folderOrder: [String]? = nil
    var folderOrderUpdatedAt: Date? = nil

    /// Fractional seconds are kept so same-second edits on two devices
    /// still order correctly; the decoder also accepts the whole-second
    /// ISO8601 written by older versions (and the Windows build).
    private static func isoFormatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fractional
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return f
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let f = isoFormatter(fractional: true)
        e.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(f.string(from: date))
        }
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        let fractional = isoFormatter(fractional: true)
        let whole = isoFormatter(fractional: false)
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let s = try container.decode(String.self)
            if let date = fractional.date(from: s) ?? whole.date(from: s) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unrecognized date: \(s)")
        }
        return d
    }
}

enum SyncMerge {
    /// The winner of two versions of one record: newer `updatedAt`, and
    /// on a tie the larger `tieBreakKey` — the same choice on both
    /// devices regardless of which side is "local".
    static func winner<T: SyncRecord>(_ a: T, _ b: T) -> T {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
        return a.tieBreakKey >= b.tieBreakKey ? a : b
    }

    /// Merge two record lists by id. Output order: local order first,
    /// then new remote records (order only; compare with `sameContent`).
    static func merge<T: SyncRecord>(local: [T], remote: [T]) -> [T] {
        var remoteByID: [UUID: T] = [:]
        for r in remote {
            remoteByID[r.id] = remoteByID[r.id].map { winner($0, r) } ?? r
        }
        var result: [T] = []
        var seen = Set<UUID>()
        for l in local where !seen.contains(l.id) {
            seen.insert(l.id)
            result.append(remoteByID[l.id].map { winner(l, $0) } ?? l)
        }
        for r in remote where !seen.contains(r.id) {
            seen.insert(r.id)
            if let best = remoteByID[r.id] { result.append(best) }
        }
        return result
    }

    /// Order-independent content equality (same ids, equal records).
    /// Used for the sync write-back decision so a mere ordering
    /// difference never rewrites the file back and forth.
    static func sameContent<T: SyncRecord & Equatable>(_ a: [T], _ b: [T]) -> Bool {
        guard a.count == b.count else { return false }
        var byID: [UUID: T] = [:]
        for r in a {
            guard byID[r.id] == nil else { return false }
            byID[r.id] = r
        }
        return b.allSatisfy { byID[$0.id] == $0 }
    }
}

/// Text-recognition languages for OCR, derived from the user's preferred
/// languages (`Locale.preferredLanguages`). Languages the recognizer
/// can't use are ignored; Japanese and English always follow.
enum OCRLanguages {
    static let maxCount = 5
    static let fallback = ["ja-JP", "en-US"]

    /// Recognition language for one BCP 47 identifier ("ko-KR",
    /// "zh-Hant-TW", "zh_CN", "ja-JP@calendar=japanese"), or nil.
    static func recognitionLanguage(for identifier: String) -> String? {
        let base = identifier.split(separator: "@", maxSplits: 1).first.map(String.init) ?? identifier
        let parts = base.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let language = parts.first?.lowercased(), !language.isEmpty else { return nil }
        var script: String?
        var region: String?
        for p in parts.dropFirst() {
            if p.count == 4, p.allSatisfy({ $0.isLetter }) {
                if script == nil { script = p.capitalized }
            } else if (p.count == 2 && p.allSatisfy({ $0.isLetter })) || (p.count == 3 && p.allSatisfy({ $0.isNumber })) {
                if region == nil { region = p.uppercased() }
            }
        }
        switch language {
        case "ja": return "ja-JP"
        case "en": return "en-US"
        case "ko": return "ko-KR"
        case "de": return "de-DE"
        case "fr": return "fr-FR"
        case "zh":
            if script == "Hant" { return "zh-Hant" }
            if script == "Hans" { return "zh-Hans" }
            if let region, ["TW", "HK", "MO"].contains(region) { return "zh-Hant" }
            return "zh-Hans"
        default: return nil
        }
    }

    /// Languages from `preferred` first (in order), then ja-JP / en-US,
    /// without duplicates, at most `maxCount`.
    static func recognitionLanguages(preferred: [String]) -> [String] {
        var result: [String] = []
        for lang in preferred.compactMap(recognitionLanguage(for:)) + fallback where !result.contains(lang) {
            result.append(lang)
        }
        return Array(result.prefix(maxCount))
    }
}

/// Which ⌫ combination deletes the selected items in the panel.
enum DeleteShortcut: String, CaseIterable {
    /// ⌘⌫ (the original behaviour, default).
    case commandDelete
    /// ⌃⌫
    case controlDelete
    /// ⌥⌫
    case optionDelete

    var titleKey: String { "deleteShortcut." + rawValue }

    /// Whether ⌫ / ⌦ with these modifiers deletes the selection.
    /// - The chosen modifier always deletes.
    /// - Plain ⌫ deletes while the search field is empty.
    /// - Another of ⌘/⌥/⌃ never deletes for the ⌃/⌥ choices (it goes to the
    ///   search field as a text edit). For ⌘⌫ the original rule is kept
    ///   unchanged: any ⌫ deletes while the search field is empty.
    func deletes(command: Bool, option: Bool, control: Bool, queryIsEmpty: Bool) -> Bool {
        let chosenHeld: Bool
        switch self {
        case .commandDelete: chosenHeld = command
        case .controlDelete: chosenHeld = control
        case .optionDelete: chosenHeld = option
        }
        if chosenHeld { return true }
        if self == .commandDelete { return queryIsEmpty }
        return queryIsEmpty && !command && !option && !control
    }
}
