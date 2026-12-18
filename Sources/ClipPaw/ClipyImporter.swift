import AppKit
import SQLite3

// One-click migration from Clipy (1.3+), which keeps its data in SQLite:
//   ~/Library/Application Support/com.clipy-app.Clipy/sqlite.db
// The database is only ever opened read-only (or a private temporary copy is read),
// so Clipy's data is never modified.

// MARK: - Imported values

struct ImportedSnippet {
    /// Clipy's id (reused as the ClipPaw id when it is a free UUID).
    var sourceID: String?
    var name: String
    var text: String
}

struct ImportedSnippetFolder {
    var name: String
    var snippets: [ImportedSnippet]
}

/// Row counts shown in the confirmation alert.
struct ClipySummary {
    var folders: Int
    var snippets: Int
    var history: Int
}

/// What was read from Clipy. History items are de-duplicated against the hashes
/// passed in, and image files are already saved in the images directory.
struct ClipyReadResult {
    var folders: [ImportedSnippetFolder] = []
    var historyItems: [ClipItem] = []
    var historyDuplicates = 0
    var historyUnsupported = 0
    var historyRetention = 0
}

enum ClipyLocation {
    case database(URL)
    /// Only the pre-1.3 Realm store exists (not readable by ClipPaw).
    case legacyRealm(URL)
    case notFound
}

enum ClipyImportError: LocalizedError {
    case cannotOpen(String)
    case notClipyDatabase

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let message): return L10n.f("clipy.errorOpen", message)
        case .notClipyDatabase: return L10n.t("clipy.errorNotClipy")
        }
    }
}

// MARK: - Minimal read-only SQLite reader

enum SQLValue {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    var string: String? {
        switch self {
        case .text(let s): return s
        case .int(let n): return String(n)
        case .double(let d): return String(d)
        case .blob(let d): return String(data: d, encoding: .utf8)
        case .null: return nil
        }
    }
}

/// SQLITE_TRANSIENT (not imported into Swift): SQLite copies bound values.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class SQLiteReader {
    private var db: OpaquePointer?

    init(readOnlyPath path: String) throws {
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error \(rc)"
            if let handle { sqlite3_close(handle) }
            throw ClipyImportError.cannotOpen(message)
        }
        db = opened
        sqlite3_busy_timeout(opened, 3000)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private var lastError: String {
        guard let db, let msg = sqlite3_errmsg(db) else { return "SQLite error" }
        return String(cString: msg)
    }

    static func quote(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Runs a query; `body` gets each row keyed by column name and returns false to stop.
    func forEachRow(_ sql: String, bind: [SQLValue] = [], _ body: ([String: SQLValue]) throws -> Bool) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let stmt = prepared else {
            if let prepared { sqlite3_finalize(prepared) }
            throw ClipyImportError.cannotOpen(lastError)
        }
        defer { sqlite3_finalize(stmt) }

        for (i, value) in bind.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case .int(let n): _ = sqlite3_bind_int64(stmt, idx, n)
            case .double(let d): _ = sqlite3_bind_double(stmt, idx, d)
            case .text(let s): _ = sqlite3_bind_text(stmt, idx, s, -1, sqliteTransient)
            case .null, .blob: _ = sqlite3_bind_null(stmt, idx)
            }
        }

        let count = sqlite3_column_count(stmt)
        var names: [String] = []
        for i in 0..<count {
            if let cName = sqlite3_column_name(stmt, i) {
                names.append(String(cString: cName))
            } else {
                names.append("")
            }
        }

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw ClipyImportError.cannotOpen(lastError) }
            var row: [String: SQLValue] = [:]
            for i in 0..<count {
                row[names[Int(i)]] = SQLiteReader.value(stmt, i)
            }
            if try !body(row) { break }
        }
    }

    private static func value(_ stmt: OpaquePointer, _ i: Int32) -> SQLValue {
        switch sqlite3_column_type(stmt, i) {
        case SQLITE_NULL:
            return .null
        case SQLITE_INTEGER:
            return .int(sqlite3_column_int64(stmt, i))
        case SQLITE_FLOAT:
            return .double(sqlite3_column_double(stmt, i))
        case SQLITE_BLOB:
            let pointer = sqlite3_column_blob(stmt, i)
            let n = Int(sqlite3_column_bytes(stmt, i))
            guard n > 0, let pointer else { return .blob(Data()) }
            return .blob(Data(bytes: pointer, count: n))
        default: // text
            guard let pointer = sqlite3_column_text(stmt, i) else { return .null }
            let n = Int(sqlite3_column_bytes(stmt, i))
            return .text(String(decoding: UnsafeBufferPointer(start: pointer, count: n), as: UTF8.self))
        }
    }

    func tableNames() throws -> [String] {
        var out: [String] = []
        try forEachRow("SELECT name FROM sqlite_master WHERE type = 'table'") { row in
            if let n = row["name"]?.string { out.append(n) }
            return true
        }
        return out
    }

    /// Column names via `PRAGMA table_info`.
    func columnNames(_ table: String) throws -> [String] {
        var out: [String] = []
        try forEachRow("PRAGMA table_info(\(SQLiteReader.quote(table)))") { row in
            if let n = row["name"]?.string { out.append(n) }
            return true
        }
        return out
    }

    func rowCount(_ table: String) -> Int {
        var n = 0
        try? forEachRow("SELECT COUNT(*) AS n FROM \(SQLiteReader.quote(table))") { row in
            if case .int(let v)? = row["n"] { n = Int(v) }
            return false
        }
        return n
    }
}

// MARK: - Clipy importer (runs off the main thread)

enum ClipyImporter {
    static let sourceName = "Clipy"
    static let sourceBundleID = "com.clipy-app.Clipy"
    /// Folder for snippets whose folder can't be found / has no title.
    static let fallbackFolder = "Clipy"

    // MARK: Locating the database

    static var candidateDirectories: [URL] {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return ["com.clipy-app.Clipy", "Clipy"].map { base.appendingPathComponent($0, isDirectory: true) }
    }

    static func locate() -> ClipyLocation {
        let fm = FileManager.default
        for dir in candidateDirectories {
            let db = dir.appendingPathComponent("sqlite.db")
            if fm.fileExists(atPath: db.path) { return .database(db) }
        }
        for dir in candidateDirectories {
            let realm = dir.appendingPathComponent("default.realm")
            if fm.fileExists(atPath: realm.path) { return .legacyRealm(realm) }
        }
        return .notFound
    }

    // MARK: Schema (introspected; tolerant of renamed / missing / extra columns)

    struct Table {
        let name: String
        /// logical key → actual column name
        let columns: [String: String]
        func col(_ key: String) -> String? { columns[key] }
    }

    struct Schema {
        var folders: Table?
        var snippets: Table?
        var histories: Table?
        var assets: Table?
        var isClipy: Bool { snippets != nil || histories != nil }
    }

    private static let folderColumns: [String: [String]] = [
        "id": ["id", "identifier", "uuid"],
        "title": ["title", "name"],
        "index": ["index", "sortIndex", "order"],
    ]
    private static let snippetColumns: [String: [String]] = [
        "id": ["id", "identifier", "uuid"],
        "folderID": ["folderID", "snippetFolderID", "folder"],
        "title": ["title", "name"],
        "content": ["content", "text", "body"],
        "index": ["index", "sortIndex", "order"],
    ]
    private static let historyColumns: [String: [String]] = [
        "id": ["id", "identifier", "uuid"],
        "updateAt": ["updateAt", "updatedAt", "updateTime", "updated"],
        "createdAt": ["createdAt", "createAt", "created"],
    ]
    private static let assetColumns: [String: [String]] = [
        "historyID": ["pasteboardHistoryID", "historyID", "pasteboardHistory"],
        "index": ["index", "sortIndex", "order"],
        "type": ["pasteboardType", "type", "uti"],
        "data": ["data", "value"],
    ]

    /// Case-, underscore- and punctuation-insensitive name comparison.
    private static func norm(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func resolveTable(_ db: SQLiteReader, tables: [String], candidates: [String],
                                     columns spec: [String: [String]]) throws -> Table? {
        let wanted = Set(candidates.map(norm))
        guard let name = tables.first(where: { wanted.contains(norm($0)) }) else { return nil }
        let actual = try db.columnNames(name)
        var map: [String: String] = [:]
        for (key, options) in spec {
            for option in options {
                if let match = actual.first(where: { norm($0) == norm(option) }) {
                    map[key] = match
                    break
                }
            }
        }
        return Table(name: name, columns: map)
    }

    static func loadSchema(_ db: SQLiteReader) throws -> Schema {
        let tables = try db.tableNames()
        return Schema(
            folders: try resolveTable(db, tables: tables, candidates: ["snippetFolders", "snippetFolder"], columns: folderColumns),
            snippets: try resolveTable(db, tables: tables, candidates: ["snippets", "snippet"], columns: snippetColumns),
            histories: try resolveTable(db, tables: tables, candidates: ["pasteboardHistories", "pasteboardHistory"], columns: historyColumns),
            assets: try resolveTable(db, tables: tables, candidates: ["pasteboardHistoryAssets", "pasteboardHistoryAsset"], columns: assetColumns)
        )
    }

    private static func value(_ row: [String: SQLValue], _ table: Table, _ key: String) -> SQLValue {
        guard let col = table.col(key) else { return .null }
        return row[col] ?? .null
    }

    /// `SELECT <resolved columns> FROM <table> [ORDER BY …]`.
    private static func selectSQL(_ table: Table, _ keys: [String], orderBy: [String] = [], descending: Bool = false) -> String {
        let cols = keys.compactMap { table.col($0) }
        let list = cols.isEmpty ? "*" : cols.map(SQLiteReader.quote).joined(separator: ", ")
        var sql = "SELECT \(list) FROM \(SQLiteReader.quote(table.name))"
        let order = orderBy.compactMap { table.col($0) }
        if !order.isEmpty {
            sql += " ORDER BY " + order.map { SQLiteReader.quote($0) + (descending ? " DESC" : " ASC") }.joined(separator: ", ")
        }
        return sql
    }

    // MARK: Opening

    /// Opens the database read-only. If it is locked or its WAL can't be read in place,
    /// a private copy (db + -wal + -shm) in a temporary folder is read instead.
    private static func withDatabase<T>(_ url: URL, _ body: (SQLiteReader) throws -> T) throws -> T {
        if let db = try? SQLiteReader(readOnlyPath: url.path), (try? db.tableNames()) != nil {
            return try body(db)
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ClipPaw-Clipy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("sqlite.db")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: copy)
        } catch {
            throw ClipyImportError.cannotOpen(error.localizedDescription)
        }
        for suffix in ["-wal", "-shm"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: side.path) {
                try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
            }
        }
        let result: T
        do {
            let db = try SQLiteReader(readOnlyPath: copy.path)
            _ = try db.tableNames()
            result = try body(db)
        }
        return result
    }

    // MARK: Public entry points

    /// Quick row counts for the confirmation alert.
    static func inspect(_ url: URL) throws -> ClipySummary {
        try withDatabase(url) { (db: SQLiteReader) throws -> ClipySummary in
            let schema = try loadSchema(db)
            guard schema.isClipy else { throw ClipyImportError.notClipyDatabase }
            return ClipySummary(folders: schema.folders.map { db.rowCount($0.name) } ?? 0,
                                snippets: schema.snippets.map { db.rowCount($0.name) } ?? 0,
                                history: schema.histories.map { db.rowCount($0.name) } ?? 0)
        }
    }

    /// Reads snippets and history. History items whose hash is in `existingHistoryHashes`
    /// are skipped, as are items the retention policy would remove right away.
    /// Image files of the returned items are already written to the images directory.
    static func read(_ url: URL, existingHistoryHashes: Set<String>, policy: RetentionPolicy,
                     now: Date = Date()) throws -> ClipyReadResult {
        try withDatabase(url) { (db: SQLiteReader) throws -> ClipyReadResult in
            let schema = try loadSchema(db)
            guard schema.isClipy else { throw ClipyImportError.notClipyDatabase }
            var result = ClipyReadResult()
            result.folders = try readSnippets(db, schema)
            try readHistory(db, schema, existing: existingHistoryHashes, policy: policy, now: now, into: &result)
            return result
        }
    }

    // MARK: Snippets

    private static func cleanTitle(_ v: SQLValue) -> String {
        (v.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readSnippets(_ db: SQLiteReader, _ schema: Schema) throws -> [ImportedSnippetFolder] {
        guard let st = schema.snippets, st.col("content") != nil else { return [] }

        var folderOrder: [String] = []
        var folderNames: [String: String] = [:]
        if let ft = schema.folders, ft.col("id") != nil {
            try db.forEachRow(selectSQL(ft, ["id", "title", "index"], orderBy: ["index"])) { row in
                guard let id = value(row, ft, "id").string, folderNames[id] == nil else { return true }
                let title = cleanTitle(value(row, ft, "title"))
                folderOrder.append(id)
                folderNames[id] = title.isEmpty ? fallbackFolder : title
                return true
            }
        }

        var byFolder: [String: [ImportedSnippet]] = [:]
        var orphans: [ImportedSnippet] = []
        // Disabled snippets / folders are imported too (ClipPaw has no "disabled" state).
        try db.forEachRow(selectSQL(st, ["id", "folderID", "title", "content", "index"], orderBy: ["folderID", "index"])) { row in
            let text = value(row, st, "content").string ?? ""
            let title = cleanTitle(value(row, st, "title"))
            guard !(text.isEmpty && title.isEmpty) else { return true }
            let snippet = ImportedSnippet(sourceID: value(row, st, "id").string, name: title, text: text)
            if let fid = value(row, st, "folderID").string, folderNames[fid] != nil {
                byFolder[fid, default: []].append(snippet)
            } else {
                orphans.append(snippet)
            }
            return true
        }

        var result = folderOrder.map { fid in
            ImportedSnippetFolder(name: folderNames[fid] ?? fallbackFolder, snippets: byFolder[fid] ?? [])
        }
        if !orphans.isEmpty {
            result.append(ImportedSnippetFolder(name: fallbackFolder, snippets: orphans))
        }
        return result
    }

    // MARK: History

    private static func readHistory(_ db: SQLiteReader, _ schema: Schema, existing: Set<String>,
                                    policy: RetentionPolicy, now: Date, into result: inout ClipyReadResult) throws {
        guard let ht = schema.histories, ht.col("id") != nil,
              let at = schema.assets, let assetHistoryCol = at.col("historyID"),
              at.col("type") != nil, at.col("data") != nil else { return }

        // 1. All history rows (id + date), newest first.
        var entries: [(id: SQLValue, date: Date)] = []
        let dateKey = ht.col("updateAt") != nil ? "updateAt" : "createdAt"
        try db.forEachRow(selectSQL(ht, ["id", "updateAt", "createdAt"], orderBy: [dateKey], descending: true)) { row in
            let date = parseDate(value(row, ht, "updateAt")) ?? parseDate(value(row, ht, "createdAt")) ?? now
            entries.append((value(row, ht, "id"), min(date, now)))
            return true
        }
        entries.sort { $0.date > $1.date }

        // 2. Assets per row, mapped to one ClipPaw item.
        var assetSQL = selectSQL(at, ["type", "data", "index"])
            + " WHERE \(SQLiteReader.quote(assetHistoryCol)) = ?"
        if let idx = at.col("index") { assetSQL += " ORDER BY \(SQLiteReader.quote(idx)) ASC" }

        let cutoff: Date? = policy.maxDays > 0 ? now.addingTimeInterval(-Double(policy.maxDays) * 86_400) : nil
        var seen = existing

        for entry in entries {
            // Items the retention settings would delete immediately aren't imported.
            if let cutoff, entry.date < cutoff { result.historyRetention += 1; continue }
            if policy.maxItems > 0, result.historyItems.count >= policy.maxItems { result.historyRetention += 1; continue }
            if case .null = entry.id { result.historyUnsupported += 1; continue }

            var assets: [Asset] = []
            try db.forEachRow(assetSQL, bind: [entry.id]) { row in
                let type = value(row, at, "type").string ?? ""
                switch value(row, at, "data") {
                case .blob(let d): assets.append(Asset(type: type, data: d))
                case .text(let s): assets.append(Asset(type: type, data: Data(s.utf8)))
                default: break
                }
                return true
            }

            guard let payload = payload(from: assets), let prepared = prepare(payload) else {
                result.historyUnsupported += 1
                continue
            }
            if seen.contains(prepared.hash) { result.historyDuplicates += 1; continue }

            var item: ClipItem
            switch prepared.kind {
            case .image(let png, let w, let h):
                guard let file = ImageStore.save(png: png) else { result.historyUnsupported += 1; continue }
                item = ClipItem(kind: .image, imageFile: file, imageWidth: w, imageHeight: h,
                                sourceAppName: sourceName, sourceBundleID: sourceBundleID,
                                date: entry.date, contentHash: prepared.hash)
            case .files(let paths):
                item = ClipItem(kind: .file, filePaths: paths,
                                sourceAppName: sourceName, sourceBundleID: sourceBundleID,
                                date: entry.date, contentHash: prepared.hash)
            case .text(let kind, let text):
                item = ClipItem(kind: kind, text: text,
                                sourceAppName: sourceName, sourceBundleID: sourceBundleID,
                                date: entry.date, contentHash: prepared.hash)
            }
            item.updatedAt = entry.date
            seen.insert(prepared.hash)
            result.historyItems.append(item)
        }
    }

    // MARK: Asset → payload

    struct Asset {
        var type: String
        var data: Data
    }

    enum Payload {
        case text(String)
        case url(String)
        case files([String])
        case image(Data)
    }

    static let stringTypes: Set<String> = ["public.utf8-plain-text", "NSStringPboardType", "public.utf16-plain-text",
                                           "public.plain-text", "public.text"]
    static let urlTypes: Set<String> = ["public.url", "Apple URL pasteboard type", "NSURLPboardType"]
    static let fileURLTypes: Set<String> = ["public.file-url"]
    static let filenamesTypes: Set<String> = ["NSFilenamesPboardType"]
    static let rtfTypes: Set<String> = ["public.rtf", "NeXT Rich Text Format v1.0 pasteboard type", "NSRTFPboardType"]
    static let rtfdTypes: Set<String> = ["com.apple.flat-rtfd", "NeXT RTFD pasteboard type", "NSRTFDPboardType"]
    /// In order of preference.
    static let imageTypes: [String] = ["public.png", "Apple PNG pasteboard type", "public.tiff", "NSTIFFPboardType",
                                       "public.jpeg", "public.heic"]

    private static func isBlank(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Same priority as the live clipboard monitor: files → text (unless it's just the URL of a
    /// copied image) → URL → RTF/RTFD (as plain text) → image.
    static func payload(from assets: [Asset]) -> Payload? {
        func data(_ types: Set<String>) -> [Asset] { assets.filter { types.contains($0.type) && !$0.data.isEmpty } }

        // 1. Files
        var paths: [String] = []
        for a in data(fileURLTypes) {
            if let s = decodeString(a.data, type: a.type), let p = filePath(from: s) { paths.append(p) }
        }
        for a in data(filenamesTypes) {
            paths.append(contentsOf: plistStrings(a.data).compactMap(filePath(from:)))
        }
        var seenPaths = Set<String>()
        paths = paths.filter { seenPaths.insert($0).inserted }
        if !paths.isEmpty { return .files(paths) }

        var imageData: Data?
        for t in imageTypes {
            if let a = assets.first(where: { $0.type == t && !$0.data.isEmpty }) { imageData = a.data; break }
        }

        // 2. Plain text
        for a in data(stringTypes) {
            guard let s = decodeString(a.data, type: a.type), !isBlank(s) else { continue }
            let bareURL = ClipClassifier.isWebURL(s.trimmingCharacters(in: .whitespacesAndNewlines))
            if bareURL && imageData != nil { break }
            return .text(s)
        }

        // 3. URL (a copied web image also carries its URL; the image wins then)
        if imageData == nil {
            for a in data(urlTypes) {
                if let s = decodeString(a.data, type: a.type), !isBlank(s) { return .url(s) }
            }
        }

        // 4. Rich text → plain text
        for a in data(rtfTypes) {
            if let s = NSAttributedString(rtf: a.data, documentAttributes: nil)?.string, !isBlank(s) { return .text(s) }
        }
        for a in data(rtfdTypes) {
            if let s = NSAttributedString(rtfd: a.data, documentAttributes: nil)?.string, !isBlank(s) { return .text(s) }
        }

        // 5. Image
        if let imageData { return .image(imageData) }
        return nil
    }

    enum PreparedKind {
        case text(ClipKind, String)
        case files([String])
        case image(png: Data, width: Int, height: Int)
    }

    /// Normalizes a payload the way live ingestion does and computes its content hash.
    static func prepare(_ payload: Payload) -> (kind: PreparedKind, hash: String)? {
        switch payload {
        case .text(let raw), .url(let raw):
            guard raw.utf8.count <= 5_000_000 else { return nil }
            let kind = ClipClassifier.kind(for: raw)
            let stored = kind == .text ? raw : raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return (.text(kind, stored), ContentHash.forText(stored))
        case .files(let paths):
            return (.files(paths), ContentHash.forFiles(paths))
        case .image(let data):
            guard let norm = ImageStore.normalizeToPNG(data) else { return nil }
            return (.image(png: norm.png, width: norm.width, height: norm.height), ContentHash.forImageData(norm.png))
        }
    }

    // MARK: Decoding helpers

    /// Pasteboard string data: UTF-8 / UTF-16 bytes, or a (keyed-archive) property list.
    static func decodeString(_ data: Data, type: String) -> String? {
        guard !data.isEmpty else { return nil }
        if data.starts(with: Array("bplist".utf8)) { return plistStrings(data).first }
        let bytes = [UInt8](data.prefix(2))
        var s: String?
        if bytes.count == 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            s = String(data: data, encoding: .utf16)
        } else if type == "public.utf16-plain-text" {
            s = String(data: data, encoding: .utf16LittleEndian)
        } else {
            s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
        }
        guard var result = s else { return nil }
        while result.hasSuffix("\u{0}") { result.removeLast() }
        return result
    }

    /// Strings inside a binary/XML property list or NSKeyedArchiver archive.
    static func plistStrings(_ data: Data) -> [String] {
        if let obj = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSString.self, NSArray.self, NSURL.self], from: data) {
            return strings(in: obj)
        }
        if let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            return strings(in: obj)
        }
        return []
    }

    private static func strings(in obj: Any) -> [String] {
        if let s = obj as? String { return [s] }
        if let u = obj as? URL { return [u.absoluteString] }
        if let a = obj as? [Any] { return a.flatMap { strings(in: $0) } }
        return []
    }

    /// "file:///…" (or a plain absolute path) → POSIX path.
    static func filePath(from raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("/") { return s }
        guard let url = URL(string: s), url.isFileURL else { return nil }
        if url.path.hasPrefix("/.file/id=") {
            // File reference URL: resolve to a path (nil if the file is gone).
            return (url as NSURL).filePathURL?.path
        }
        return url.path.isEmpty ? nil : url.path
    }

    // MARK: Dates

    private static let isoFormatter = ISO8601DateFormatter()
    private static let sqlFormatters: [DateFormatter] = ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = $0
        return f
    }

    /// Epoch seconds / milliseconds / microseconds, seconds since 2001, ISO 8601 or SQL datetime text.
    static func parseDate(_ v: SQLValue) -> Date? {
        switch v {
        case .int(let n): return date(fromNumber: Double(n))
        case .double(let d): return date(fromNumber: d)
        case .text(let raw):
            let t = raw.trimmingCharacters(in: .whitespaces)
            if let d = Double(t) { return date(fromNumber: d) }
            if let d = isoFormatter.date(from: t) { return d }
            for f in sqlFormatters { if let d = f.date(from: t) { return d } }
            return nil
        default:
            return nil
        }
    }

    static func date(fromNumber x: Double) -> Date? {
        guard x.isFinite, x > 0 else { return nil }
        var s = x
        if s > 1e14 { s /= 1e6 } else if s > 1e11 { s /= 1e3 }
        // Unix times before 2001 are implausible for Clipy; treat them as seconds since 2001.
        if s < 978_307_200 { return Date(timeIntervalSinceReferenceDate: s) }
        return Date(timeIntervalSince1970: s)
    }
}

// MARK: - UI flow

@MainActor enum ClipyMigration {
    private static var running = false

    /// Entry point for the "Migrate from Clipy" buttons.
    static func start() {
        guard !running else {
            HUD.show(L10n.t("clipy.working"), symbol: "arrow.down.circle")
            return
        }
        NSApp.activate()
        if AppState.shared.temporaryMode {
            message(L10n.t("clipy.errorTitle"), L10n.t("clipy.tempMode"))
            return
        }
        switch ClipyImporter.locate() {
        case .database(let url):
            confirmAndImport(url)
        case .legacyRealm:
            legacyAlert()
        case .notFound:
            if let url = pickDatabase(message: L10n.t("clipy.notFound")) { handlePicked(url) }
        }
    }

    private static func handlePicked(_ url: URL) {
        if url.pathExtension.lowercased() == "realm" {
            legacyAlert(allowPick: false)
        } else {
            confirmAndImport(url)
        }
    }

    private static func pickDatabase(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = L10n.t("clipy.pickPrompt")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        let existingDir = ClipyImporter.candidateDirectories.first { FileManager.default.fileExists(atPath: $0.path) }
        panel.directoryURL = existingDir ?? ClipyImporter.candidateDirectories.first?.deletingLastPathComponent()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private static func legacyAlert(allowPick: Bool = true) {
        let alert = NSAlert()
        alert.messageText = L10n.t("clipy.legacyTitle")
        alert.informativeText = L10n.t("clipy.legacyMessage")
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.t("common.ok"))
        if allowPick { alert.addButton(withTitle: L10n.t("clipy.chooseFile")) }
        if alert.runModal() == .alertSecondButtonReturn,
           let url = pickDatabase(message: L10n.t("clipy.pickMessage")) {
            handlePicked(url)
        }
    }

    private static func confirmAndImport(_ url: URL) {
        let summary: ClipySummary
        do {
            summary = try ClipyImporter.inspect(url)
        } catch {
            message(L10n.t("clipy.errorTitle"), error.localizedDescription)
            return
        }
        let prefs = Prefs.shared
        let alert = NSAlert()
        alert.messageText = L10n.t("clipy.confirmTitle")
        alert.informativeText = [
            (url.path as NSString).abbreviatingWithTildeInPath,
            L10n.f("clipy.confirmFound", summary.snippets, summary.folders, summary.history),
            L10n.t("clipy.confirmBody"),
            L10n.f("clipy.confirmRetention",
                   RetentionLabels.days(prefs.maxDays), RetentionLabels.items(prefs.maxItems)),
        ].joined(separator: "\n\n")
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.t("clipy.confirmButton"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        runImport(url)
    }

    private static func runImport(_ url: URL) {
        let state = AppState.shared
        guard !state.temporaryMode else {
            message(L10n.t("clipy.errorTitle"), L10n.t("clipy.tempMode"))
            return
        }
        running = true
        HUD.show(L10n.t("clipy.working"), symbol: "arrow.down.circle", duration: 2.5)
        let existing = Set(state.items.map { $0.contentHash })
        let policy = state.prefs.retentionPolicy
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result<ClipyReadResult, Error>(catching: {
                try ClipyImporter.read(url, existingHistoryHashes: existing, policy: policy)
            })
            onMain { finish(outcome) }
        }
    }

    private static func finish(_ outcome: Result<ClipyReadResult, Error>) {
        running = false
        let data: ClipyReadResult
        switch outcome {
        case .success(let value):
            data = value
        case .failure(let error):
            message(L10n.t("clipy.errorTitle"), error.localizedDescription)
            return
        }
        let state = AppState.shared
        if state.temporaryMode {
            // Turned on while reading: don't mix Clipy's history into the temporary one.
            data.historyItems.forEach { ImageStore.delete($0.imageFile) }
            message(L10n.t("clipy.errorTitle"), L10n.t("clipy.tempMode"))
            return
        }
        let snippetResult = state.importSnippetFolders(data.folders)
        let historyResult = state.importHistoryItems(data.historyItems)

        let lines = [
            L10n.f("clipy.resultFolders", snippetResult.foldersCreated),
            L10n.f("clipy.resultSnippets", snippetResult.added, snippetResult.skipped),
            L10n.f("clipy.resultHistory", historyResult.added),
            L10n.f("clipy.resultSkipped",
                   data.historyDuplicates + historyResult.duplicates,
                   data.historyUnsupported,
                   data.historyRetention + historyResult.pruned),
        ]
        message(L10n.t("clipy.doneTitle"), lines.joined(separator: "\n"))
    }

    private static func message(_ title: String, _ text: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.runModal()
    }
}
