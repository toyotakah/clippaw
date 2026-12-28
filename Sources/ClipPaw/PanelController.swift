import AppKit
import SwiftUI

enum PanelLayout {
    static let width: CGFloat = 400
    static let height: CGFloat = 470
    /// Gap between the history panel and the preview panel.
    static let previewGap: CGFloat = 20
    /// Height of search + chips above the first row; used so the first row
    /// opens right under the mouse cursor.
    static let headerHeight: CGFloat = 12 + PanelMetrics.searchHeight + 10 + PanelMetrics.chipHeight + 2 + 8
}

/// Borderless panel that can still become key (search field input).
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Borderless panel that never becomes key (the preview), so clicking it
/// doesn't close the history panel.
final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the floating history panel, the preview panel, keyboard handling and
/// the one-handed ⌘⇧V flow.
@MainActor final class PanelController: NSObject, NSWindowDelegate {
    let model = PanelModel()
    private var panel: KeyPanel?
    private var preview: PreviewPanel?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    /// App that was frontmost when the panel opened (paste target).
    private(set) var previousApp: NSRunningApplication?

    // Hotkey cycle state
    private var cycleCount = 0
    private var cycleTimer: Timer?
    private var cycleMask: NSEvent.ModifierFlags = []
    /// Set once the user types, uses arrows or clicks: releasing the modifiers no longer pastes.
    private var cycleCancelled = false

    var isVisible: Bool { panel?.isVisible ?? false }

    override init() {
        super.init()
        model.onUserInteraction = { [weak self] in self?.cancelCycle() }
    }

    private static func configureFloating(_ p: NSPanel) {
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
    }

    private func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: PanelLayout.width, height: PanelLayout.height),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        PanelController.configureFloating(p)
        p.becomesKeyOnlyIfNeeded = false
        p.isMovableByWindowBackground = true
        p.delegate = self
        let root = PanelView(model: model)
            .environmentObject(AppState.shared)
            .environmentObject(Prefs.shared)
        p.contentView = NSHostingView(rootView: root)
        return p
    }

    private func makePreview() -> PreviewPanel {
        let p = PreviewPanel(contentRect: NSRect(x: 0, y: 0, width: PanelLayout.width, height: PanelLayout.height),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        PanelController.configureFloating(p)
        p.becomesKeyOnlyIfNeeded = true
        let root = PreviewView(model: model)
            .environmentObject(AppState.shared)
            .environmentObject(Prefs.shared)
        p.contentView = FirstMouseHostingView(rootView: root)
        return p
    }

    // MARK: Show / hide

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    func show() {
        let p = panel ?? makePanel()
        panel = p
        let wasVisible = p.isVisible
        previousApp = frontmostOtherApp() ?? previousApp
        if !wasVisible { StatsStore.shared.record(.open, bundleID: previousApp?.bundleIdentifier) }
        cycleCancelled = false
        model.reset()
        position(p)
        p.alphaValue = 1
        p.makeKeyAndOrderFront(nil)
        p.orderFrontRegardless()
        updatePreviewVisibility()
        installMonitors()
        focusSearch()
        // Borderless + transparent: recompute the shadow from the rounded content.
        mainAfter(0.05) { [weak self] in
            self?.panel?.invalidateShadow()
            self?.preview?.invalidateShadow()
        }
    }

    func focusSearch() {
        model.focusToken += 1
        mainAfter(0.02) { [weak self] in
            guard let self, let p = self.panel, let tf = p.contentView?.firstEditableTextField() else { return }
            if p.firstResponder !== tf.currentEditor() { p.makeFirstResponder(tf) }
        }
    }

    func hide() {
        stopCycleWatch()
        removeMonitors()
        hidePreview()
        panel?.orderOut(nil)
    }

    /// Shows or hides the preview panel according to `Prefs.showPreview`.
    func updatePreviewVisibility() {
        guard let p = panel, p.isVisible else { return }
        guard Prefs.shared.showPreview else { hidePreview(); return }
        let pv = preview ?? makePreview()
        preview = pv
        positionPreview(pv, next: p.frame)
        if pv.parent == nil { p.addChildWindow(pv, ordered: .above) }
        pv.orderFront(nil)
    }

    private func hidePreview() {
        guard let pv = preview else { return }
        pv.parent?.removeChildWindow(pv)
        pv.orderOut(nil)
    }

    private func screenFor(_ point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    private func position(_ p: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = screenFor(mouse)
        var size = NSSize(width: PanelLayout.width, height: PanelLayout.height)
        var origin = NSPoint(x: mouse.x - 30,
                             y: mouse.y + PanelLayout.headerHeight + PanelMetrics.textRowHeight / 2 - size.height)
        if let vf = screen?.visibleFrame {
            size.height = min(size.height, vf.height)
            size.width = min(size.width, vf.width)
            if Prefs.shared.panelPosition == .fixed {
                // Same spot every time: centered on the screen with the mouse.
                origin = NSPoint(x: (vf.midX - size.width / 2).rounded(),
                                 y: (vf.midY - size.height / 2).rounded())
            }
            origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - size.width - 4)
            origin.y = min(max(origin.y, vf.minY + 4), vf.maxY - size.height - 4)
        }
        p.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    /// Same size as the main panel, to the right with a gap (left if no room).
    private func positionPreview(_ pv: NSPanel, next main: NSRect) {
        let size = main.size
        var origin = NSPoint(x: main.maxX + PanelLayout.previewGap, y: main.minY)
        if let vf = (panel?.screen ?? screenFor(NSPoint(x: main.midX, y: main.midY)))?.visibleFrame {
            if origin.x + size.width > vf.maxX - 4 {
                origin.x = main.minX - PanelLayout.previewGap - size.width
            }
            origin.x = max(origin.x, vf.minX + 4)
            origin.y = min(max(origin.y, vf.minY + 4), vf.maxY - size.height - 4)
        }
        pv.setFrame(NSRect(origin: origin, size: size), display: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking elsewhere closes the panel.
        hide()
    }

    // MARK: Hotkey cycling (one-handed ⌘⇧V flow)

    /// First press opens; further presses (modifiers still held) move the selection;
    /// releasing the modifiers after ≥1 extra press pastes. `up` comes from the
    /// optional ⇧ variant registered when the panel shortcut has no ⇧.
    func hotKeyPressed(up: Bool, combo: HotKeyCombo) {
        // One-handed mode off: the shortcut simply opens / closes the panel.
        guard Prefs.shared.oneHandedPaste else {
            toggle()
            return
        }
        if !isVisible {
            show()
            cycleCount = 0
            if up { model.move(-1, extend: false) }
            startCycleWatch(combo: combo, up: up)
            return
        }
        model.move(up ? -1 : 1, extend: false)
        if cycleCancelled { return } // user took over with keyboard / mouse
        cycleCount += 1
        startCycleWatch(combo: combo, up: up)
    }

    private func startCycleWatch(combo: HotKeyCombo, up: Bool) {
        var mask = KeyMapping.eventFlags(fromCarbon: combo.carbonModifiers)
        // ⇧ is only part of the gesture when the base shortcut contains it (⌘⇧V);
        // for the ⇧-added "up" variant it may be released independently.
        if combo.carbonModifiers & HotKeyCombo.shift == 0 { mask.remove(.shift) }
        guard !mask.isEmpty else { return }
        cycleMask = mask
        guard !NSEvent.modifierFlags.intersection(mask).isEmpty else { return } // already released
        if cycleTimer != nil { return }
        let t = Timer(timeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated { AppController.shared.panel.checkCycleModifiers() }
        }
        RunLoop.main.add(t, forMode: .common)
        cycleTimer = t
    }

    /// Pastes once every watched modifier (e.g. both ⌘ and ⇧) is released.
    func checkCycleModifiers() {
        let held = NSEvent.modifierFlags.intersection(cycleMask)
        guard held.isEmpty else { return }
        let shouldPaste = cycleCount >= 1 && !cycleCancelled && isVisible
        stopCycleWatch()
        if shouldPaste { commit(copyOnly: false) }
    }

    private func stopCycleWatch() {
        cycleTimer?.invalidate()
        cycleTimer = nil
        cycleCount = 0
    }

    /// Typing, arrows or the mouse cancel release-to-paste for this session.
    func cancelCycle() {
        guard cycleTimer != nil || cycleCount > 0 else { return }
        cycleCancelled = true
        stopCycleWatch()
    }

    // MARK: Actions

    func commit(copyOnly: Bool) {
        let rows = model.selectedRows
        guard !rows.isEmpty else { return }
        let target = previousApp
        hide()
        AppController.shared.deliver(rows: rows, copyOnly: copyOnly, target: target)
    }

    func quickPaste(_ n: Int) {
        guard let row = model.row(at: n) else { return }
        let target = previousApp
        hide()
        AppController.shared.deliver(rows: [row], copyOnly: false, target: target)
    }

    func editCursor() {
        guard let row = model.cursorRow else { return }
        let target = previousApp
        hide()
        AppController.shared.edit(row: row, target: target)
    }

    func togglePinSelection() {
        let ids = model.selectedRows.compactMap { row -> UUID? in
            if case .clip(let c) = row { return c.id }
            return nil
        }
        AppState.shared.togglePin(ids)
    }

    func deleteSelection() {
        let rows = model.selectedRows
        guard !rows.isEmpty else { return }
        // Keep the cursor near the deleted rows.
        let nextIndex = min(model.cursorIndex ?? 0, max(0, model.rows.count - rows.count - 1))
        var clipIDs: [UUID] = []
        var snippetIDs: [UUID] = []
        var includesPinned = false
        for r in rows {
            switch r {
            case .clip(let c):
                clipIDs.append(c.id)
                if c.pinned { includesPinned = true }
            case .snippet(let s): snippetIDs.append(s.id)
            case .file: break
            }
        }
        let deletable = clipIDs.count + snippetIDs.count
        if deletable > 1 || includesPinned {
            hide()
            guard AppController.shared.confirmDelete(count: deletable,
                                                     includesPinned: includesPinned) else { return }
        }
        if !clipIDs.isEmpty { AppState.shared.delete(clipIDs) }
        if !snippetIDs.isEmpty { AppState.shared.deleteSnippets(snippetIDs) }
        mainAfter(0.05) { [weak self] in
            guard let self else { return }
            if let row = self.model.row(at: nextIndex) {
                self.model.cursorID = row.id
                self.model.selection = [row.id]
                self.model.scrollToken += 1
            }
        }
    }

    // MARK: Event monitors

    private func installMonitors() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let swallow = MainActor.assumeIsolated { AppController.shared.panel.handleKey(event) }
                return swallow ? nil : event
            }
        }
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                MainActor.assumeIsolated { AppController.shared.panel.cancelCycle() }
                return event
            }
        }
    }

    private func removeMonitors() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
    }

    /// True if `e` is the panel hotkey itself (defensive: Carbon normally consumes it).
    private func isPanelHotKey(_ e: NSEvent) -> Bool {
        guard let combo = Prefs.shared.panelHotKey, UInt32(e.keyCode) == combo.keyCode else { return false }
        let mods = KeyMapping.carbonModifiers(from: e.modifierFlags.intersection([.command, .option, .control, .shift]))
        return mods == combo.carbonModifiers || mods == (combo.carbonModifiers | HotKeyCombo.shift)
    }

    /// Returns true to swallow the event.
    func handleKey(_ e: NSEvent) -> Bool {
        guard let p = panel, p.isVisible, e.window === p else { return false }
        if isPanelHotKey(e) { return true }
        // "." during the hotkey gesture: close without pasting. Only the
        // gesture's own held modifiers (e.g. ⌘⇧ of ⌘⇧V) may be down;
        // any other ⌘/⌥/⌃ falls through to normal handling.
        if e.keyCode == 47, cycleTimer != nil || cycleCount > 0,
           e.modifierFlags.intersection([.command, .option, .control]).subtracting(cycleMask).isEmpty {
            hide()
            return true
        }
        // Any other key while the hotkey gesture is active: the user took over.
        cancelCycle()
        // Let the input method finish composing (Japanese IME) first.
        if let tv = p.firstResponder as? NSTextView, tv.hasMarkedText() { return false }

        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = (e.charactersIgnoringModifiers ?? "").lowercased()

        switch e.keyCode {
        case 126: // ↑
            model.move(-1, extend: mods.contains(.shift)); return true
        case 125: // ↓
            model.move(1, extend: mods.contains(.shift)); return true
        case 36, 76: // Return / Enter
            commit(copyOnly: mods.contains(.command)); return true
        case 53: // Esc
            hide(); return true
        case 48: // Tab: next / previous chip
            model.cycleSource(mods.contains(.shift) ? -1 : 1)
            return true
        case 51, 117: // ⌫ / ⌦: chosen modifier (⌘⌫ default) always, plain ⌫ only with an empty search field
            if Prefs.shared.deleteShortcut.deletes(command: mods.contains(.command),
                                                   option: mods.contains(.option),
                                                   control: mods.contains(.control),
                                                   queryIsEmpty: model.query.isEmpty) {
                deleteSelection(); return true
            }
            return false
        default:
            break
        }

        if mods.contains(.command) {
            if chars == "a" { model.selectAll(); return true }
            if let n = Int(chars), (1...9).contains(n) { quickPaste(n - 1); return true }
            if chars == "p" { togglePinSelection(); return true }
            if chars == "e" { editCursor(); return true }
            if chars == "," { hide(); AppController.shared.showSettings(); return true }
            return false // ⌘C / ⌘V / ⌘X in the search field
        }

        // Any other typing goes to the search field.
        if let tf = p.contentView?.firstEditableTextField(), p.firstResponder !== tf.currentEditor() {
            p.makeFirstResponder(tf)
            if let editor = tf.currentEditor() {
                editor.selectedRange = NSRange(location: (tf.stringValue as NSString).length, length: 0)
            }
        }
        return false
    }
}
