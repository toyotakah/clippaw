import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
    case settings, snippets, statistics, about
    var id: String { rawValue }
    var titleKey: String { "settings.page." + rawValue }

    var symbol: String {
        switch self {
        case .settings: return "gearshape"
        case .snippets: return "folder"
        case .statistics: return "chart.bar"
        case .about: return "info.circle"
        }
    }
}

/// Settings window: sidebar (Settings / Snippets & Folders / Statistics / About) + page.
@MainActor struct SettingsView: View {
    @PawState private var page: SettingsPage?

    init(initialPage: SettingsPage = .settings) {
        _page = PawState(initialValue: initialPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $page) {
                ForEach(SettingsPage.allCases) { p in
                    Label(L10n.t(p.titleKey), systemImage: p.symbol)
                        .tag(p)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 200)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    @ViewBuilder private var detail: some View {
        switch page ?? .settings {
        case .settings: GeneralSettingsPage()
        case .snippets: SnippetsSettingsPage()
        case .statistics: StatisticsPage()
        case .about: AboutPage()
        }
    }
}

// MARK: - Settings page (one long scroll)

@MainActor private struct GeneralSettingsPage: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var state: AppState
    @PawState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @PawState private var loginError: String?

    var body: some View {
        Form {
            shortcutsSection
            appearanceSection
            historySection
            privacySection
        }
        .formStyle(.grouped)
        .onChange(of: prefs.retentionPolicy) { _, _ in state.prune() }
        .onChange(of: prefs.oneHandedPaste) { _, _ in AppController.shared.registerHotKeys() }
    }

    // MARK: Shortcuts

    private var shortcutsSection: some View {
        Section(L10n.t("settings.sec.shortcuts")) {
            ShortcutRow(title: L10n.t("settings.hkPanel"), detail: L10n.t("settings.hkPanelHelp"),
                        combo: $prefs.panelHotKey, defaultCombo: HotKeyCombo.defaultPanel)
            subToggle(L10n.t("settings.oneHanded"), detail: L10n.t("settings.oneHandedHelp"), isOn: $prefs.oneHandedPaste)
            ShortcutRow(title: L10n.t("settings.hkResume"), detail: L10n.t("settings.hkResumeHelp"),
                        combo: $prefs.resumeEditHotKey, defaultCombo: HotKeyCombo.defaultResumeEdit)
            ShortcutRow(title: L10n.t("settings.hkEdit"), detail: L10n.t("settings.hkEditHelp"),
                        combo: $prefs.editHotKey, defaultCombo: HotKeyCombo.defaultEdit)
            ShortcutRow(title: L10n.t("settings.hkColor"), detail: L10n.t("settings.hkColorHelp"),
                        combo: $prefs.colorPickerHotKey, defaultCombo: HotKeyCombo.defaultColorPicker)
            ShortcutRow(title: L10n.t("settings.hkOCR"), detail: L10n.t("settings.hkOCRHelp"),
                        combo: $prefs.ocrHotKey, defaultCombo: HotKeyCombo.defaultOCR)
            subToggle(L10n.t("settings.ocrSound"), detail: nil, isOn: $prefs.ocrSound)
            VStack(alignment: .leading, spacing: 2) {
                Picker(L10n.t("settings.deleteShortcut"), selection: $prefs.deleteShortcut) {
                    ForEach(DeleteShortcut.allCases, id: \.self) { s in
                        Text(L10n.t(s.titleKey)).tag(s)
                    }
                }
                Text(L10n.t("settings.deleteShortcutHelp")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(L10n.t("settings.panelKeys")) {
                Text(L10n.t("settings.panelKeysList"))
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func subToggle(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.leading, 18)
    }

    // MARK: Appearance & behavior

    private var appearanceSection: some View {
        Section(L10n.t("settings.sec.appearance")) {
            Picker(L10n.t("settings.appearance"), selection: $prefs.appearance) {
                ForEach(AppearanceMode.allCases, id: \.self) { m in
                    Text(L10n.t(m.titleKey)).tag(m)
                }
            }
            .pickerStyle(.segmented)
            Picker(L10n.t("settings.fontSize"), selection: $prefs.fontSize) {
                ForEach(PanelFontSize.allCases, id: \.self) { s in
                    Text(L10n.t(s.titleKey)).tag(s)
                }
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 2) {
                Picker(L10n.t("settings.panelPosition"), selection: $prefs.panelPosition) {
                    ForEach(PanelPosition.allCases, id: \.self) { p in
                        Text(L10n.t(p.titleKey)).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                Text(L10n.t("settings.panelPositionHelp")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L10n.t("settings.menuBar"), isOn: $prefs.showMenuBarIcon)
                if !prefs.showMenuBarIcon {
                    Text(L10n.t("settings.menuBarHelp")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L10n.t("settings.launchAtLogin"), isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L10n.t("settings.autoPaste"), isOn: $prefs.autoPaste)
                Text(L10n.t(prefs.autoPaste ? "settings.autoPasteOnHelp" : "settings.autoPasteOffHelp"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(L10n.t("settings.doubleCopy"), isOn: $prefs.doubleCopyEnabled)
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if on && SMAppService.mainApp.status == .requiresApproval {
            loginError = L10n.t("settings.loginApproval")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: History

    private var historySection: some View {
        Section(L10n.t("settings.sec.history")) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(L10n.t("settings.tempMode"))
                        if state.temporaryMode {
                            Text(L10n.t("settings.tempModeOn"))
                                .font(.caption.bold())
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.purple))
                        }
                    }
                    Text(L10n.t("settings.tempModeHelp")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(state.temporaryMode ? L10n.t("temp.turnOff") : L10n.t("temp.turnOn")) {
                    AppController.shared.setTemporaryMode(!state.temporaryMode)
                }
            }

            Picker(L10n.t("settings.keepFor"), selection: retentionBinding(
                get: { prefs.maxDays },
                set: { prefs.maxDays = $0 },
                policy: { RetentionPolicy(maxItems: max(0, prefs.maxItems), maxDays: max(0, $0), maxImageDays: 0) })) {
                ForEach(options(Prefs.dayOptions, current: prefs.maxDays), id: \.self) { n in
                    Text(Self.daysLabel(n)).tag(n)
                }
            }
            Picker(L10n.t("settings.maxItemsPicker"), selection: retentionBinding(
                get: { prefs.maxItems },
                set: { prefs.maxItems = $0 },
                policy: { RetentionPolicy(maxItems: max(0, $0), maxDays: max(0, prefs.maxDays), maxImageDays: 0) })) {
                ForEach(options(Prefs.itemOptions, current: prefs.maxItems), id: \.self) { n in
                    Text(Self.itemsLabel(n)).tag(n)
                }
            }
            Text(L10n.t("settings.retentionHelp")).font(.caption).foregroundStyle(.secondary)

            HStack {
                Toggle(L10n.t("settings.screenshotsAuto"), isOn: $prefs.screenshotsEnabled)
                Spacer()
                Label(FileManager.default.displayName(atPath: prefs.screenshotsFolder), systemImage: "folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help((prefs.screenshotsFolder as NSString).abbreviatingWithTildeInPath)
                Menu {
                    Button(L10n.t("settings.chooseFolder")) { chooseScreenshotFolder() }
                    Button(L10n.t("settings.resetFolder")) { prefs.screenshotsFolder = Prefs.systemScreenshotFolder() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            Toggle(L10n.t("settings.ocrImages"), isOn: $prefs.ocrCopiedImages)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("clipy.rowTitle"))
                    Text(L10n.t("clipy.rowHelp"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(L10n.t("clipy.button")) { ClipyMigration.start() }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("settings.clearHistoryTitle"))
                    Text(L10n.f("settings.historyCount", state.items.count))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.t("settings.clearButton")) { AppController.shared.runClearHistoryAlert() }
            }
        }
    }

    /// Retention pickers confirm before a change that would immediately
    /// delete history items; cancelling leaves the setting untouched.
    private func retentionBinding(get: @escaping () -> Int,
                                  set: @escaping (Int) -> Void,
                                  policy: @escaping (Int) -> RetentionPolicy) -> Binding<Int> {
        Binding(get: get, set: { newValue in
            guard newValue != get() else { return }
            let removed = Retention.prune(state.items, policy: policy(newValue)).removed.count
            if removed > 0 {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.f("settings.retentionConfirm", removed)
                alert.addButton(withTitle: L10n.t("settings.retentionApply"))
                alert.addButton(withTitle: L10n.t("common.cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            set(newValue)
        })
    }

    private func options(_ base: [Int], current: Int) -> [Int] {
        base.contains(current) ? base : base + [current]
    }

    static func daysLabel(_ n: Int) -> String { RetentionLabels.days(n) }

    static func itemsLabel(_ n: Int) -> String { RetentionLabels.items(n) }

    private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: prefs.screenshotsFolder)
        if panel.runModal() == .OK, let url = panel.url {
            prefs.screenshotsFolder = url.path
        }
    }

    // MARK: Privacy

    private var privacySection: some View {
        Section(L10n.t("settings.sec.privacy")) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L10n.t("settings.linkTitles"), isOn: $prefs.fetchLinkTitles)
                Text(L10n.t("settings.linkTitlesHelp")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("settings.perApp"))
                Text(L10n.t("settings.perAppHelp")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(prefs.appRules) { rule in
                AppRuleRow(rule: rule,
                           mode: Binding(get: { currentMode(rule.bundleID) },
                                         set: { setMode($0, for: rule.bundleID) }),
                           remove: { prefs.appRules.removeAll { $0.bundleID == rule.bundleID } })
            }
            HStack {
                Spacer()
                Button(L10n.t("settings.addApp")) { chooseApps() }
            }
        }
    }

    private func currentMode(_ bundleID: String) -> AppRecordMode {
        prefs.appRules.first { $0.bundleID == bundleID }?.mode ?? .record
    }

    private func setMode(_ mode: AppRecordMode, for bundleID: String) {
        guard let i = prefs.appRules.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        prefs.appRules[i].mode = mode
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bid = Bundle(url: url)?.bundleIdentifier,
                  !prefs.appRules.contains(where: { $0.bundleID == bid }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            prefs.appRules.append(AppRule(bundleID: bid, name: name, mode: .never))
        }
    }
}

@MainActor private struct ShortcutRow: View {
    let title: String
    let detail: String
    @Binding var combo: HotKeyCombo?
    let defaultCombo: HotKeyCombo?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HotKeyRecorder(combo: $combo)
            Button {
                combo = defaultCombo
                AppController.shared.registerHotKeys()
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .help(L10n.t("settings.resetDefault"))
            .opacity(combo == defaultCombo ? 0 : 1)
            .disabled(combo == defaultCombo)
        }
    }
}

@MainActor private struct AppRuleRow: View {
    let rule: AppRule
    @Binding var mode: AppRecordMode
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let icon = AppIconCache.icon(bundleID: rule.bundleID) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: "app.dashed").frame(width: 18, height: 18).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(AppIconCache.displayName(bundleID: rule.bundleID) ?? rule.name).lineLimit(1)
                Text(rule.bundleID).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Picker("", selection: $mode) {
                ForEach(AppRecordMode.allCases, id: \.self) { m in
                    Text(L10n.t(m.titleKey)).tag(m)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 190)
            Button(action: remove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help(L10n.t("action.delete"))
        }
    }
}

/// Click, then press a key combination (must include ⌘, ⌥ or ⌃). Esc cancels; ⓧ turns the shortcut off.
@MainActor struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo?
    @PawState private var recording = false
    @PawState private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? L10n.t("settings.pressKeys") : (combo?.display ?? L10n.t("settings.hkOff")))
                    .frame(minWidth: 80)
                    .monospaced()
            }
            .buttonStyle(.bordered)
            .tint(recording ? Color.accentColor : Color.secondary)
            Button {
                combo = nil
                AppController.shared.registerHotKeys()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(L10n.t("settings.hkClear"))
            .opacity(combo == nil || recording ? 0 : 1)
            .disabled(combo == nil || recording)
        }
        .onDisappear { stop() }
    }

    private func start() {
        AppController.shared.suspendHotKeys()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let consumed = MainActor.assumeIsolated { handle(event) }
            return consumed ? nil : event
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard recording else { return false }
        if event.keyCode == 53 { stop(); return true } // Esc
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.intersection([.command, .option, .control]).isEmpty else {
            NSSound.beep()
            return true
        }
        let new = HotKeyCombo(keyCode: UInt32(event.keyCode),
                              carbonModifiers: KeyMapping.carbonModifiers(from: flags),
                              keyLabel: KeyMapping.label(for: event))
        // Already used by another ClipPaw shortcut.
        let p = Prefs.shared
        let others = [p.panelHotKey, p.resumeEditHotKey, p.editHotKey, p.colorPickerHotKey, p.ocrHotKey].compactMap { $0 }
        if new != combo && others.contains(new) {
            NSSound.beep()
            return true
        }
        combo = new
        stop()
        return true
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording {
            recording = false
        }
        AppController.shared.registerHotKeys()
    }
}

/// Labels for the retention pickers (also used by the Clipy migration alert).
enum RetentionLabels {
    static func days(_ n: Int) -> String {
        if n <= 0 { return L10n.t("retention.forever") }
        if n == 365 { return L10n.t("retention.year") }
        return L10n.f("retention.days", n)
    }

    static func items(_ n: Int) -> String {
        if n <= 0 { return L10n.t("retention.unlimited") }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = L10n.locale
        return L10n.f("retention.items", f.string(from: NSNumber(value: n)) ?? String(n))
    }
}

// MARK: - Snippets & folders page

@MainActor private struct SnippetsSettingsPage: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var state: AppState

    enum Entry: Hashable {
        case snippets(String)
        case finder(String)
    }

    @PawState private var selection: Entry? = .snippets("")
    @PawState private var askNewFolder = false
    @PawState private var newFolderName = ""
    @PawState private var askICloud = false
    @PawState private var dropTargetID: UUID?
    @PawState private var dropTargetFolder: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(spacing: 0) {
                folderList
                    .frame(width: 230)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            syncRow
        }
        .padding(20)
        .alert(L10n.t("snipPage.newFolder"), isPresented: $askNewFolder) {
            TextField(L10n.t("snip.folder"), text: $newFolderName)
            Button(L10n.t("common.add")) {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                if state.createSnippetFolder(name) { selection = .snippets(name) }
                newFolderName = ""
            }
            Button(L10n.t("common.cancel"), role: .cancel) { newFolderName = "" }
        }
        .alert(L10n.t("snipPage.iCloudConfirm"), isPresented: $askICloud) {
            Button(L10n.t("snipPage.iCloudEnable")) {
                prefs.iCloudSync = true
                state.syncSnippets(userInitiated: true)
            }
            Button(L10n.t("common.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t("settings.iCloudHelp") + "\n" + (AppState.iCloudSnippetsFile.path as NSString).abbreviatingWithTildeInPath
                 + "\n\n" + L10n.t("settings.syncFolderHelp"))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(L10n.t("snipPage.title")).font(.title2.bold())
            Spacer()
            Menu {
                Button(L10n.t("snip.import")) { importJSON() }
                Button(L10n.t("snip.export")) { exportJSON() }
                Button(L10n.t("clipy.button")) { ClipyMigration.start() }
                Divider()
                Button(L10n.t("folders.add")) { addFinderFolder() }
            } label: {
                Text(L10n.t("snipPage.more"))
            }
            .fixedSize()
            Button(L10n.t("snipPage.newFolder")) { askNewFolder = true }
            Button(L10n.t("snipPage.addSnippet")) {
                var folder = ""
                if case .snippets(let f) = selection { folder = f }
                AppController.shared.showSnippets(newSnippet: true, newInFolder: folder)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Folder list

    private var folderList: some View {
        List(selection: $selection) {
            Section(L10n.t("snipPage.snippetFolders")) {
                let folders = state.folderDisplayOrder
                ForEach(Array(folders.enumerated()), id: \.element) { index, f in
                    folderRow(name: f.isEmpty ? L10n.t("section.noFolder") : f,
                              symbol: f.isEmpty ? "tray" : "folder.fill",
                              color: f.isEmpty ? .gray : FolderColor.color(for: f),
                              count: state.snippetCount(inFolder: f), movable: f)
                        .tag(Entry.snippets(f))
                        .background(dropTargetFolder == f ? Color.accentColor.opacity(0.15) : Color.clear)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, raw.hasPrefix("folder:") else { return false }
                            state.moveSnippetFolder(String(raw.dropFirst("folder:".count)), to: index)
                            return true
                        } isTargeted: { targeted in
                            dropTargetFolder = targeted ? f : nil
                        }
                        .contextMenu {
                            Button(L10n.t("snip.moveUp")) { state.moveSnippetFolder(f, by: -1) }
                                .disabled(index == 0)
                            Button(L10n.t("snip.moveDown")) { state.moveSnippetFolder(f, by: 1) }
                                .disabled(index == folders.count - 1)
                            if !f.isEmpty {
                                Divider()
                                Button(L10n.t("snipPage.deleteFolder"), role: .destructive) {
                                    state.deleteSnippetFolder(f)
                                    selection = .snippets("")
                                }
                            }
                        }
                }
            }
            Section(L10n.t("snipPage.finderFolders")) {
                ForEach(prefs.userFolders, id: \.self) { path in
                    folderRow(name: FileManager.default.displayName(atPath: path), symbol: "folder",
                              color: .accentColor, count: nil)
                        .help((path as NSString).abbreviatingWithTildeInPath)
                        .tag(Entry.finder(path))
                        .contextMenu {
                            Button(L10n.t("action.revealInFinder")) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                            Button(L10n.t("folders.remove"), role: .destructive) {
                                prefs.userFolders.removeAll { $0 == path }
                                selection = .snippets("")
                            }
                        }
                }
                Button {
                    addFinderFolder()
                } label: {
                    Label(L10n.t("folders.add"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }
        }
        .listStyle(.sidebar)
    }

    /// `movable` is the snippet folder name whose ≡ handle drags to
    /// reorder (nil = not reorderable, e.g. Finder folders).
    private func folderRow(name: String, symbol: String, color: Color, count: Int?,
                           movable: String? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(name).lineLimit(1)
            Spacer()
            if let count {
                Text("\(count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if let movable {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .contentShape(Rectangle())
                    .draggable("folder:" + movable)
                    .help(L10n.t("snipPage.reorderHelp"))
            }
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        switch selection ?? .snippets("") {
        case .snippets(let folder):
            snippetList(folder)
        case .finder(let path):
            fileList(path)
        }
    }

    @ViewBuilder private func snippetList(_ folder: String) -> some View {
        let list = state.visibleSnippets(inFolder: folder)
        if list.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "text.badge.star").font(.system(size: 30)).foregroundStyle(.tertiary)
                Text(L10n.t("panel.emptySnippets")).foregroundStyle(.secondary)
                Button(L10n.t("snipPage.addSnippet")) {
                    AppController.shared.showSnippets(newSnippet: true, newInFolder: folder)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text(L10n.t("snipPage.reorderHelp"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                List {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, s in
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.tertiary)
                                .frame(width: 18)
                                .contentShape(Rectangle())
                                .draggable(s.id.uuidString)
                                .help(L10n.t("snipPage.reorderHelp"))
                            Image(systemName: s.imageFile != nil ? "photo" : (Placeholders.hasPlaceholders(s.text) ? "curlybraces" : "text.alignleft"))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.name.isEmpty ? L10n.t("snip.untitled") : s.name).lineLimit(1)
                                if s.imageFile == nil {
                                    Text(s.text.split(whereSeparator: { $0.isNewline }).joined(separator: " "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Button(L10n.t("action.editShort")) {
                                AppController.shared.showSnippets(select: s.id)
                            }
                            .buttonStyle(.borderless)
                        }
                        .contentShape(Rectangle())
                        .background(dropTargetID == s.id ? Color.accentColor.opacity(0.15) : Color.clear)
                        .onTapGesture(count: 2) { AppController.shared.showSnippets(select: s.id) }
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let dragged = UUID(uuidString: raw) else { return false }
                            state.moveSnippet(dragged, to: index, inFolder: folder)
                            return true
                        } isTargeted: { targeted in
                            dropTargetID = targeted ? s.id : nil
                        }
                        .contextMenu {
                            Button(L10n.t("action.editShort")) {
                                AppController.shared.showSnippets(select: s.id)
                            }
                            Divider()
                            Button(L10n.t("snip.moveUp")) { state.moveSnippet(s.id, by: -1) }
                                .disabled(index == 0)
                            Button(L10n.t("snip.moveDown")) { state.moveSnippet(s.id, by: 1) }
                                .disabled(index == list.count - 1)
                            Divider()
                            Button(L10n.t("action.delete"), role: .destructive) {
                                state.deleteSnippets([s.id])
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(L10n.t("action.delete"), role: .destructive) {
                                state.deleteSnippets([s.id])
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func fileList(_ path: String) -> some View {
        let files = Self.recentFiles(in: path)
        if files.isEmpty {
            Text(L10n.t("snipPage.noFiles")).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(files, id: \.self) { url in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable().frame(width: 18, height: 18)
                        Text(url.lastPathComponent).lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
                    .contextMenu {
                        Button(L10n.t("action.open")) { NSWorkspace.shared.open(url) }
                        Button(L10n.t("action.revealInFinder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
            }
        }
    }

    /// Newest first, at most 200.
    static func recentFiles(in path: String) -> [URL] {
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        let dated = urls.map { u -> (URL, Date) in
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (u, d ?? .distantPast)
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(200).map { $0.0 }
    }

    // MARK: Sync (iCloud Drive or a custom folder)

    private var usesCustomSyncFolder: Bool {
        !prefs.syncFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var syncTitle: String {
        guard prefs.iCloudSync else { return L10n.t("snipPage.iCloudOff") }
        return L10n.t(usesCustomSyncFolder ? "snipPage.syncOnCustom" : "snipPage.iCloudOn")
    }

    private var syncDestination: String {
        let path = state.syncTarget.file.path
        return (path as NSString).abbreviatingWithTildeInPath
    }

    private var syncRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: prefs.iCloudSync
                      ? (usesCustomSyncFolder ? "folder.fill" : "checkmark.icloud")
                      : "icloud.slash")
                    .font(.system(size: 18))
                    .foregroundStyle(prefs.iCloudSync ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(syncTitle)
                    Text(L10n.f("settings.snippetCount", state.visibleSnippets.count)
                         + " · " + syncDestination)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if prefs.iCloudSync {
                    Button(L10n.t("snip.syncNow")) { state.syncSnippets(userInitiated: true) }
                    Button(L10n.t("snipPage.iCloudDisable")) { prefs.iCloudSync = false }
                } else {
                    Button(L10n.t("snipPage.iCloudTurnOn")) {
                        if usesCustomSyncFolder {
                            prefs.iCloudSync = true
                            state.syncSnippets(userInitiated: true)
                        } else {
                            askICloud = true
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button(L10n.t("snipPage.syncChooseFolder")) { chooseSyncFolder() }
                if usesCustomSyncFolder {
                    Button(L10n.t("snipPage.syncUseICloud")) {
                        prefs.syncFolderPath = ""
                        if prefs.iCloudSync { state.syncSnippets(userInitiated: true) }
                    }
                }
            }
        }
    }

    /// Pick a synced folder (Google Drive / OneDrive / Dropbox etc.) as
    /// the sync target instead of iCloud Drive; turns sync on.
    private func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.t("snipPage.syncFolderPrompt")
        panel.message = L10n.t("snipPage.syncFolderMessage")
        if usesCustomSyncFolder {
            panel.directoryURL = URL(fileURLWithPath: prefs.syncFolderPath, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prefs.syncFolderPath = url.path
        prefs.iCloudSync = true
        state.syncSnippets(userInitiated: true)
    }

    // MARK: Actions

    private func addFinderFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.t("common.add")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !prefs.userFolders.contains(url.path) {
            prefs.userFolders.append(url.path)
        }
        if let first = panel.urls.first { selection = .finder(first.path) }
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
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

// MARK: - Statistics page

@MainActor private struct StatisticsPage: View {
    @EnvironmentObject var stats: StatsStore
    @PawState private var metric: StatKind = .open
    @PawState private var month = MonthKey.containing(Date(), calendar: Calendar.current)
    @PawState private var confirmReset = false

    private var calendar: Calendar { Calendar.current }

    private var monthTitle: String {
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate("yMMMM")
        return f.string(from: month.firstDay(calendar))
    }

    private var isCurrentMonth: Bool { month == MonthKey.containing(Date(), calendar: calendar) }

    var body: some View {
        let days = StatsMath.dailyCounts(stats.events, kind: metric, month: month, calendar: calendar)
        let total = days.reduce(0) { $0 + $1.count }
        let apps = StatsMath.topApps(stats.events, kind: metric, month: month, calendar: calendar)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Text(L10n.t("settings.page.statistics")).font(.title2.bold())
                    Spacer()
                    Picker(L10n.t("stats.metric"), selection: $metric) {
                        ForEach(StatKind.allCases, id: \.self) { k in
                            Text(L10n.t(k.titleKey)).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 280)
                }

                HStack(spacing: 8) {
                    Button { month = month.adding(months: -1, calendar: calendar) } label: {
                        Image(systemName: "chevron.left")
                    }
                    Text(monthTitle).font(.headline).frame(minWidth: 120)
                    Button { month = month.adding(months: 1, calendar: calendar) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(isCurrentMonth)
                    Spacer()
                    Button(L10n.t("stats.copyImage")) {
                        copyChart(days: days, total: total)
                    }
                    Menu {
                        Button(L10n.t("stats.copyImage")) { copyChart(days: days, total: total) }
                        Button(L10n.t("stats.saveImage")) { saveChart(days: days, total: total) }
                        Divider()
                        Button(L10n.t("stats.reset"), role: .destructive) { confirmReset = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                StatsChartCard(title: L10n.t(metric.titleKey), subtitle: monthTitle, days: days, total: total)
                    .frame(height: 260)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t(metric == .open ? "stats.topAppsOpen" : "stats.topAppsPaste")).font(.headline)
                    if apps.isEmpty {
                        Text(L10n.t("stats.noData")).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                            HStack(spacing: 8) {
                                Text("\(index + 1)").font(.caption).foregroundStyle(.secondary).frame(width: 18)
                                if let icon = AppIconCache.icon(bundleID: app.bundleID) {
                                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: "app.dashed").frame(width: 18, height: 18).foregroundStyle(.secondary)
                                }
                                Text(AppIconCache.displayName(bundleID: app.bundleID) ?? app.bundleID).lineLimit(1)
                                Spacer()
                                Text(L10n.f("stats.times", app.count)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Text(L10n.t("stats.privacy")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .confirmationDialog(L10n.t("stats.resetConfirm"), isPresented: $confirmReset) {
            Button(L10n.t("stats.reset"), role: .destructive) { stats.reset() }
            Button(L10n.t("common.cancel"), role: .cancel) {}
        }
    }

    /// The chart card rendered off-screen in fixed light colors.
    private func chartPNG(days: [DayCount], total: Int) -> Data? {
        let card = StatsChartCard(title: L10n.t(metric.titleKey), subtitle: monthTitle, days: days, total: total,
                                  fixedLight: true)
            .frame(width: 640, height: 300)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    private func copyChart(days: [DayCount], total: Int) {
        guard let png = chartPNG(days: days, total: total) else { NSSound.beep(); return }
        PasteService.write(.image(png), marker: "stats")
        HUD.show(L10n.t("hud.copied"), symbol: "chart.bar")
    }

    private func saveChart(days: [DayCount], total: Int) {
        guard let png = chartPNG(days: days, total: total) else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ClipPaw-\(metric.rawValue)-\(month.year)-\(month.month).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
            HUD.show(L10n.t("hud.saved"))
        } catch {
            HUD.show(error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }
}

/// Monthly bar chart drawn with plain shapes (no Charts dependency).
@MainActor private struct StatsChartCard: View {
    let title: String
    let subtitle: String
    let days: [DayCount]
    let total: Int
    /// For "copy as image": opaque white card with dark text regardless of appearance.
    var fixedLight = false

    private var maxCount: Int { max(1, days.map { $0.count }.max() ?? 1) }
    private var textColor: Color { fixedLight ? Color.black : Color.primary }
    private var secondaryColor: Color { fixedLight ? Color.gray : Color.secondary }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(textColor)
                    Text(subtitle).font(.caption).foregroundStyle(secondaryColor)
                }
                Spacer()
                Text(L10n.f("stats.total", total))
                    .font(.title3.bold())
                    .monospacedDigit()
                    .foregroundStyle(textColor)
            }
            GeometryReader { geo in
                let barArea = max(1, geo.size.height - 18)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(days) { d in
                        VStack(spacing: 3) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(d.count > 0 ? Color.accentColor : secondaryColor.opacity(0.2))
                                .frame(height: d.count > 0 ? max(3, barArea * CGFloat(d.count) / CGFloat(maxCount)) : 2)
                                .help("\(d.day): \(d.count)")
                            Text(d.day == 1 || d.day % 5 == 0 ? "\(d.day)" : " ")
                                .font(.system(size: 9))
                                .foregroundStyle(secondaryColor)
                                .lineLimit(1)
                                .fixedSize()
                                .frame(height: 12)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(fixedLight ? Color.white : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.gray.opacity(0.2))
        )
    }
}

// MARK: - About

@MainActor private struct AboutPage: View {
    @EnvironmentObject var prefs: Prefs
    @ObservedObject private var updater = Updater.shared

    private var lastCheckedText: String {
        guard let date = updater.lastCheck else { return L10n.t("about.neverChecked") }
        let f = DateFormatter()
        f.locale = L10n.locale
        f.dateStyle = .medium
        f.timeStyle = .short
        return L10n.f("about.lastChecked", f.string(from: date))
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("ClipPaw").font(.title.bold())
            Text(L10n.t("about.version") + " " + version).foregroundStyle(.secondary)
            Text(L10n.t("about.description"))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Button(L10n.t("about.checkUpdates")) {
                        mainAfter(0.05) { Updater.shared.checkNow() }
                    }
                    .disabled(updater.phase == .checking)
                    if updater.phase == .checking {
                        ProgressView().controlSize(.small)
                        Text(L10n.t("about.checking")).font(.caption).foregroundStyle(.secondary)
                    } else if updater.phase == .updating {
                        Text(L10n.t("menu.updating")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(lastCheckedText).font(.caption).foregroundStyle(.secondary)
                Toggle(L10n.t("about.autoUpdate"), isOn: $prefs.autoCheckUpdates)
                    .toggleStyle(.checkbox)
            }
            HStack {
                Button(L10n.t("about.showData")) {
                    NSWorkspace.shared.activateFileViewerSelecting([AppPaths.support])
                }
                Button(L10n.t("about.permissions")) { AppController.shared.showOnboarding() }
            }
            Text(L10n.t("about.free")).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }
}
