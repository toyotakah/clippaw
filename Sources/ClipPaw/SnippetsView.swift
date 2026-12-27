import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Snippet manager: folders, CRUD, import/export.
@MainActor struct SnippetsView: View {
    @ObservedObject private var state = AppState.shared
    let close: () -> Void

    @PawState private var selection: UUID?
    @PawState private var name = ""
    @PawState private var folder = ""
    @PawState private var text = ""
    @PawState private var dirty = false
    /// Snippet currently loaded into the editor (selection may already
    /// have moved on when autosave runs).
    @PawState private var loadedID: UUID?
    @PawState private var dropTargetID: UUID?

    private let startWithNew: Bool
    /// Folder for the snippet created by `startWithNew` (nil = folder of the current selection).
    private let newFolder: String?

    init(initialSelection: UUID?, startWithNew: Bool, newFolder: String? = nil, close: @escaping () -> Void) {
        self.close = close
        self.startWithNew = startWithNew
        self.newFolder = newFolder
        _selection = PawState(initialValue: initialSelection)
    }

    private struct FolderGroup: Identifiable {
        let folder: String
        let snippets: [Snippet]
        var id: String { folder }
    }

    private var groups: [FolderGroup] {
        let all = state.visibleSnippets
        var order: [String] = []
        var map: [String: [Snippet]] = [:]
        for s in all {
            if map[s.folder] == nil { order.append(s.folder) }
            map[s.folder, default: []].append(s)
        }
        return order.map { FolderGroup(folder: $0, snippets: map[$0] ?? []) }
    }

    private var selected: Snippet? { selection.flatMap { state.snippet($0) } }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(groups) { g in
                        Section {
                            ForEach(Array(g.snippets.enumerated()), id: \.element.id) { index, s in
                                HStack {
                                    Image(systemName: s.imageFile != nil ? "photo" : (Placeholders.hasPlaceholders(s.text) ? "curlybraces" : "text.alignleft"))
                                        .foregroundStyle(.secondary)
                                    Text(s.name.isEmpty ? L10n.t("snip.untitled") : s.name).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "line.3.horizontal")
                                        .foregroundStyle(.tertiary)
                                        .contentShape(Rectangle())
                                        .draggable(s.id.uuidString)
                                        .help(L10n.t("snipPage.reorderHelp"))
                                }
                                .tag(s.id)
                                .background(dropTargetID == s.id ? Color.accentColor.opacity(0.15) : Color.clear)
                                .dropDestination(for: String.self) { items, _ in
                                    guard let raw = items.first, let dragged = UUID(uuidString: raw) else { return false }
                                    state.moveSnippet(dragged, to: index, inFolder: g.folder)
                                    return true
                                } isTargeted: { targeted in
                                    dropTargetID = targeted ? s.id : nil
                                }
                                .contextMenu {
                                    Button(L10n.t("snip.moveUp")) { state.moveSnippet(s.id, by: -1) }
                                        .disabled(index == 0)
                                    Button(L10n.t("snip.moveDown")) { state.moveSnippet(s.id, by: 1) }
                                        .disabled(index == g.snippets.count - 1)
                                }
                            }
                        } header: {
                            // Positions count among the visible sections
                            // only; hidden folders (empty, or No Folder
                            // with no unfiled snippets) are skipped.
                            let visible = groups.map { $0.folder }
                            let index = visible.firstIndex(of: g.folder) ?? 0
                            HStack {
                                Text(g.folder.isEmpty ? L10n.t("section.noFolder") : g.folder)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button(L10n.t("snip.moveUp")) {
                                    state.moveSnippetFolder(g.folder, by: -1, among: visible)
                                }
                                .disabled(index == 0)
                                Button(L10n.t("snip.moveDown")) {
                                    state.moveSnippetFolder(g.folder, by: 1, among: visible)
                                }
                                .disabled(index == visible.count - 1)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 6) {
                    Button { newSnippet() } label: { Image(systemName: "plus") }
                        .help(L10n.t("snip.new"))
                    Button { deleteSelected() } label: { Image(systemName: "minus") }
                        .disabled(selected == nil)
                        .help(L10n.t("action.delete"))
                    Spacer()
                    EllipsisMenu(symbol: "ellipsis.circle") {
                        Button(L10n.t("snip.import")) { importJSON() }
                        Button(L10n.t("snip.export")) { exportJSON() }
                        Button(L10n.t("clipy.button")) { ClipyMigration.start() }
                        if Prefs.shared.iCloudSync {
                            Button(L10n.t("snip.syncNow")) { AppState.shared.syncSnippets(userInitiated: true) }
                        }
                    }
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 360)

            editor
                .frame(minWidth: 420)
        }
        .onAppear {
            if startWithNew { newSnippet(in: newFolder) } else { load(selection) }
        }
        .onChange(of: selection) { _, newValue in
            // Autosave unsaved edits instead of silently discarding them.
            if dirty, let loadedID, loadedID != newValue { saveLoaded() }
            load(newValue)
        }
        .onDisappear {
            if dirty { saveLoaded() }
        }
    }

    @ViewBuilder private var editor: some View {
        if let s = selected {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField(L10n.t("snip.name"), text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: name) { _, _ in dirty = true }
                    TextField(L10n.t("snip.folder"), text: $folder)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                        .onChange(of: folder) { _, _ in dirty = true }
                    EllipsisMenu(symbol: "folder") {
                        ForEach(state.snippetFolders, id: \.self) { f in
                            Button(f) { folder = f }
                        }
                    }
                    .disabled(state.snippetFolders.isEmpty)
                }
                if let f = s.imageFile, let img = ImageStore.image(f) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .underPageBackgroundColor))
                } else {
                    TextEditor(text: $text)
                        .font(.system(size: 13, design: .monospaced))
                        .border(Color.primary.opacity(0.1))
                        .onChange(of: text) { _, _ in dirty = true }
                    Text(L10n.t("snip.placeholderHelp"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if dirty { Text(L10n.t("snip.unsaved")).font(.caption).foregroundStyle(.orange) }
                    Spacer()
                    Button(L10n.t("common.save")) { save() }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!dirty)
                    Button(L10n.t("action.paste")) {
                        save()
                        guard let current = state.snippet(s.id) else { return }
                        close()
                        AppController.shared.deliver(rows: [.snippet(current)], copyOnly: false, target: nil)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(14)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "text.badge.star").font(.system(size: 36)).foregroundStyle(.tertiary)
                Text(L10n.t("snip.empty")).foregroundStyle(.secondary)
                Button(L10n.t("snip.new")) { newSnippet() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Actions

    private func load(_ id: UUID?) {
        guard let id, let s = state.snippet(id) else {
            loadedID = nil
            name = ""; folder = ""; text = ""
            mainAfter(0) { dirty = false }
            return
        }
        loadedID = id
        name = s.name
        folder = s.folder
        text = s.text
        // onChange handlers fire after this; reset dirty afterwards.
        mainAfter(0.05) { dirty = false }
    }

    private func save() { saveLoaded() }

    /// Saves the editor contents back to the snippet they were loaded
    /// from (not whatever happens to be selected now).
    private func saveLoaded() {
        guard let loadedID, let s = state.snippet(loadedID) else { return }
        var updated = s
        updated.name = name.trimmingCharacters(in: .whitespaces)
        updated.folder = folder.trimmingCharacters(in: .whitespaces)
        if s.imageFile == nil { updated.text = text }
        state.saveSnippet(updated)
        dirty = false
    }

    private func newSnippet(in folderOverride: String? = nil) {
        if dirty { save() }
        let s = Snippet(name: L10n.t("snip.newName"), folder: folderOverride ?? selected?.folder ?? "", text: "")
        state.saveSnippet(s)
        selection = s.id
        load(s.id)
    }

    private func deleteSelected() {
        guard let s = selected else { return }
        dirty = false
        loadedID = nil
        state.deleteSnippets([s.id])
        selection = state.visibleSnippets.first?.id
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let n = try state.importSnippets(from: url)
            HUD.show(L10n.f("hud.imported", n))
        } catch {
            HUD.show(L10n.t("hud.importFailed") + " " + error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "clippaw-snippets.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try state.exportSnippets(to: url)
            HUD.show(L10n.t("hud.exported"))
        } catch {
            HUD.show(error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }
}
