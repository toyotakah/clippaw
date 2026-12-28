import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Central coordinator: status item, hotkeys, monitors, windows, paste flows.
@MainActor final class AppController: NSObject, NSMenuDelegate {
    static let shared = AppController()

    let state = AppState.shared
    let prefs = Prefs.shared
    let panel = PanelController()
    let windows = WindowManager()
    let monitor = ClipboardMonitor()
    let screenshots = ScreenshotWatcher()

    private var statusItem: NSStatusItem?
    private var pauseItem: NSMenuItem?
    private var tempItem: NSMenuItem?
    private var openItem: NSMenuItem?
    private var ocrItem: NSMenuItem?
    private var colorItem: NSMenuItem?
    private var resumeItem: NSMenuItem?
    private var updateItem: NSMenuItem?
    private var cancellables = Set<AnyCancellable>()
    private var doubleCopyMonitor: Any?
    private var lastCommandC: Date?
    private var syncTimer: Timer?
    private var colorSampler: NSColorSampler?
    /// Window id of the most recently opened editor (for "Resume editing").
    private var lastEditorID: String?

    private override init() { super.init() }

    func start() {
        state.load()
        StatsStore.shared.load()
        EditorDrafts.shared.load()
        applyAppearance()
        setupMainMenu()
        setupStatusItem()
        monitor.start()
        registerHotKeys()
        setupDoubleCopyMonitor()

        // Plain subscriptions; receive(on:) runs the sink after the @Published value has been stored.
        prefs.$screenshotsEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configureScreenshots() }
            .store(in: &cancellables)
        prefs.$screenshotsFolder
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configureScreenshots() }
            .store(in: &cancellables)

        prefs.$recordingPaused
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusIcon() }
            .store(in: &cancellables)
        state.$temporaryMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusIcon() }
            .store(in: &cancellables)
        prefs.$showMenuBarIcon
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusVisibility() }
            .store(in: &cancellables)
        prefs.$appearance
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyAppearance() }
            .store(in: &cancellables)

        prefs.$iCloudSync
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                if on { self?.state.syncSnippets(userInitiated: false) }
            }
            .store(in: &cancellables)

        // Switching the sync folder (or back to iCloud) syncs right away
        // when sync is on, so the new target is populated/merged at once.
        prefs.$syncFolderPath
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                if self?.prefs.iCloudSync == true {
                    self?.state.syncSnippets(userInitiated: false)
                }
            }
            .store(in: &cancellables)

        let t = Timer(timeInterval: 120, repeats: true) { _ in
            MainActor.assumeIsolated { AppState.shared.syncSnippets(userInitiated: false) }
        }
        RunLoop.main.add(t, forMode: .common)
        syncTimer = t

        if state.persistence.keyUnavailable {
            mainAfter(0.4) {
                HUD.show(L10n.t("hud.keyUnavailable"), symbol: "key.slash", duration: 5)
            }
        } else if !prefs.onboardingDone {
            mainAfter(0.4) { AppController.shared.showOnboarding() }
        }

        Updater.shared.start()
    }

    private func configureScreenshots() {
        screenshots.configure(enabled: prefs.screenshotsEnabled, folderPath: prefs.screenshotsFolder)
    }

    func shutdown() {
        state.saveAllNow()
        StatsStore.shared.saveNow()
        EditorDrafts.shared.flush()
        state.persistence.flush()
        HotKeyManager.shared.unregisterAll()
    }

    /// System / light / dark for every ClipPaw window and panel.
    private func applyAppearance() {
        switch prefs.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Main menu (invisible for an LSUIElement app, but provides ⌘C/⌘V/⌘Z/⌘W in windows)

    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: L10n.t("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    // MARK: Status item

    private func addMenuItem(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        let menu = NSMenu()
        menu.delegate = self

        openItem = addMenuItem(menu, L10n.t("menu.open"), #selector(menuOpen))
        resumeItem = addMenuItem(menu, L10n.t("menu.resumeEdit"), #selector(menuResumeEdit))
        ocrItem = addMenuItem(menu, L10n.t("menu.ocr"), #selector(menuOCR))
        colorItem = addMenuItem(menu, L10n.t("menu.colorPicker"), #selector(menuColorPicker))
        _ = addMenuItem(menu, L10n.t("menu.snippets"), #selector(menuSnippets))
        menu.addItem(.separator())
        pauseItem = addMenuItem(menu, "", #selector(menuTogglePause))
        tempItem = addMenuItem(menu, "", #selector(menuToggleTemporary))
        _ = addMenuItem(menu, L10n.t("menu.settings"), #selector(menuSettings), key: ",")
        updateItem = addMenuItem(menu, L10n.t("menu.checkUpdates"), #selector(menuCheckUpdates))
        menu.addItem(.separator())
        _ = addMenuItem(menu, L10n.t("menu.quit"), #selector(menuQuit), key: "q")

        item.menu = menu
        updateStatusIcon()
        updateStatusVisibility()
    }

    private func updateStatusVisibility() {
        statusItem?.isVisible = prefs.showMenuBarIcon
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let name: String
        if prefs.recordingPaused {
            name = "pause.circle"
        } else if state.temporaryMode {
            name = "eye.slash.circle"
        } else {
            name = "pawprint.fill"
        }
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "ClipPaw")
            ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipPaw")
        img?.isTemplate = true
        button.image = img
        if img == nil { button.title = "CP" }
        button.toolTip = state.temporaryMode ? "ClipPaw — " + L10n.t("temp.active") : "ClipPaw"
    }

    private func titled(_ key: String, _ combo: HotKeyCombo?) -> String {
        guard let combo else { return L10n.t(key) }
        return L10n.t(key) + "  " + combo.display
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        pauseItem?.title = prefs.recordingPaused ? L10n.t("menu.resume") : L10n.t("menu.pause")
        tempItem?.title = state.temporaryMode ? L10n.t("temp.turnOff") : L10n.t("temp.turnOn")
        openItem?.title = titled("menu.open", prefs.panelHotKey)
        resumeItem?.title = titled("menu.resumeEdit", prefs.resumeEditHotKey)
        ocrItem?.title = titled("menu.ocr", prefs.ocrHotKey)
        colorItem?.title = titled("menu.colorPicker", prefs.colorPickerHotKey)
        switch Updater.shared.phase {
        case .idle: updateItem?.title = L10n.t("menu.checkUpdates")
        case .checking: updateItem?.title = L10n.t("about.checking")
        case .updating: updateItem?.title = L10n.t("menu.updating")
        }
    }

    @objc private func menuOpen() {
        mainAfter(0.05) { AppController.shared.panel.show() }
    }

    @objc private func menuOCR() { captureOCR() }
    @objc private func menuColorPicker() { mainAfter(0.1) { AppController.shared.pickScreenColor() } }
    @objc private func menuResumeEdit() { resumeEditing() }
    @objc private func menuSnippets() { showSnippets() }
    @objc private func menuSettings() { showSettings() }
    @objc private func menuCheckUpdates() { mainAfter(0.05) { Updater.shared.checkNow() } }
    @objc private func menuToggleTemporary() { setTemporaryMode(!state.temporaryMode) }

    @objc private func menuTogglePause() {
        togglePause()
    }

    func togglePause() {
        prefs.recordingPaused.toggle()
        if !prefs.recordingPaused {
            monitor.resync()
            screenshots.markCurrentAsKnown()
        }
        HUD.show(prefs.recordingPaused ? L10n.t("hud.paused") : L10n.t("hud.resumed"),
                 symbol: prefs.recordingPaused ? "pause.circle" : "play.circle")
    }

    func setTemporaryMode(_ on: Bool) {
        state.setTemporaryMode(on)
        HUD.show(on ? L10n.t("hud.tempOn") : L10n.t("hud.tempOff"),
                 symbol: on ? "eye.slash.circle" : "clock.arrow.circlepath")
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: Hotkeys

    func registerHotKeys() {
        let hk = HotKeyManager.shared
        hk.installHandlerIfNeeded()
        hk.unregisterAll()
        hk.handler = { [weak self] id in self?.handleHotKey(id) }
        var failed: [String] = []
        func reg(_ id: HotKeyManager.ID, _ combo: HotKeyCombo?) {
            guard let combo else { return }
            if !hk.register(id, combo: combo) { failed.append(combo.display) }
        }
        reg(.panel, prefs.panelHotKey)
        if let panelCombo = prefs.panelHotKey, prefs.oneHandedPaste,
           panelCombo.carbonModifiers & HotKeyCombo.shift == 0 {
            var up = panelCombo
            up.carbonModifiers |= HotKeyCombo.shift
            hk.register(.panelUp, combo: up)
        }
        reg(.resumeEdit, prefs.resumeEditHotKey)
        reg(.edit, prefs.editHotKey)
        reg(.colorPicker, prefs.colorPickerHotKey)
        reg(.ocr, prefs.ocrHotKey)
        if !failed.isEmpty {
            HUD.show(L10n.t("hud.hotkeyFailed") + " " + failed.joined(separator: ", "), symbol: "exclamationmark.triangle")
        }
    }

    func suspendHotKeys() {
        HotKeyManager.shared.unregisterAll()
    }

    private func handleHotKey(_ id: HotKeyManager.ID) {
        switch id {
        case .panel:
            guard let combo = prefs.panelHotKey else { return }
            panel.hotKeyPressed(up: false, combo: combo)
        case .panelUp:
            guard let combo = prefs.panelHotKey else { return }
            panel.hotKeyPressed(up: true, combo: combo)
        case .ocr: captureOCR()
        case .edit: editSelectedText()
        case .resumeEdit: resumeEditing()
        case .colorPicker: pickScreenColor()
        }
    }

    // MARK: Double ⌘C

    private func setupDoubleCopyMonitor() {
        // Global key monitoring needs Accessibility/Input Monitoring. Without it
        // the monitor simply receives nothing (graceful degradation).
        doubleCopyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            let isCmdC = event.keyCode == 8
                && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
                && !event.isARepeat
            guard isCmdC else { return }
            MainActor.assumeIsolated { AppController.shared.commandCPressed() }
        }
    }

    private func commandCPressed() {
        guard prefs.doubleCopyEnabled else { return }
        let now = Date()
        if let last = lastCommandC, now.timeIntervalSince(last) < 0.45 {
            lastCommandC = nil
            let target = frontmostOtherApp()
            // Give the clipboard monitor a moment to record the copy.
            mainAfter(0.35) { AppController.shared.openEditorForClipboard(target: target) }
        } else {
            lastCommandC = now
        }
    }

    func openEditorForClipboard(target: NSRunningApplication?) {
        let pb = NSPasteboard.general
        let types = pb.types ?? []
        let mode = prefs.recordMode(for: target?.bundleIdentifier)
        if mode == .never { return }
        if mode != .evenIfConfidential,
           types.contains(where: { ClipboardMonitor.skipTypes.contains($0.rawValue) }) { return }
        if let s = pb.string(forType: .string), !s.isEmpty {
            let itemID = state.items.first(where: { $0.contentHash == ContentHash.forText(s) || $0.contentHash == ContentHash.forText(s.trimmingCharacters(in: .whitespacesAndNewlines)) })?.id
            if ColorParser.isHexColorText(s) {
                showColorEditor(initial: s, target: target)
            } else {
                showTextEditor(text: s, itemID: itemID, target: target)
            }
            return
        }
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff), let cg = OCRService.cgImage(from: data) {
            // Only offer "Save to History" for the history item that
            // actually holds this image (same normalization + hash as
            // ingest); otherwise saving would overwrite an unrelated item.
            var itemID: UUID?
            if let norm = ImageStore.normalizeToPNG(data) {
                let hash = ContentHash.forImageData(norm.png)
                itemID = state.items.first(where: { $0.kind == .image && $0.contentHash == hash })?.id
            }
            showImageEditor(image: cg, itemID: itemID, target: target)
        }
    }

    // MARK: OCR capture (default ⌃⌘S)

    func captureOCR() {
        panel.hide()
        OCRService.captureAndRecognize { text in
            guard let text else { return } // cancelled
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                HUD.show(L10n.t("hud.ocrNoText"), symbol: "text.viewfinder")
                return
            }
            let item = AppState.shared.ingestText(trimmed, source: SourceInfo(name: L10n.t("src.ocr"), bundleID: "app.clippaw.mac"))
            PasteService.write(.text(trimmed), marker: item?.id.uuidString ?? "")
            if Prefs.shared.ocrSound { NSSound(named: "Glass")?.play() }
            let preview = trimmed.count > 60 ? String(trimmed.prefix(60)) + "…" : trimmed
            HUD.show(L10n.t("hud.ocrCopied") + "\n" + preview, symbol: "text.viewfinder", duration: 2.2)
        }
    }

    // MARK: Screen color picker (default ⌃⌘C)

    /// Eyedropper (NSColorSampler): the picked color goes to history + clipboard (HEX) and opens the color editor.
    func pickScreenColor() {
        guard colorSampler == nil else { return }
        let target = frontmostOtherApp()
        panel.hide()
        let sampler = NSColorSampler()
        colorSampler = sampler
        sampler.show { picked in
            let rgb: RGBColor? = picked.flatMap { c in
                guard let s = c.usingColorSpace(.sRGB) else { return nil }
                return RGBColor(r: Double(s.redComponent), g: Double(s.greenComponent), b: Double(s.blueComponent))
            }
            onMain {
                AppController.shared.colorSampler = nil
                guard let rgb else { return } // cancelled
                AppController.shared.finishColorPick(rgb, target: target)
            }
        }
    }

    private func finishColorPick(_ rgb: RGBColor, target: NSRunningApplication?) {
        let hex = ColorConvert.hexString(rgb)
        let item = state.ingestText(hex, source: SourceInfo(name: L10n.t("src.colorPicker"), bundleID: "app.clippaw.mac"))
        PasteService.write(.text(hex), marker: item?.id.uuidString ?? "")
        HUD.show(L10n.t("hud.copied") + " " + hex, symbol: "eyedropper")
        showColorEditor(initial: hex, target: target)
    }

    // MARK: Edit selected text (off by default)

    func editSelectedText() {
        let target = frontmostOtherApp()
        panel.hide()
        let pb = NSPasteboard.general
        guard PasteService.hasAccessibility else {
            // Without Accessibility we can't send ⌘C: edit the current clipboard instead.
            openSelectionEditor(pasteboard: pb, target: target)
            return
        }
        // Wait for the user to let go of the hotkey modifiers so the target app sees a clean ⌘C.
        PasteService.whenModifiersReleased {
            PasteService.sendCopy()
            mainAfter(0.3) {
                // If nothing was selected the clipboard is unchanged; we then edit its current contents.
                AppController.shared.openSelectionEditor(pasteboard: NSPasteboard.general, target: target)
            }
        }
    }

    /// A single image file on the pasteboard (e.g. selected in Finder) opens
    /// in the image editor; anything else opens its text in the text editor.
    private func openSelectionEditor(pasteboard pb: NSPasteboard, target: NSRunningApplication?) {
        if let url = singleImageFileURL(on: pb) {
            if let cg = ImageOps.loadOriented(url) {
                showImageEditor(image: cg, itemID: nil, target: target)
            } else {
                NSSound.beep()
                HUD.show(L10n.t("hud.imageOpenFailed"), symbol: "exclamationmark.triangle")
            }
            return
        }
        showTextEditor(text: pb.string(forType: .string) ?? "", itemID: nil, target: target)
    }

    private func singleImageFileURL(on pb: NSPasteboard) -> URL? {
        let urls = pb.readObjects(forClasses: [NSURL.self],
                                  options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard urls.count == 1, let url = urls.first, ImageOps.isImageFile(url) else { return nil }
        return url
    }

    // MARK: Resume editing (default ⇧⌘E)

    /// Brings back the last editor: the open window if there is one, else the persisted draft.
    func resumeEditing() {
        panel.hide()
        if let id = lastEditorID, windows.focus(id: id) { return }
        guard let draft = EditorDrafts.shared.current else {
            HUD.show(L10n.t("hud.nothingToResume"), symbol: "pencil.slash")
            return
        }
        let target = frontmostOtherApp()
        let itemID = draft.itemID.flatMap { state.item($0)?.id }
        switch draft.kind {
        case .text:
            showTextEditor(text: draft.text ?? "", itemID: itemID, target: target)
        case .color:
            showColorEditor(initial: draft.text ?? "", target: target)
        case .image:
            if let png = draft.imagePNG, let cg = OCRService.cgImage(from: png) {
                showImageEditor(image: cg, itemID: itemID, target: target)
            } else {
                HUD.show(L10n.t("hud.nothingToResume"), symbol: "pencil.slash")
            }
        }
    }

    // MARK: Delivering (paste / copy) rows

    private struct Resolved {
        var payload: PastePayload
        var marker: String
        var clipID: UUID?
    }

    /// Paste (or copy) one or more rows into `target`. With "auto-paste" off, rows are only copied.
    func deliver(rows: [PanelRow], copyOnly requestedCopyOnly: Bool, target: NSRunningApplication?) {
        let copyOnly = requestedCopyOnly || !prefs.autoPaste
        // A single snippet with custom placeholders → fill-in form first.
        if rows.count == 1, case .snippet(let s) = rows[0], s.imageFile == nil,
           !Placeholders.customNames(in: s.text).isEmpty {
            showPlaceholderForm(snippet: s, copyOnly: copyOnly, target: target)
            return
        }
        let clipboardText = NSPasteboard.general.string(forType: .string) ?? ""
        let resolved: [Resolved] = rows.compactMap { row -> Resolved? in
            switch row {
            case .clip(let item):
                guard let p = state.payload(for: item) else { return nil }
                return Resolved(payload: p, marker: item.id.uuidString, clipID: item.id)
            case .snippet(let s):
                if let f = s.imageFile, let data = ImageStore.data(f) {
                    return Resolved(payload: .image(data), marker: "snippet", clipID: nil)
                }
                let text = Placeholders.fill(s.text, values: [:], now: Date(), clipboard: clipboardText)
                return Resolved(payload: .text(text), marker: "snippet", clipID: nil)
            case .file(let url, _):
                return Resolved(payload: .files([url]), marker: "file", clipID: nil)
            }
        }
        guard !resolved.isEmpty else { return }
        for r in resolved { if let id = r.clipID { state.bump(id) } }
        for _ in resolved { StatsStore.shared.record(.paste, bundleID: target?.bundleIdentifier) }

        let allText = resolved.allSatisfy { $0.payload.plainText != nil }
        if copyOnly || !PasteService.hasAccessibility {
            if resolved.count > 1 && allText {
                let joined = resolved.compactMap { $0.payload.plainText }.joined(separator: "\n")
                PasteService.write(.text(joined), marker: "multi")
            } else if let first = resolved.first {
                PasteService.write(first.payload, marker: first.marker)
            }
            HUD.show(PasteService.hasAccessibility || copyOnly ? L10n.t("hud.copied") : L10n.t("hud.copiedNoAX"),
                     symbol: "doc.on.clipboard")
            return
        }
        pasteSequentially(resolved, index: 0, target: target)
    }

    /// Multi-paste: each item is written and pasted with a short pause (sequential ⌘V).
    private func pasteSequentially(_ list: [Resolved], index: Int, target: NSRunningApplication?) {
        guard index < list.count else { return }
        let r = list[index]
        PasteService.write(r.payload, marker: r.marker)
        PasteService.paste(into: index == 0 ? target : nil) {
            guard index + 1 < list.count else { return }
            mainAfter(0.3) {
                AppController.shared.pasteSequentially(list, index: index + 1, target: nil)
            }
        }
    }

    /// Writes text (recorded as a new history item) and optionally pastes it.
    func outputText(_ text: String, paste: Bool, target: NSRunningApplication?) {
        let item = state.ingestText(text, source: .clipPaw)
        PasteService.write(.text(text), marker: item?.id.uuidString ?? "")
        if paste {
            StatsStore.shared.record(.paste, bundleID: target?.bundleIdentifier)
            PasteService.paste(into: target)
        } else {
            HUD.show(L10n.t("hud.copied"), symbol: "doc.on.clipboard")
        }
    }

    // MARK: Drag & drop

    func itemProvider(for row: PanelRow) -> NSItemProvider {
        switch row {
        case .clip(let item):
            switch item.kind {
            case .text, .link, .color:
                return NSItemProvider(object: (item.text ?? "") as NSString)
            case .image:
                if let f = item.imageFile, let p = NSItemProvider(contentsOf: ImageStore.url(for: f)) {
                    return p
                }
            case .file:
                if let first = item.filePaths?.first {
                    return NSItemProvider(object: URL(fileURLWithPath: first) as NSURL)
                }
            }
        case .snippet(let s):
            if let f = s.imageFile, let p = NSItemProvider(contentsOf: ImageStore.url(for: f)) {
                return p
            }
            let text = Placeholders.fill(s.text, values: [:], clipboard: NSPasteboard.general.string(forType: .string) ?? "")
            return NSItemProvider(object: text as NSString)
        case .file(let url, _):
            return NSItemProvider(object: url as NSURL)
        }
        return NSItemProvider()
    }

    // MARK: Editing

    func edit(row: PanelRow, target: NSRunningApplication?) {
        switch row {
        case .clip(let item):
            switch item.kind {
            case .text, .link:
                showTextEditor(text: item.text ?? "", itemID: item.id, target: target)
            case .color:
                showColorEditor(initial: item.text ?? "", target: target)
            case .image:
                if let f = item.imageFile, let data = ImageStore.data(f), let cg = OCRService.cgImage(from: data) {
                    showImageEditor(image: cg, itemID: item.id, target: target)
                }
            case .file:
                showTextEditor(text: (item.filePaths ?? []).joined(separator: "\n"), itemID: nil, target: target)
            }
        case .snippet(let s):
            showSnippets(select: s.id)
        case .file(let url, _):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // MARK: Windows

    func showTextEditor(text: String, itemID: UUID?, target: NSRunningApplication?) {
        let id = "text-" + UUID().uuidString
        lastEditorID = id
        windows.show(id: id, title: L10n.t("editor.text.title"), size: NSSize(width: 620, height: 480), chromeless: true) { close in
            TextEditorView(initialText: text, itemID: itemID, target: target, close: close)
        }
    }

    func showImageEditor(image: CGImage, itemID: UUID?, target: NSRunningApplication?) {
        let id = "image-" + UUID().uuidString
        lastEditorID = id
        windows.show(id: id, title: L10n.t("editor.image.title"), size: NSSize(width: 860, height: 640), chromeless: true) { close in
            ImageEditorView(document: ImageDocument(image: image), itemID: itemID, target: target, close: close)
        }
    }

    func showColorEditor(initial: String, target: NSRunningApplication?) {
        let id = "color-" + UUID().uuidString
        lastEditorID = id
        windows.show(id: id, title: L10n.t("editor.color.title"), size: NSSize(width: 460, height: 600), chromeless: true) { close in
            ColorEditorView(initial: initial, target: target, close: close)
        }
    }

    func showPlaceholderForm(snippet: Snippet, copyOnly: Bool, target: NSRunningApplication?) {
        let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
        windows.show(id: "placeholders", title: L10n.t("ph.title"), size: NSSize(width: 460, height: 420), reuse: false) { close in
            PlaceholderFormView(snippet: snippet, clipboard: clipboard, copyOnly: copyOnly, target: target, close: close)
        }
    }

    func showSnippets(select: UUID? = nil, newSnippet: Bool = false, newInFolder: String? = nil) {
        windows.show(id: "snippets", title: L10n.t("snip.windowTitle"), size: NSSize(width: 820, height: 540), reuse: false) { close in
            SnippetsView(initialSelection: select, startWithNew: newSnippet, newFolder: newInFolder, close: close)
        }
    }

    func showSettings(page: SettingsPage = .settings) {
        windows.show(id: "settings", title: L10n.t("settings.title"), size: NSSize(width: 860, height: 640),
                     resizable: true, reuse: false) { _ in
            SettingsView(initialPage: page)
                .environmentObject(Prefs.shared)
                .environmentObject(AppState.shared)
                .environmentObject(StatsStore.shared)
        }
    }

    func showOnboarding() {
        windows.show(id: "onboarding", title: L10n.t("onb.title"), size: NSSize(width: 560, height: 520), resizable: false) { close in
            OnboardingView(close: close)
        }
    }

    func addUserFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = true
        open.prompt = L10n.t("folders.add")
        panel.hide()
        NSApp.activate()
        if open.runModal() == .OK {
            for url in open.urls where !prefs.userFolders.contains(url.path) {
                prefs.userFolders.append(url.path)
            }
        }
        panel.show()
        panel.model.source = .files
    }

    /// Confirmation before deleting pinned and/or multiple items.
    /// Single unpinned deletions stay frictionless.
    func confirmDelete(count: Int, includesPinned: Bool) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = includesPinned
            ? L10n.t("delete.confirmPinned")
            : L10n.f("delete.confirmMany", count)
        if includesPinned && count > 1 {
            alert.informativeText = L10n.f("delete.confirmMany", count)
        }
        alert.addButton(withTitle: L10n.t("action.delete"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// "Clear History…" from the panel's "…" menu (NSAlert: robust from a non-activating panel).
    func confirmClearHistory() {
        panel.hide()
        // Run the modal loop after the menu action has returned.
        mainAfter(0.05) { AppController.shared.runClearHistoryAlert() }
    }

    func runClearHistoryAlert() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L10n.t("settings.clearConfirm")
        alert.informativeText = state.temporaryMode ? L10n.t("settings.clearTempNote") : ""
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t("settings.clearKeepPinned"))
        alert.addButton(withTitle: L10n.t("settings.clearAll"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            state.clearHistory(keepPinned: true)
        case .alertSecondButtonReturn:
            state.clearHistory(keepPinned: false)
        default:
            break
        }
    }
}
