import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The ~400×470 frosted history panel: pill search field (+ filter button),
/// "…"/expand pill, chip row, and the list running to the bottom edge.
@MainActor struct PanelView: View {
    @ObservedObject var model: PanelModel
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Prefs
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            statusBanner
            list
        }
        .frame(width: PanelLayout.width, height: PanelLayout.height)
        .background(VisualEffectBackground(cornerRadius: PanelMetrics.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
        .overlay(
            // Temporary history mode: tinted outline so it is obvious at a glance.
            RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous)
                .strokeBorder(Color.purple.opacity(state.temporaryMode ? 0.8 : 0), lineWidth: 2)
        )
        .environment(\.panelFontScale, prefs.fontSize.scale)
        .onAppear { searchFocused = true }
        .onChange(of: model.focusToken) { _, _ in searchFocused = true }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                searchField
                menuPill
            }
            chipRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.t("panel.searchPlaceholder"), text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($searchFocused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if state.temporaryMode {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.purple)
                    .help(L10n.t("temp.active"))
            }
            filterMenu
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: PanelMetrics.searchHeight)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    /// Filter / sort button at the right end inside the search field.
    private var filterMenu: some View {
        Menu {
            ForEach(TypeFilter.allCases, id: \.self) { f in
                Button {
                    if !model.source.isHistory { model.source = .history }
                    model.filter = f
                } label: {
                    if model.filter == f {
                        Label(L10n.t(f.titleKey), systemImage: "checkmark")
                    } else {
                        Label(L10n.t(f.titleKey), systemImage: f.symbol)
                    }
                }
            }
        } label: {
            Image(systemName: model.filter == .all
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(model.filter == .all ? Color.secondary : Color.accentColor)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("panel.filterHelp"))
    }

    /// Adjacent pill: "…" menu + expand (show/hide preview) button.
    private var menuPill: some View {
        HStack(spacing: 2) {
            EllipsisMenu {
                panelMenuItems
            }
            .frame(width: 26, height: 26)
            Button {
                prefs.showPreview.toggle()
                AppController.shared.panel.updatePreviewVisibility()
            } label: {
                Image(systemName: prefs.showPreview
                      ? "arrow.down.right.and.arrow.up.left"
                      : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("panel.togglePreview"))
        }
        .padding(.horizontal, 6)
        .frame(height: PanelMetrics.searchHeight)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    /// Grouped so no builder block exceeds 10 children (works without variadic ViewBuilder).
    @ViewBuilder private var panelMenuItems: some View {
        Group {
            Button(L10n.t("menu.settings")) {
                AppController.shared.panel.hide()
                AppController.shared.showSettings()
            }
            Button(prefs.recordingPaused ? L10n.t("menu.resume") : L10n.t("menu.pause")) {
                AppController.shared.togglePause()
            }
            Button(state.temporaryMode ? L10n.t("temp.turnOff") : L10n.t("temp.turnOn")) {
                AppController.shared.setTemporaryMode(!state.temporaryMode)
            }
        }
        Divider()
        Group {
            Button(L10n.t("snip.newMenu")) {
                AppController.shared.panel.hide()
                AppController.shared.showSnippets(newSnippet: true)
            }
            Button(L10n.t("menu.snippets")) {
                AppController.shared.panel.hide()
                AppController.shared.showSnippets()
            }
            Button(L10n.t("folders.add")) { AppController.shared.addUserFolder() }
            if !prefs.userFolders.isEmpty {
                Menu(L10n.t("folders.remove")) {
                    ForEach(prefs.userFolders, id: \.self) { f in
                        Button((f as NSString).abbreviatingWithTildeInPath) {
                            prefs.userFolders.removeAll { $0 == f }
                        }
                    }
                }
            }
            Button(L10n.t("menu.ocr")) { AppController.shared.captureOCR() }
        }
        Divider()
        Button(L10n.t("panel.clearHistory")) { AppController.shared.confirmClearHistory() }
    }

    // MARK: Chips

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                historyChip
                ForEach(model.extraSources, id: \.self) { src in
                    sourceChip(src)
                }
            }
            .padding(.vertical, 1)
        }
        .frame(height: PanelMetrics.chipHeight + 2)
    }

    /// Composite clock + pin chip: clock = all history, pin = pinned only.
    private var historyChip: some View {
        HStack(spacing: 0) {
            chipSegment(symbol: "clock", source: .history, help: L10n.t("chip.history"))
            chipSegment(symbol: "pin", source: .pinned, help: L10n.t("chip.pinned"))
        }
        .padding(2)
        .frame(height: PanelMetrics.chipHeight)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    private func chipSegment(symbol: String, source: PanelSource, help: String) -> some View {
        let on = model.source == source
        return Button {
            model.onUserInteraction?()
            model.source = source
        } label: {
            Image(systemName: on ? symbol + ".fill" : symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(width: 34, height: PanelMetrics.chipHeight - 4)
                .background(Capsule(style: .continuous).fill(on ? Color.accentColor : Color.clear))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func sourceChip(_ src: PanelSource) -> some View {
        let on = model.source == src
        return Button {
            model.onUserInteraction?()
            model.source = src
        } label: {
            HStack(spacing: 6) {
                chipIcon(src, on: on)
                Text(chipTitle(src))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: PanelMetrics.chipHeight)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(Capsule(style: .continuous).fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { chipContextMenu(src) }
    }

    @ViewBuilder private func chipIcon(_ src: PanelSource, on: Bool) -> some View {
        switch src {
        case .snippets(let folder):
            Circle()
                .fill(on ? Color.white : FolderColor.color(for: folder))
                .frame(width: 8, height: 8)
        case .files:
            Image(systemName: "folder").font(.system(size: 11, weight: .semibold))
        case .history, .pinned:
            EmptyView()
        }
    }

    private func chipTitle(_ src: PanelSource) -> String {
        switch src {
        case .snippets(let folder): return folder.isEmpty ? L10n.t("chip.snippets") : folder
        case .files: return L10n.t("chip.files")
        case .history: return L10n.t("chip.history")
        case .pinned: return L10n.t("chip.pinned")
        }
    }

    @ViewBuilder private func chipContextMenu(_ src: PanelSource) -> some View {
        switch src {
        case .snippets(let folder):
            Button(L10n.t("snip.newMenu")) {
                AppController.shared.panel.hide()
                AppController.shared.showSnippets(newSnippet: true, newInFolder: folder)
            }
            Button(L10n.t("menu.snippets")) {
                AppController.shared.panel.hide()
                AppController.shared.showSnippets()
            }
        case .files:
            Button(L10n.t("folders.add")) { AppController.shared.addUserFolder() }
        case .history, .pinned:
            EmptyView()
        }
    }

    // MARK: Status banner (paused / no Accessibility)

    @ViewBuilder private var statusBanner: some View {
        if state.temporaryMode {
            banner(L10n.t("panel.tempBanner"), symbol: "eye.slash.circle.fill", tint: .purple) {
                AppController.shared.setTemporaryMode(false)
            }
        }
        if prefs.recordingPaused {
            banner(L10n.t("panel.paused"), symbol: "pause.circle.fill") { AppController.shared.togglePause() }
        } else if !PasteService.hasAccessibility && prefs.autoPaste {
            banner(L10n.t("panel.noAX"), symbol: "exclamationmark.triangle.fill") {
                AppController.shared.panel.hide()
                AppController.shared.showOnboarding()
            }
        }
    }

    private func banner(_ text: String, symbol: String, tint: Color = .orange, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: List

    private var list: some View {
        let numbers = model.selectionNumbers
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.rows.isEmpty {
                        emptyState
                    }
                    ForEach(model.rows) { row in
                        RowView(row: row,
                                selected: model.selection.contains(row.id),
                                badge: numbers[row.id])
                            .id(row.id)
                            .onTapGesture(count: 2) {
                                model.click(row)
                                AppController.shared.panel.commit(copyOnly: false)
                            }
                            .onTapGesture { model.click(row) }
                            .onDrag { AppController.shared.itemProvider(for: row) }
                            .contextMenu { contextMenu(for: row) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .onChange(of: model.scrollToken) { _, _ in
                if let id = model.cursorID {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: model.source == .files ? "folder" : "pawprint")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(emptyMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if model.query.isEmpty {
                switch model.source {
                case .snippets(let folder):
                    Button(L10n.t("snip.newMenu")) {
                        AppController.shared.panel.hide()
                        AppController.shared.showSnippets(newSnippet: true, newInFolder: folder)
                    }
                    .controlSize(.small)
                case .files:
                    Button(L10n.t("folders.add")) { AppController.shared.addUserFolder() }
                        .controlSize(.small)
                case .history, .pinned:
                    EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var emptyMessage: String {
        if !model.query.isEmpty { return L10n.t("panel.noResults") }
        switch model.source {
        case .history: return state.temporaryMode ? L10n.t("panel.tempEmpty") : L10n.t("panel.emptyHistory")
        case .pinned: return L10n.t("panel.emptyPinned")
        case .snippets: return L10n.t("panel.emptySnippets")
        case .files: return L10n.t("panel.emptyFolders")
        }
    }

    @ViewBuilder private func contextMenu(for row: PanelRow) -> some View {
        Button(L10n.t("action.paste")) {
            model.click(row); AppController.shared.panel.commit(copyOnly: false)
        }
        Button(L10n.t("action.copy")) {
            model.click(row); AppController.shared.panel.commit(copyOnly: true)
        }
        switch row {
        case .clip(let item):
            Button(item.pinned ? L10n.t("action.unpin") : L10n.t("action.pin")) {
                state.togglePin([item.id])
            }
            Button(L10n.t("action.edit")) {
                model.click(row); AppController.shared.panel.editCursor()
            }
            Button(L10n.t("action.saveAsSnippet")) {
                if let s = state.createSnippet(from: item) {
                    AppController.shared.panel.hide()
                    AppController.shared.showSnippets(select: s.id)
                }
            }
            if item.kind == .file, let first = item.filePaths?.first {
                Button(L10n.t("action.revealInFinder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
                }
            }
            if item.kind == .link, let s = item.text, let url = URL(string: s) {
                Button(L10n.t("action.openLink")) { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button(L10n.t("action.delete"), role: .destructive) {
                if item.pinned {
                    AppController.shared.panel.hide()
                    guard AppController.shared.confirmDelete(count: 1, includesPinned: true) else { return }
                }
                state.delete([item.id])
            }
        case .snippet(let s):
            Button(L10n.t("action.edit")) {
                AppController.shared.panel.hide()
                AppController.shared.showSnippets(select: s.id)
            }
            Divider()
            Button(L10n.t("action.delete"), role: .destructive) { state.deleteSnippets([s.id]) }
        case .file(let url, _):
            Button(L10n.t("action.revealInFinder")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Button(L10n.t("action.open")) { NSWorkspace.shared.open(url) }
        }
    }
}
