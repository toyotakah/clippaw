import AppKit
import ApplicationServices

enum PastePayload {
    case text(String)
    /// PNG data.
    case image(Data)
    /// Image data in a specific type (e.g. JPEG from the image editor) + TIFF fallback.
    case typedImage(type: NSPasteboard.PasteboardType, data: Data)
    case files([URL])

    var plainText: String? {
        if case .text(let s) = self { return s }
        return nil
    }
}

/// Pasteboard writes + synthetic key events.
@MainActor enum PasteService {
    /// Private marker type: anything we write carries it so the monitor skips it.
    static let ownType = NSPasteboard.PasteboardType("app.clippaw.mac.own")

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" == kAXTrustedCheckOptionPrompt
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Writes the payload to the general pasteboard, tagged with our marker.
    /// `marker` is typically the history item id (used for timestamp bumps).
    static func write(_ payload: PastePayload, marker: String = "") {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch payload {
        case .text(let s):
            pb.declareTypes([.string, ownType], owner: nil)
            pb.setString(s, forType: .string)
        case .image(let png):
            pb.declareTypes([.png, .tiff, ownType], owner: nil)
            pb.setData(png, forType: .png)
            if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
        case .typedImage(let type, let data):
            pb.declareTypes([type, .tiff, ownType], owner: nil)
            pb.setData(data, forType: type)
            if let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
        case .files(let urls):
            pb.writeObjects(urls.map { $0 as NSURL })
            pb.addTypes([ownType], owner: nil)
        }
        pb.setString(marker, forType: ownType)
    }

    // MARK: Synthetic keys

    /// Posts a key down/up pair. Callers wait for the user's physical modifiers to be
    /// released first (`whenModifiersReleased`), so no event-suppression tweaks are needed.
    static func postKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }

    /// ⌘V (kVK_ANSI_V = 9)
    static func sendPaste() { postKey(9, flags: .maskCommand) }

    /// ⌘C (kVK_ANSI_C = 8)
    static func sendCopy() { postKey(8, flags: .maskCommand) }

    /// Waits (polling) until no modifier keys are physically held, max `timeout` seconds.
    static func whenModifiersReleased(timeout: Double = 1.5, _ then: @escaping @MainActor () -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            let held = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
            if held.isEmpty || Date() > deadline {
                then()
            } else {
                mainAfter(0.03) { check() }
            }
        }
        check()
    }

    /// Re-activates `target` (if ClipPaw took focus) and sends ⌘V.
    static func paste(into target: NSRunningApplication?, completion: (@MainActor () -> Void)? = nil) {
        guard hasAccessibility else {
            HUD.show(L10n.t("hud.copiedNoAX"), symbol: "doc.on.clipboard")
            completion?()
            return
        }
        var delay = 0.05
        if NSApp.isActive || NSWorkspace.shared.frontmostApplication?.isClipPaw == true {
            if let target, !target.isClipPaw {
                target.activate(options: [])
            } else {
                NSApp.hide(nil)
            }
            delay = 0.2
        }
        mainAfter(delay) {
            whenModifiersReleased(timeout: 1.0) {
                sendPaste()
                completion?()
            }
        }
    }
}
