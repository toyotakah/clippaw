import AppKit
import Combine
import UniformTypeIdentifiers

/// Local usage statistics (panel opens / pastes). Stored encrypted next to the
/// history; never leaves the Mac. Events older than ~2 years are dropped.
@MainActor final class StatsStore: ObservableObject {
    static let shared = StatsStore()

    @Published private(set) var events: [StatEvent] = []
    private var saveToken = 0

    private init() {}

    private var persistence: Persistence { AppState.shared.persistence }

    func load() {
        let all = persistence.load([StatEvent].self, from: AppPaths.statsFile) ?? []
        let cutoff = Date().addingTimeInterval(-2 * 366 * 86_400)
        events = all.filter { $0.date >= cutoff }
    }

    func record(_ kind: StatKind, bundleID: String?) {
        events.append(StatEvent(date: Date(), kind: kind, bundleID: bundleID))
        scheduleSave()
    }

    func reset() {
        events = []
        scheduleSave()
    }

    func saveNow() {
        saveToken += 1
        persistence.save(events, to: AppPaths.statsFile)
    }

    private func scheduleSave() {
        saveToken += 1
        let t = saveToken
        mainAfter(2.0) { [weak self] in
            guard let self, self.saveToken == t else { return }
            self.persistence.save(self.events, to: AppPaths.statsFile)
        }
    }
}

enum EditorDraftKind: String, Codable {
    case text, image, color
}

/// The last editor session, persisted (encrypted) so ⇧⌘E can resume it — also after a restart.
struct EditorDraft: Codable {
    var kind: EditorDraftKind
    /// Text (text editor) or color string (color editor).
    var text: String?
    /// Current image (image editor), PNG.
    var imagePNG: Data?
    /// History item the editor was opened from (for "Save to History").
    var itemID: UUID?
    var updatedAt: Date
}

/// Editors push their state here while open; the draft is cleared once its content
/// is delivered (paste / save to history). Closing an editor keeps the draft.
@MainActor final class EditorDrafts {
    static let shared = EditorDrafts()

    private(set) var current: EditorDraft?
    private var token = 0

    private init() {}

    private var persistence: Persistence { AppState.shared.persistence }

    func load() {
        current = persistence.load(EditorDraft.self, from: AppPaths.draftFile)
    }

    func updateText(_ text: String, itemID: UUID?) {
        update(EditorDraft(kind: .text, text: text, imagePNG: nil, itemID: itemID, updatedAt: Date()))
    }

    func updateColor(_ value: String) {
        update(EditorDraft(kind: .color, text: value, imagePNG: nil, itemID: nil, updatedAt: Date()))
    }

    /// PNG encoding is deferred until the debounce fires (images can be large).
    func updateImage(_ image: CGImage, itemID: UUID?) {
        token += 1
        let t = token
        mainAfter(0.8) { [weak self] in
            guard let self, self.token == t else { return }
            guard let png = ImageOps.encode(image, type: .png) else { return }
            let draft = EditorDraft(kind: .image, text: nil, imagePNG: png, itemID: itemID, updatedAt: Date())
            self.current = draft
            self.persistence.save(draft, to: AppPaths.draftFile)
        }
    }

    func clear() {
        token += 1
        current = nil
        persistence.remove(AppPaths.draftFile)
    }

    private func update(_ draft: EditorDraft) {
        current = draft
        token += 1
        let t = token
        mainAfter(0.6) { [weak self] in
            guard let self, self.token == t, let current = self.current else { return }
            self.persistence.save(current, to: AppPaths.draftFile)
        }
    }

    /// Writes any pending draft immediately (on quit).
    func flush() {
        guard let current else { return }
        token += 1
        persistence.save(current, to: AppPaths.draftFile)
    }
}
