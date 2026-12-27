import AppKit
import Combine

struct SourceInfo {
    var name: String?
    var bundleID: String?

    static let clipPaw = SourceInfo(name: "ClipPaw", bundleID: "app.clippaw.mac")
}

/// Single source of truth for history + snippets.
@MainActor final class AppState: ObservableObject {
    static let shared = AppState()

    /// Sorted by `updatedAt`, newest first.
    @Published private(set) var items: [ClipItem] = []
    /// Includes tombstones (isDeleted) for sync; use `visibleSnippets` for UI.
    @Published private(set) var snippets: [Snippet] = []

    let prefs = Prefs.shared
    let persistence = Persistence()

    /// Temporary history mode: `items` is a separate in-memory history that is
    /// never written to disk; the normal history waits in `stashedItems`.
    @Published private(set) var temporaryMode = false
    private var stashedItems: [ClipItem] = []

    private var historySaveToken = 0
    private var snippetSaveToken = 0
    private var syncToken = 0

    private init() {}

    /// In display order: folder (manual folder order when set, else folder
    /// name), then manual position within the folder.
    var visibleSnippets: [Snippet] {
        SnippetOrdering.sorted(snippets.filter { !$0.isDeleted },
                               folderOrder: prefs.snippetFolderOrder)
    }

    func visibleSnippets(inFolder folder: String) -> [Snippet] {
        visibleSnippets.filter { $0.folder == folder }
    }

    /// Named folders in display order: those used by snippets, explicitly
    /// created (possibly empty) ones, and names in the manual folder order
    /// (so an empty folder created on another device shows up here too).
    var snippetFolders: [String] {
        var set = Set(visibleSnippets.map { $0.folder }.filter { !$0.isEmpty })
        set.formUnion(prefs.snippetFolderNames.filter { !$0.isEmpty })
        set.formUnion(prefs.snippetFolderOrder.filter { !$0.isEmpty })
        return FolderOrdering.ordered(Array(set), order: prefs.snippetFolderOrder)
    }

    /// All folders including "" (No Folder) in display order. With no
    /// manual order set this is No Folder first, then name order.
    var folderDisplayOrder: [String] {
        FolderOrdering.ordered([""] + snippetFolders, order: prefs.snippetFolderOrder)
    }

    func snippetCount(inFolder folder: String) -> Int {
        visibleSnippets.filter { $0.folder == folder }.count
    }

    /// The normal (persistent) history, also while temporary mode is on.
    private var persistentItems: [ClipItem] { temporaryMode ? stashedItems : items }

    // MARK: Load / save

    func load() {
        // Storage key unreadable: show nothing and touch nothing (no
        // seeding, pruning or orphan cleanup) until it is readable again.
        guard !persistence.keyUnavailable else { return }
        items = (persistence.load([ClipItem].self, from: AppPaths.historyFile) ?? [])
            .sorted { $0.updatedAt > $1.updatedAt }
        snippets = persistence.load([Snippet].self, from: AppPaths.snippetsFile) ?? []
        seedSampleSnippetsIfNeeded()
        materializeSnippetOrder()
        prune()
        var referenced = Set(items.compactMap { $0.imageFile })
        referenced.formUnion(snippets.compactMap { $0.imageFile })
        ImageStore.removeOrphans(referenced: referenced)
        FaviconStore.removeOrphans(referenced: Set(items.compactMap { $0.faviconFile }))
    }

    private func scheduleHistorySave() {
        // Temporary-mode changes are never persisted (the stashed history is unchanged).
        guard !temporaryMode else { return }
        historySaveToken += 1
        let t = historySaveToken
        mainAfter(0.5) { [weak self] in
            guard let self, self.historySaveToken == t else { return }
            self.persistence.save(self.persistentItems, to: AppPaths.historyFile)
        }
    }

    // MARK: Temporary history mode

    func setTemporaryMode(_ on: Bool) {
        guard on != temporaryMode else { return }
        if on {
            persistence.save(items, to: AppPaths.historyFile)
            stashedItems = items
            temporaryMode = true
            items = []
        } else {
            // Discard the temporary history (and its images) and bring the normal one back.
            let stashedImages = Set(stashedItems.compactMap { $0.imageFile })
            for item in items where !stashedImages.contains(item.imageFile ?? "") {
                ImageStore.delete(item.imageFile)
            }
            temporaryMode = false
            items = stashedItems
            stashedItems = []
            prune()
        }
    }

    // MARK: Sample snippets (first run)

    private func seedSampleSnippetsIfNeeded() {
        guard !prefs.sampleSnippetsSeeded else { return }
        prefs.sampleSnippetsSeeded = true
        guard snippets.isEmpty else { return }
        let folder = L10n.t("sample.folder")
        let samples: [(String, String)] = [
            (L10n.t("sample.memo.name"), L10n.t("sample.memo.text")),
            (L10n.t("sample.greeting.name"), L10n.t("sample.greeting.text")),
            (L10n.t("sample.thanks.name"), L10n.t("sample.thanks.text")),
            (L10n.t("sample.stamp.name"), "{{date}} {{time}}"),
        ]
        // Deterministic ids + timestamps: two fresh devices seeding
        // before their first sync merge into one copy, not duplicates.
        let seededAt = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
        let sampleIDs = [
            "C119A000-0000-4000-8000-000000000000",
            "C119A000-0000-4000-8000-000000000001",
            "C119A000-0000-4000-8000-000000000002",
            "C119A000-0000-4000-8000-000000000003",
        ]
        for (i, s) in samples.enumerated() {
            let id = UUID(uuidString: sampleIDs[i]) ?? UUID()
            snippets.append(Snippet(id: id, name: s.0, folder: folder, text: s.1,
                                    date: seededAt,
                                    sortOrder: Double(i) * SnippetOrdering.step))
        }
        persistence.save(snippets, to: AppPaths.snippetsFile)
    }

    private func scheduleSnippetSave() {
        snippetSaveToken += 1
        let t = snippetSaveToken
        mainAfter(0.3) { [weak self] in
            guard let self, self.snippetSaveToken == t else { return }
            self.persistence.save(self.snippets, to: AppPaths.snippetsFile)
        }
        scheduleSync()
    }

    /// Debounced sync after a local change (snippet or folder order).
    private func scheduleSync() {
        guard prefs.iCloudSync else { return }
        syncToken += 1
        let s = syncToken
        mainAfter(1.5) { [weak self] in
            guard let self, self.syncToken == s else { return }
            self.syncSnippets(userInitiated: false)
        }
    }

    func saveAllNow() {
        persistence.save(persistentItems, to: AppPaths.historyFile)
        persistence.save(snippets, to: AppPaths.snippetsFile)
        persistence.flush()
    }

    // MARK: Ingest

    func item(_ id: UUID) -> ClipItem? { items.first { $0.id == id } }

    /// Records copied text (classified as text / link / color). Returns the resulting item.
    @discardableResult
    func ingestText(_ text: String, source: SourceInfo) -> ClipItem? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard text.utf8.count <= 5_000_000 else { return nil }
        let kind = ClipClassifier.kind(for: text)
        let stored = kind == .text ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = ClipItem(kind: kind, text: stored,
                                 sourceAppName: source.name, sourceBundleID: source.bundleID,
                                 contentHash: ContentHash.forText(stored))
        return insertOrBump(candidate)
    }

    @discardableResult
    func ingestFiles(_ urls: [URL], source: SourceInfo) -> ClipItem? {
        let paths = urls.map { $0.path }
        guard !paths.isEmpty else { return nil }
        let candidate = ClipItem(kind: .file, filePaths: paths,
                                 sourceAppName: source.name, sourceBundleID: source.bundleID,
                                 contentHash: ContentHash.forFiles(paths))
        return insertOrBump(candidate)
    }

    /// Image data of any format; normalized to PNG off the main thread.
    func ingestImageData(_ data: Data, source: SourceInfo, completion: (@MainActor (ClipItem?) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let norm = ImageStore.normalizeToPNG(data) else {
                onMain { completion?(nil) }
                return
            }
            let hash = ContentHash.forImageData(norm.png)
            onMain {
                let item = AppState.shared.finishImageIngest(png: norm.png, width: norm.width, height: norm.height,
                                                             hash: hash, source: source)
                completion?(item)
            }
        }
    }

    func ingestImageFile(_ url: URL, source: SourceInfo) {
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? Data(contentsOf: url) else { return }
            onMain { AppState.shared.ingestImageData(data, source: source) }
        }
    }

    private func finishImageIngest(png: Data, width: Int, height: Int, hash: String, source: SourceInfo) -> ClipItem? {
        if let existing = items.firstIndex(where: { $0.contentHash == hash }) {
            return bump(at: existing, source: source)
        }
        guard let file = ImageStore.save(png: png) else { return nil }
        let candidate = ClipItem(kind: .image, imageFile: file, imageWidth: width, imageHeight: height,
                                 sourceAppName: source.name, sourceBundleID: source.bundleID,
                                 contentHash: hash)
        return insertOrBump(candidate)
    }

    private func insertOrBump(_ candidate: ClipItem) -> ClipItem? {
        if let idx = items.firstIndex(where: { $0.contentHash == candidate.contentHash }) {
            if candidate.imageFile != items[idx].imageFile { ImageStore.delete(candidate.imageFile) }
            return bump(at: idx, source: SourceInfo(name: candidate.sourceAppName, bundleID: candidate.sourceBundleID))
        }
        items.insert(candidate, at: 0)
        prune()
        scheduleHistorySave()
        enrich(candidate)
        return candidate
    }

    @discardableResult
    private func bump(at idx: Int, source: SourceInfo?) -> ClipItem {
        var item = items.remove(at: idx)
        item.updatedAt = Date()
        if let source, source.name != nil {
            item.sourceAppName = source.name
            item.sourceBundleID = source.bundleID
        }
        items.insert(item, at: 0)
        scheduleHistorySave()
        return item
    }

    /// Moves an item to the top (used when pasting from ClipPaw).
    func bump(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        bump(at: idx, source: nil)
    }

    // MARK: Background enrichment (OCR, link titles)

    private func enrich(_ item: ClipItem) {
        let id = item.id
        switch item.kind {
        case .image:
            guard prefs.ocrCopiedImages, let file = item.imageFile else { return }
            let url = ImageStore.url(for: file)
            DispatchQueue.global(qos: .utility).async {
                let text = OCRService.recognize(fileURL: url)
                onMain { AppState.shared.setOCRText(text, for: id) }
            }
        case .link:
            guard prefs.fetchLinkTitles, let s = item.text, let url = URL(string: s) else { return }
            LinkTitleFetcher.fetch(url) { meta in
                if let title = meta.title {
                    onMain { AppState.shared.setLinkTitle(title, for: id) }
                }
                // Cached per page host (icons are often served from a shared CDN host).
                guard let iconURL = meta.iconURL, let host = url.host, !host.isEmpty else { return }
                let name = FaviconStore.fileName(forHost: host)
                if FaviconStore.exists(name) {
                    onMain { AppState.shared.setFavicon(name, for: id) }
                    return
                }
                LinkTitleFetcher.fetchIcon(iconURL) { data in
                    guard let data, FaviconStore.save(iconData: data, name: name) else { return }
                    onMain { AppState.shared.setFavicon(name, for: id) }
                }
            }
        default:
            break
        }
    }

    private func setFavicon(_ name: String, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].faviconFile = name
        scheduleHistorySave()
    }

    private func setOCRText(_ text: String, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].ocrText = trimmed.isEmpty ? nil : trimmed
        scheduleHistorySave()
    }

    private func setLinkTitle(_ title: String, for id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].linkTitle = title
        scheduleHistorySave()
    }

    // MARK: Mutations

    func togglePin(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        // If any selected item is unpinned, pin all; otherwise unpin all.
        let pin = items.contains { set.contains($0.id) && !$0.pinned }
        for i in items.indices where set.contains(items[i].id) {
            items[i].pinned = pin
        }
        prune()
        scheduleHistorySave()
    }

    // Image files of removed records are not deleted here: the metadata
    // save is debounced, so deleting the file first could leave a saved
    // record pointing at a missing image after a crash. Orphan cleanup
    // on the next launch removes unreferenced files.
    func delete(_ ids: [UUID]) {
        let set = Set(ids)
        items.removeAll { set.contains($0.id) }
        scheduleHistorySave()
    }

    /// Returns false when nothing was saved (item gone / empty text).
    @discardableResult
    func updateText(_ id: UUID, text: String) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let hash = ContentHash.forText(text)
        if let dup = items.firstIndex(where: { $0.contentHash == hash && $0.id != id }) {
            // Editing into an existing value: drop the duplicate (keep pin if any).
            if items[dup].pinned { items[idx].pinned = true }
            items.remove(at: dup)
        }
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        items[i].text = text
        items[i].kind = ClipClassifier.kind(for: text)
        items[i].contentHash = hash
        items[i].linkTitle = nil
        items[i].faviconFile = nil
        items[i].updatedAt = Date()
        let updated = items.remove(at: i)
        items.insert(updated, at: 0)
        scheduleHistorySave()
        enrich(updated)
        return true
    }

    /// Returns false when nothing was saved (item gone / write failed).
    @discardableResult
    func updateImage(_ id: UUID, png: Data, width: Int, height: Int) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return false }
        guard let file = ImageStore.save(png: png) else { return false }
        items[idx].imageFile = file
        items[idx].imageWidth = width
        items[idx].imageHeight = height
        items[idx].contentHash = ContentHash.forImageData(png)
        items[idx].ocrText = nil
        items[idx].updatedAt = Date()
        let updated = items.remove(at: idx)
        items.insert(updated, at: 0)
        scheduleHistorySave()
        enrich(updated)
        return true
    }

    /// Adds imported history items (e.g. from Clipy; image files already saved), keeping their
    /// timestamps. Items whose content hash is already in the history are dropped; retention
    /// limits are applied afterwards. No OCR / link-title fetching is started for them.
    func importHistoryItems(_ incoming: [ClipItem]) -> (added: Int, duplicates: Int, pruned: Int) {
        guard !temporaryMode else {
            incoming.forEach { ImageStore.delete($0.imageFile) }
            return (0, 0, 0)
        }
        var known = Set(items.map { $0.contentHash })
        var fresh: [ClipItem] = []
        var duplicates = 0
        for item in incoming {
            if known.contains(item.contentHash) {
                ImageStore.delete(item.imageFile)
                duplicates += 1
                continue
            }
            known.insert(item.contentHash)
            fresh.append(item)
        }
        guard !fresh.isEmpty else { return (0, duplicates, 0) }
        items = (items + fresh).sorted { $0.updatedAt > $1.updatedAt }
        let freshIDs = Set(fresh.map { $0.id })
        prune()
        let kept = items.filter { freshIDs.contains($0.id) }.count
        scheduleHistorySave()
        return (kept, duplicates, fresh.count - kept)
    }

    func clearHistory(keepPinned: Bool) {
        let removed = items.filter { !(keepPinned && $0.pinned) }
        let removedIDs = Set(removed.map { $0.id })
        items.removeAll { removedIDs.contains($0.id) }
        scheduleHistorySave()
    }

    func prune() {
        let result = Retention.prune(items, policy: prefs.retentionPolicy)
        guard !result.removed.isEmpty else { return }
        items = result.kept
        scheduleHistorySave()
    }

    // MARK: Payloads

    func payload(for item: ClipItem) -> PastePayload? {
        switch item.kind {
        case .text, .link, .color:
            guard let t = item.text else { return nil }
            return PastePayload.text(t)
        case .image:
            guard let f = item.imageFile, let data = ImageStore.data(f) else { return nil }
            return .image(data)
        case .file:
            let urls = (item.filePaths ?? []).map { URL(fileURLWithPath: $0) }
            return urls.isEmpty ? nil : .files(urls)
        }
    }

    // MARK: Snippets

    func snippet(_ id: UUID) -> Snippet? { snippets.first { $0.id == id && !$0.isDeleted } }

    /// Assigns a manual position to snippets that lack one (data from before
    /// manual ordering, or an old import/sync archive), keeping the current
    /// display order. Positions are assigned without touching `updatedAt`,
    /// so this alone never wins a sync merge over a real edit.
    private func materializeSnippetOrder() {
        let materialized = SnippetOrdering.materialized(snippets)
        guard materialized != snippets else { return }
        snippets = materialized
        scheduleSnippetSave()
    }

    func saveSnippet(_ snippet: Snippet) {
        materializeSnippetOrder()
        let knownFolders = Set(snippetFolders)
        var s = snippet
        s.updatedAt = Date()
        if let idx = snippets.firstIndex(where: { $0.id == s.id }) {
            if snippets[idx].folder != s.folder {
                // Moved to another folder: lands at the end of that folder.
                s.sortOrder = SnippetOrdering.nextOrder(after: visibleSnippets(inFolder: s.folder))
            } else if s.sortOrder == nil {
                s.sortOrder = snippets[idx].sortOrder
            }
            snippets[idx] = s
        } else {
            if s.sortOrder == nil {
                s.sortOrder = SnippetOrdering.nextOrder(after: visibleSnippets(inFolder: s.folder))
            }
            snippets.append(s)
        }
        if !s.folder.isEmpty, !knownFolders.contains(s.folder) {
            appendFolderToOrderIfNeeded(s.folder)
        }
        scheduleSnippetSave()
    }

    /// Reorders snippets within one folder (drag in a list; `destination`
    /// follows SwiftUI `onMove` semantics). Only the moved snippets get a
    /// new position and `updatedAt`, so the change syncs like any edit.
    func moveSnippets(inFolder folder: String, from offsets: IndexSet, to destination: Int) {
        materializeSnippetOrder()
        let list = visibleSnippets(inFolder: folder)
        let final = SnippetOrdering.moved(list, from: offsets, to: destination)
        guard final.map({ $0.id }) != list.map({ $0.id }) else { return }
        let movingIDs = Set(offsets.compactMap { list.indices.contains($0) ? list[$0].id : nil })
        applySnippetOrders(SnippetOrdering.positionAssignments(final: final, movingIDs: movingIDs))
        scheduleSnippetSave()
    }

    /// Moves one snippet to `target` position within its folder (explicit
    /// drag-and-drop in the settings list, where List `onMove` dragging
    /// does not start reliably next to the row's button/gestures).
    func moveSnippet(_ id: UUID, to target: Int, inFolder folder: String) {
        let list = visibleSnippets(inFolder: folder)
        guard let idx = list.firstIndex(where: { $0.id == id }),
              list.indices.contains(target), idx != target else { return }
        moveSnippets(inFolder: folder, from: IndexSet(integer: idx),
                     to: idx < target ? target + 1 : target)
    }

    /// Moves one snippet up (`delta` -1) or down (`delta` 1) within its folder.
    func moveSnippet(_ id: UUID, by delta: Int) {
        guard let snippet = snippet(id) else { return }
        let list = visibleSnippets(inFolder: snippet.folder)
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + delta
        guard list.indices.contains(target) else { return }
        moveSnippets(inFolder: snippet.folder, from: IndexSet(integer: idx),
                     to: delta > 0 ? target + 1 : target)
    }

    // MARK: Folder ordering

    private static func folderOrderTimestamp() -> Date { Date() }

    /// Reorders the folders themselves (drag in a list; `destination`
    /// follows SwiftUI `onMove` semantics). The full current display order
    /// (including No Folder) is materialized and synced like a snippet edit.
    func moveSnippetFolders(from offsets: IndexSet, to destination: Int) {
        let list = folderDisplayOrder
        let final = FolderOrdering.moved(list, from: offsets, to: destination)
        guard final != list else { return }
        setFolderOrder(final)
    }

    private func setFolderOrder(_ order: [String]) {
        prefs.snippetFolderOrder = order
        prefs.snippetFolderOrderUpdatedAt = AppState.folderOrderTimestamp()
        objectWillChange.send()
        scheduleSync()
    }

    /// Moves one folder to `target` position in display order (explicit
    /// ≡-handle drag in the settings folder list).
    func moveSnippetFolder(_ name: String, to target: Int) {
        let list = folderDisplayOrder
        guard let idx = list.firstIndex(of: name),
              list.indices.contains(target), idx != target else { return }
        moveSnippetFolders(from: IndexSet(integer: idx),
                           to: idx < target ? target + 1 : target)
    }

    /// Moves one folder up (`delta` -1) or down (`delta` 1) in display order.
    func moveSnippetFolder(_ name: String, by delta: Int) {
        let list = folderDisplayOrder
        guard let idx = list.firstIndex(of: name) else { return }
        let target = idx + delta
        guard list.indices.contains(target) else { return }
        moveSnippetFolders(from: IndexSet(integer: idx), to: delta > 0 ? target + 1 : target)
    }

    /// Moves one folder past its neighbour among `visible` (the folders
    /// actually shown, e.g. snippet manager sections). Hidden folders
    /// (No Folder with no unfiled snippets, empty folders) keep their
    /// places instead of silently absorbing the move.
    func moveSnippetFolder(_ name: String, by delta: Int, among visible: [String]) {
        guard let idx = visible.firstIndex(of: name) else { return }
        let target = idx + delta
        guard visible.indices.contains(target) else { return }
        var list = folderDisplayOrder
        guard let i = list.firstIndex(of: name),
              let j = list.firstIndex(of: visible[target]) else { return }
        list.swapAt(i, j)
        setFolderOrder(list)
    }

    /// Appends a newly appeared folder at the end of the manual order.
    /// No-op while no manual order is set, so name order stays in charge
    /// until the user actually reorders. Returns whether the order changed.
    @discardableResult
    private func appendFolderToOrderIfNeeded(_ name: String) -> Bool {
        guard prefs.snippetFolderOrderUpdatedAt != nil,
              !name.isEmpty,
              !prefs.snippetFolderOrder.contains(name) else { return false }
        prefs.snippetFolderOrder.append(name)
        prefs.snippetFolderOrderUpdatedAt = AppState.folderOrderTimestamp()
        return true
    }

    private func applySnippetOrders(_ orderByID: [UUID: Double]) {
        for i in snippets.indices {
            guard let order = orderByID[snippets[i].id], snippets[i].sortOrder != order else { continue }
            snippets[i].sortOrder = order
            snippets[i].updatedAt = Date()
        }
    }

    func deleteSnippets(_ ids: [UUID]) {
        let set = Set(ids)
        for i in snippets.indices where set.contains(snippets[i].id) {
            // Image file left for orphan cleanup after the tombstone is saved.
            snippets[i].isDeleted = true
            snippets[i].imageFile = nil
            snippets[i].text = ""
            snippets[i].updatedAt = Date()
        }
        scheduleSnippetSave()
    }

    /// Adds an (empty) named snippet folder. Returns false if the name is empty or taken.
    @discardableResult
    func createSnippetFolder(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !snippetFolders.contains(name) else { return false }
        prefs.snippetFolderNames.append(name)
        if appendFolderToOrderIfNeeded(name) { scheduleSync() }
        objectWillChange.send()
        return true
    }

    /// Removes a folder; its snippets are kept and moved to "No Folder",
    /// appended after the snippets already there, keeping their order.
    func deleteSnippetFolder(_ name: String) {
        guard !name.isEmpty else { return }
        materializeSnippetOrder()
        if prefs.snippetFolderOrderUpdatedAt != nil {
            // Materialize the display order without the deleted folder so
            // the deletion also propagates to devices whose order lists it.
            prefs.snippetFolderOrder = folderDisplayOrder.filter { $0 != name }
            prefs.snippetFolderOrderUpdatedAt = AppState.folderOrderTimestamp()
        }
        prefs.snippetFolderNames.removeAll { $0 == name }
        var next = SnippetOrdering.nextOrder(after: visibleSnippets(inFolder: ""))
        for snippet in visibleSnippets(inFolder: name) {
            guard let i = snippets.firstIndex(where: { $0.id == snippet.id }) else { continue }
            snippets[i].folder = ""
            snippets[i].sortOrder = next
            next += SnippetOrdering.step
            snippets[i].updatedAt = Date()
        }
        objectWillChange.send()
        scheduleSnippetSave()
    }

    /// Adds imported folders + snippets (e.g. from Clipy). A snippet with the same
    /// folder + name + text as an existing one is skipped. Returns counts.
    func importSnippetFolders(_ folders: [ImportedSnippetFolder]) -> (foldersCreated: Int, added: Int, skipped: Int) {
        materializeSnippetOrder()
        var knownFolders = Set(snippetFolders)
        var keys = Set(visibleSnippets.map { AppState.snippetKey($0.folder, $0.name, $0.text) })
        var usedIDs = Set(snippets.map { $0.id })
        // Imported snippets keep their source order, appended after any
        // snippets already in the folder.
        var nextOrderByFolder: [String: Double] = [:]
        var created = 0, added = 0, skipped = 0
        for f in folders {
            let folder = f.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !folder.isEmpty, !knownFolders.contains(folder) {
                knownFolders.insert(folder)
                prefs.snippetFolderNames.append(folder)
                appendFolderToOrderIfNeeded(folder)
                created += 1
            }
            for s in f.snippets {
                let key = AppState.snippetKey(folder, s.name, s.text)
                if keys.contains(key) { skipped += 1; continue }
                keys.insert(key)
                var id = UUID()
                if let source = s.sourceID.flatMap({ UUID(uuidString: $0) }), !usedIDs.contains(source) { id = source }
                usedIDs.insert(id)
                let order = nextOrderByFolder[folder]
                    ?? SnippetOrdering.nextOrder(after: visibleSnippets(inFolder: folder))
                nextOrderByFolder[folder] = order + SnippetOrdering.step
                snippets.append(Snippet(id: id, name: s.name, folder: folder, text: s.text,
                                        sortOrder: order))
                added += 1
            }
        }
        if added > 0 {
            scheduleSnippetSave()
        } else if created > 0 {
            objectWillChange.send()
            scheduleSync()
        }
        return (created, added, skipped)
    }

    private static func snippetKey(_ folder: String, _ name: String, _ text: String) -> String {
        [folder, name, text].joined(separator: "\u{1F}")
    }

    /// Creates a snippet from a history item (text or image).
    @discardableResult
    func createSnippet(from item: ClipItem) -> Snippet? {
        switch item.kind {
        case .image:
            guard let f = item.imageFile, let data = ImageStore.data(f) else { return nil }
            let id = UUID()
            guard let name = ImageStore.save(png: data, name: "snip-\(id.uuidString).png") else { return nil }
            let label = item.ocrText.map { String($0.prefix(30)) } ?? L10n.t("snip.imageDefaultName")
            let s = Snippet(id: id, name: label.isEmpty ? L10n.t("snip.imageDefaultName") : label, text: "", imageFile: name)
            saveSnippet(s)
            return s
        case .file:
            let text = (item.filePaths ?? []).joined(separator: "\n")
            let s = Snippet(name: String(item.previewText.prefix(30)), text: text)
            saveSnippet(s)
            return s
        default:
            let text = item.text ?? ""
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            let s = Snippet(name: String(firstLine.trimmingCharacters(in: .whitespaces).prefix(30)), text: text)
            saveSnippet(s)
            return s
        }
    }

    // MARK: Snippet import / export / sync

    private func transfer(_ s: Snippet) -> SnippetTransfer {
        SnippetTransfer(id: s.id, name: s.name, folder: s.folder, text: s.text,
                        imagePNG: s.imageFile.flatMap { ImageStore.data($0) },
                        createdAt: s.createdAt, updatedAt: s.updatedAt, isDeleted: s.isDeleted,
                        sortOrder: s.sortOrder)
    }

    /// Local transfers for a merge against `remote`: when a snippet's
    /// image file cannot be read locally, carry the remote image over
    /// instead of letting the merge/write-back strip it from the file.
    private func transfersPreservingImages(remote: [SnippetTransfer]) -> [SnippetTransfer] {
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return snippets.map { s in
            var t = transfer(s)
            if t.imagePNG == nil, s.imageFile != nil, !s.isDeleted,
               let remoteImage = remoteByID[s.id]?.imagePNG {
                t.imagePNG = remoteImage
            }
            return t
        }
    }

    private func snippet(from t: SnippetTransfer) -> Snippet {
        var s = Snippet(id: t.id, name: t.name, folder: t.folder, text: t.text, imageFile: nil,
                        date: t.createdAt, sortOrder: t.sortOrder)
        s.updatedAt = t.updatedAt
        s.isDeleted = t.isDeleted
        if let png = t.imagePNG, !t.isDeleted {
            let name = "snip-\(t.id.uuidString).png"
            let existing = ImageStore.data(name)
            if existing != png {
                ImageStore.save(png: png, name: name)
                ImageStore.invalidate(name)
            }
            s.imageFile = name
        } else if !t.isDeleted, let current = snippets.first(where: { $0.id == t.id }),
                  let file = current.imageFile {
            // The winning record carries no image bytes (e.g. the other
            // device could not read its file); keep the local image
            // rather than silently turning this into a text snippet.
            s.imageFile = file
        }
        return s
    }

    func exportArchive(includeDeleted: Bool = false) -> SnippetArchive {
        let list = SnippetOrdering.sorted(snippets.filter { includeDeleted || !$0.isDeleted },
                                          folderOrder: prefs.snippetFolderOrder)
            .map { transfer($0) }
        // The materialized display order travels with the archive; the
        // timestamp stays nil until the user actually reorders, so this
        // never overwrites another device's custom order.
        return SnippetArchive(version: 1, exportedAt: Date(), snippets: list,
                              folderOrder: folderDisplayOrder,
                              folderOrderUpdatedAt: prefs.snippetFolderOrderUpdatedAt)
    }

    func exportSnippets(to url: URL) throws {
        let data = try SnippetArchive.encoder().encode(exportArchive())
        try data.write(to: url, options: .atomic)
    }

    /// Applies the folder-order merge rule against an incoming archive.
    /// Returns whether the remote order was adopted.
    @discardableResult
    private func mergeFolderOrder(from archive: SnippetArchive) -> Bool {
        let result = FolderOrdering.merged(
            localOrder: prefs.snippetFolderOrder,
            localUpdatedAt: prefs.snippetFolderOrderUpdatedAt,
            remoteOrder: archive.folderOrder,
            remoteUpdatedAt: archive.folderOrderUpdatedAt)
        guard result.adoptedRemote else { return false }
        prefs.snippetFolderOrder = result.order
        prefs.snippetFolderOrderUpdatedAt = result.updatedAt
        objectWillChange.send()
        return true
    }

    func importSnippets(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let archive = try SnippetArchive.decoder().decode(SnippetArchive.self, from: data)
        let merged = SyncMerge.merge(local: transfersPreservingImages(remote: archive.snippets),
                                     remote: archive.snippets)
        snippets = merged.map { snippet(from: $0) }
        mergeFolderOrder(from: archive)
        materializeSnippetOrder()
        scheduleSnippetSave()
        return archive.snippets.count
    }

    static var iCloudRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    static var iCloudSnippetsFile: URL {
        iCloudRoot.appendingPathComponent("ClipPaw", isDirectory: true).appendingPathComponent("snippets.json")
    }

    /// The current sync target: the custom folder when one is chosen,
    /// otherwise iCloud Drive.
    var syncTarget: SyncTarget {
        SyncTarget.resolve(customFolderPath: prefs.syncFolderPath,
                           iCloudFile: AppState.iCloudSnippetsFile)
    }

    /// Two-way merge with the sync target's `snippets.json` — either
    /// `~/Library/Mobile Documents/com~apple~CloudDocs/ClipPaw/snippets.json`
    /// (iCloud) or `<custom folder>/snippets.json` (Google Drive /
    /// OneDrive / Dropbox etc., for accounts that cannot use iCloud,
    /// such as a Managed Apple Account syncing with Windows).
    func syncSnippets(userInitiated: Bool) {
        // With the storage key unreadable the local list is empty;
        // syncing would wipe the shared file.
        guard prefs.iCloudSync, !persistence.keyUnavailable else { return }
        let fm = FileManager.default
        let target = syncTarget
        let file = target.file
        let dir = file.deletingLastPathComponent()
        switch target {
        case .iCloud:
            guard fm.fileExists(atPath: AppState.iCloudRoot.path) else {
                if userInitiated { HUD.show(L10n.t("hud.iCloudMissing"), symbol: "exclamationmark.icloud") }
                return
            }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

            // Evicted (not downloaded) file: request download and try later.
            let placeholder = dir.appendingPathComponent(".snippets.json.icloud")
            if !fm.fileExists(atPath: file.path), fm.fileExists(atPath: placeholder.path) {
                try? fm.startDownloadingUbiquitousItem(at: file)
                if userInitiated { HUD.show(L10n.t("hud.iCloudDownloading"), symbol: "icloud.and.arrow.down") }
                return
            }
        case .customFolder:
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                NSLog("ClipPaw: sync folder unavailable: \(error)")
                if userInitiated {
                    HUD.show(L10n.t("hud.syncFolderError"), symbol: "exclamationmark.triangle")
                }
                return
            }
        }

        var remoteArchive: SnippetArchive?
        if fm.fileExists(atPath: file.path) {
            do {
                let data = try Data(contentsOf: file)
                remoteArchive = try SnippetArchive.decoder().decode(SnippetArchive.self, from: data)
            } catch {
                NSLog("ClipPaw: sync snippets unreadable: \(error)")
                if userInitiated { showSyncError(target) }
                return // never clobber a file we can't read
            }
        }
        let remote = remoteArchive?.snippets ?? []
        let local = transfersPreservingImages(remote: remote)
        let merged = SyncMerge.merge(local: local, remote: remote)
        let adoptedOrder = remoteArchive.map { mergeFolderOrder(from: $0) } ?? false
        if !SyncMerge.sameContent(merged, local) {
            snippets = merged.map { snippet(from: $0) }
            materializeSnippetOrder()
            persistence.save(snippets, to: AppPaths.snippetsFile)
        } else if adoptedOrder {
            objectWillChange.send()
        }
        // Write back when the snippets differ, or when a local custom
        // folder order is newer than the file's (an old version's archive
        // without an order counts as older). Equal timestamps keep each
        // side's own order without rewriting, so two devices that
        // reordered in the same second cannot bounce the file forever.
        let localOrderUpdatedAt = prefs.snippetFolderOrderUpdatedAt
        let remoteOrderUpdatedAt = remoteArchive?.folderOrderUpdatedAt
        let orderNeedsWrite = localOrderUpdatedAt != nil
            && (remoteOrderUpdatedAt == nil || remoteOrderUpdatedAt! < localOrderUpdatedAt!)
            && (remoteArchive?.folderOrder != folderDisplayOrder
                || remoteOrderUpdatedAt != localOrderUpdatedAt)
        // Also write when the file does not exist yet, so the other
        // device (e.g. Windows' file picker) has a file to point at
        // even when there are no snippets yet.
        if !SyncMerge.sameContent(merged, remote) || orderNeedsWrite || !fm.fileExists(atPath: file.path) {
            do {
                let archive = SnippetArchive(version: 1, exportedAt: Date(), snippets: merged,
                                             folderOrder: folderDisplayOrder,
                                             folderOrderUpdatedAt: localOrderUpdatedAt)
                try SnippetArchive.encoder().encode(archive).write(to: file, options: .atomic)
            } catch {
                NSLog("ClipPaw: sync write failed: \(error)")
                if userInitiated { showSyncError(target) }
                return
            }
        }
        if userInitiated {
            if target.isICloud {
                HUD.show(L10n.t("hud.iCloudSynced"), symbol: "checkmark.icloud")
            } else {
                HUD.show(L10n.t("hud.synced"), symbol: "arrow.triangle.2.circlepath")
            }
        }
    }

    private func showSyncError(_ target: SyncTarget) {
        if target.isICloud {
            HUD.show(L10n.t("hud.iCloudError"), symbol: "exclamationmark.icloud")
        } else {
            HUD.show(L10n.t("hud.syncError"), symbol: "exclamationmark.triangle")
        }
    }
}
