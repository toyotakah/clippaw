import AppKit
import Combine

/// What the panel list shows. Shown as the chip row under the search field:
/// the composite clock + pin chip (history / pinned), one chip per snippet
/// folder (colored dot), then Finder files.
enum PanelSource: Hashable {
    case history
    case pinned
    /// Snippets in a folder; "" = snippets without a folder.
    case snippets(String)
    /// Recent files from user-added Finder folders.
    case files

    var isHistory: Bool {
        switch self {
        case .history, .pinned: return true
        default: return false
        }
    }
}

enum TypeFilter: CaseIterable {
    case all, text, links, images, files, colors

    var titleKey: String {
        switch self {
        case .all: return "filter.all"
        case .text: return "filter.text"
        case .links: return "filter.links"
        case .images: return "filter.images"
        case .files: return "filter.files"
        case .colors: return "filter.colors"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.stack"
        case .text: return "text.alignleft"
        case .links: return "link"
        case .images: return "photo"
        case .files: return "doc"
        case .colors: return "paintpalette"
        }
    }

    func matches(_ kind: ClipKind) -> Bool {
        switch self {
        case .all: return true
        case .text: return kind == .text
        case .links: return kind == .link
        case .images: return kind == .image
        case .files: return kind == .file
        case .colors: return kind == .color
        }
    }
}

enum PanelRow: Identifiable {
    case clip(ClipItem)
    case snippet(Snippet)
    case file(URL, Date?)

    var id: String {
        switch self {
        case .clip(let c): return "c-" + c.id.uuidString
        case .snippet(let s): return "s-" + s.id.uuidString
        case .file(let u, _): return "f-" + u.path
        }
    }
}

@MainActor final class PanelModel: ObservableObject {
    @Published var query: String = ""
    @Published var source: PanelSource = .history { didSet { if oldValue != source { recompute(resetSelection: true) } } }
    @Published var filter: TypeFilter = .all { didSet { if oldValue != filter { recompute(resetSelection: true) } } }
    @Published private(set) var rows: [PanelRow] = []
    /// Chips after the history chip, in display order.
    @Published private(set) var extraSources: [PanelSource] = []
    @Published var selection: Set<String> = []
    @Published var cursorID: String?
    /// Bumped to ask the view to focus the search field.
    @Published var focusToken = 0
    /// Bumped to scroll the cursor row into view.
    @Published var scrollToken = 0

    /// Called on mouse clicks in the list (cancels the hotkey release-to-paste flow).
    var onUserInteraction: (() -> Void)?

    private var anchorIndex: Int?
    private var effectiveQuery = ""
    private var cancellables = Set<AnyCancellable>()

    private let state = AppState.shared
    private let prefs = Prefs.shared

    init() {
        $query
            .removeDuplicates()
            .debounce(for: .milliseconds(60), scheduler: RunLoop.main)
            .sink { [weak self] q in
                guard let self else { return }
                self.effectiveQuery = q
                self.recompute(resetSelection: true)
            }
            .store(in: &cancellables)

        // Each publisher is observed separately (no tuple-destructuring closures).
        // receive(on:) defers until the @Published value has actually been stored.
        state.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute(resetSelection: false) }
            .store(in: &cancellables)
        state.$snippets
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute(resetSelection: false) }
            .store(in: &cancellables)
        prefs.$snippetFolderNames
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute(resetSelection: false) }
            .store(in: &cancellables)
        prefs.$snippetFolderOrder
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute(resetSelection: false) }
            .store(in: &cancellables)
        prefs.$userFolders
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recompute(resetSelection: false) }
            .store(in: &cancellables)
    }

    func reset() {
        query = ""
        effectiveQuery = ""
        anchorIndex = nil
        if source != .history { source = .history }
        if filter != .all { filter = .all }
        recompute(resetSelection: true)
    }

    // MARK: Chips

    private func computeExtraSources() -> [PanelSource] {
        let snippets = state.visibleSnippets
        // Unfiled snippets get their own chip; with no snippets at all it is the entry point.
        let includeNoFolder = snippets.isEmpty || snippets.contains(where: { $0.folder.isEmpty })
        var folders = state.snippetFolders
        if prefs.snippetFolderOrderUpdatedAt != nil {
            // A manual folder order also positions the No Folder chip.
            if includeNoFolder { folders.append("") }
            folders = FolderOrdering.ordered(folders, order: prefs.snippetFolderOrder)
        } else if includeNoFolder {
            // Legacy layout: name-ordered folders, No Folder last.
            folders.append("")
        }
        return folders.map { PanelSource.snippets($0) } + [.files]
    }

    /// All chip targets in Tab order.
    var allSources: [PanelSource] { [.history, .pinned] + extraSources }

    // MARK: Rows

    private func matches(_ haystack: String, tokens: [String]) -> Bool {
        for t in tokens where haystack.range(of: t, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == nil {
            return false
        }
        return true
    }

    func recompute(resetSelection: Bool) {
        let extras = computeExtraSources()
        if extras != extraSources { extraSources = extras }
        if case .snippets = source, !extras.contains(source) {
            source = .history // didSet recomputes
            return
        }

        let tokens = effectiveQuery.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var newRows: [PanelRow] = []

        switch source {
        case .history, .pinned:
            // History is pure recency order (so ⌘⇧V cycling walks the newest items);
            // pinned items are marked with a pin and have their own chip.
            let onlyPinned = source == .pinned
            newRows = state.items
                .filter { (!onlyPinned || $0.pinned)
                    && filter.matches($0.kind)
                    && (tokens.isEmpty || matches($0.searchableText, tokens: tokens)) }
                .map { PanelRow.clip($0) }
        case .snippets(let folder):
            newRows = state.visibleSnippets
                .filter { $0.folder == folder && (tokens.isEmpty || matches($0.searchableText, tokens: tokens)) }
                .map { PanelRow.snippet($0) }
        case .files:
            let fm = FileManager.default
            var dated: [(URL, Date?)] = []
            for folderPath in prefs.userFolders {
                let dir = URL(fileURLWithPath: folderPath, isDirectory: true)
                guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                             options: [.skipsHiddenFiles]) else { continue }
                for u in urls where tokens.isEmpty || matches(u.lastPathComponent, tokens: tokens) {
                    let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    dated.append((u, date))
                }
            }
            dated.sort { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
            newRows = dated.prefix(80).map { PanelRow.file($0.0, $0.1) }
        }

        rows = newRows
        let ids = Set(newRows.map { $0.id })
        if resetSelection || cursorID == nil || !ids.contains(cursorID ?? "") {
            cursorID = newRows.first?.id
            if let c = cursorID { selection = [c] } else { selection = [] }
            anchorIndex = newRows.isEmpty ? nil : 0
            scrollToken += 1
        } else {
            selection = selection.intersection(ids)
            if selection.isEmpty, let c = cursorID { selection = [c] }
        }
    }

    // MARK: Selection

    var cursorIndex: Int? {
        guard let c = cursorID else { return nil }
        return rows.firstIndex { $0.id == c }
    }

    func move(_ delta: Int, extend: Bool) {
        guard !rows.isEmpty else { return }
        let current = cursorIndex ?? (delta > 0 ? -1 : rows.count)
        let next = min(rows.count - 1, max(0, current + delta))
        cursorID = rows[next].id
        if extend {
            let anchor = anchorIndex ?? current.clamped(0, rows.count - 1)
            let lo = min(anchor, next), hi = max(anchor, next)
            selection = Set(rows[lo...hi].map { $0.id })
            anchorIndex = anchor
        } else {
            selection = [rows[next].id]
            anchorIndex = next
        }
        scrollToken += 1
    }

    func click(_ row: PanelRow) {
        onUserInteraction?()
        let flags = NSEvent.modifierFlags
        guard let idx = rows.firstIndex(where: { $0.id == row.id }) else { return }
        if flags.contains(.command) {
            if selection.contains(row.id), selection.count > 1 { selection.remove(row.id) } else { selection.insert(row.id) }
            cursorID = row.id
        } else if flags.contains(.shift), let anchor = anchorIndex {
            let lo = min(anchor, idx), hi = max(anchor, idx)
            selection = Set(rows[lo...hi].map { $0.id })
            cursorID = row.id
        } else {
            selection = [row.id]
            cursorID = row.id
            anchorIndex = idx
        }
    }

    func selectAll() {
        selection = Set(rows.map { $0.id })
    }

    func cycleSource(_ delta: Int) {
        let all = allSources
        guard !all.isEmpty else { return }
        let i = all.firstIndex(of: source) ?? 0
        source = all[(i + delta + all.count) % all.count]
    }

    /// Selected rows in display order (cursor row if selection is empty).
    var selectedRows: [PanelRow] {
        let sel = selection.isEmpty ? Set([cursorID].compactMap { $0 }) : selection
        return rows.filter { sel.contains($0.id) }
    }

    /// 1-based badge numbers for a multi-selection, in display (= paste) order.
    /// Empty when fewer than two rows are selected.
    var selectionNumbers: [String: Int] {
        guard selection.count > 1 else { return [:] }
        var result: [String: Int] = [:]
        var n = 0
        for r in rows where selection.contains(r.id) {
            n += 1
            result[r.id] = n
        }
        return result
    }

    var cursorRow: PanelRow? {
        guard let i = cursorIndex else { return nil }
        return rows[i]
    }

    func row(at n: Int) -> PanelRow? {
        rows.indices.contains(n) ? rows[n] : nil
    }
}

extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(hi, Swift.max(lo, self)) }
}
