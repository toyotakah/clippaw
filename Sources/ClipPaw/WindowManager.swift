import AppKit
import SwiftUI

/// Borderless, rounded window used by the editors. It can become key (text
/// input), closes on Esc (unless an input method is composing), and supports
/// ⌘W even without a close button.
final class EditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            let composing = (firstResponder as? NSTextView)?.hasMarkedText() ?? false
            if !composing {
                close()
                return
            }
        }
        super.sendEvent(event)
    }

    override func performClose(_ sender: Any?) {
        close()
    }
}

/// Hosts SwiftUI views in windows (editors, settings, snippets, onboarding).
@MainActor final class WindowManager: NSObject, NSWindowDelegate {
    private var windows: [String: NSWindow] = [:]

    /// - reuse: if a window with `id` exists, just bring it to front (true) or replace its content (false).
    /// - chromeless: borderless rounded editor window (the SwiftUI content draws its own
    ///   background and Done / Paste header).
    func show<V: View>(id: String, title: String, size: NSSize, resizable: Bool = true, reuse: Bool = true,
                       chromeless: Bool = false,
                       @ViewBuilder content: (@escaping () -> Void) -> V) {
        let closeAction: () -> Void = { [weak self] in self?.close(id: id) }
        if let existing = windows[id] {
            if !reuse {
                existing.contentViewController = NSHostingController(rootView: content(closeAction))
                existing.setContentSize(size)
            }
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window: NSWindow
        if chromeless {
            var style: NSWindow.StyleMask = [.borderless, .miniaturizable]
            if resizable { style.insert(.resizable) }
            let w = EditorWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style,
                                 backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            w.isMovableByWindowBackground = true
            window = w
        } else {
            var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
            if resizable { style.insert(.resizable) }
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style,
                              backing: .buffered, defer: false)
        }
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content(closeAction))
        window.setContentSize(size)
        window.center()
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        windows[id] = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if chromeless {
            mainAfter(0.05) { window.invalidateShadow() }
        }
    }

    func close(id: String) {
        guard let w = windows[id] else { return }
        w.close()
    }

    func isOpen(_ id: String) -> Bool { windows[id] != nil }

    /// Brings an open window to the front. Returns false if it isn't open.
    @discardableResult
    func focus(id: String) -> Bool {
        guard let w = windows[id] else { return false }
        NSApp.activate()
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if let key = windows.first(where: { $0.value === w })?.key {
            windows.removeValue(forKey: key)
        }
        // Drop content after close to free editor images.
        mainAfter(0.1) { w.contentViewController = nil }
    }
}

/// Chrome shared by the editors: a white (text-background) rounded card with
/// a header row: "Done esc" pill (left), "Paste ⌘↵" pill with the target app
/// icon and a "…" menu (right).
@MainActor struct EditorChrome<Accessory: View, MenuItems: View, Content: View>: View {
    let target: NSRunningApplication?
    let onDone: () -> Void
    let onPaste: () -> Void
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let menuItems: () -> MenuItems
    @ViewBuilder let content: () -> Content

    private var pasteHelp: String {
        if let name = target?.localizedName { return L10n.t("editor.pasteInto") + " " + name }
        return L10n.t("action.paste")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onDone) {
                    PillLabel(title: L10n.t("editor.done"), hint: "esc")
                }
                .buttonStyle(.plain)
                .help(L10n.t("editor.doneHelp"))
                accessory()
                Spacer(minLength: 8)
                Button(action: onPaste) {
                    PillLabel(title: L10n.t("action.paste"), hint: "⌘↵", icon: target?.icon, prominent: true)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: [.command])
                .help(pasteHelp)
                EllipsisMenu { menuItems() }
                    .frame(width: 28, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }
}
