import AppKit
import Carbon

/// Global hotkeys via Carbon RegisterEventHotKey (no Accessibility permission needed).
@MainActor final class HotKeyManager {
    static let shared = HotKeyManager()

    enum ID: UInt32 {
        case panel = 1
        case panelUp = 2
        case ocr = 3
        case edit = 4
        case resumeEdit = 5
        case colorPicker = 6
    }

    /// Called on the main thread with the hotkey id.
    var handler: ((ID) -> Void)?

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerInstalled = false
    private static let signature: OSType = 0x434C_5057 // 'CLPW'

    private init() {}

    func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(event,
                                            EventParamName(kEventParamDirectObject),
                                            EventParamType(typeEventHotKeyID),
                                            nil,
                                            MemoryLayout<EventHotKeyID>.size,
                                            nil,
                                            &hotKeyID)
                guard err == noErr else { return err }
                let raw = hotKeyID.id
                // Carbon delivers application events on the main thread.
                onMain { HotKeyManager.shared.dispatch(raw) }
                return noErr
            },
            1, &spec, nil, nil)
        handlerInstalled = (status == noErr)
        if status != noErr { NSLog("ClipPaw: InstallEventHandler failed: \(status)") }
    }

    private func dispatch(_ raw: UInt32) {
        guard let id = ID(rawValue: raw) else { return }
        handler?(id)
    }

    @discardableResult
    func register(_ id: ID, combo: HotKeyCombo) -> Bool {
        unregister(id)
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: HotKeyManager.signature, id: id.rawValue)
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, hkID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id.rawValue] = ref
            return true
        }
        NSLog("ClipPaw: RegisterEventHotKey failed for \(combo.display): \(status)")
        return false
    }

    func unregister(_ id: ID) {
        if let ref = refs.removeValue(forKey: id.rawValue) {
            UnregisterEventHotKey(ref)
        }
    }

    func unregisterAll() {
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
    }
}

/// Conversions between NSEvent modifier flags / key codes and Carbon values.
enum KeyMapping {
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= HotKeyCombo.cmd }
        if flags.contains(.shift) { m |= HotKeyCombo.shift }
        if flags.contains(.option) { m |= HotKeyCombo.option }
        if flags.contains(.control) { m |= HotKeyCombo.control }
        return m
    }

    static func eventFlags(fromCarbon m: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & HotKeyCombo.cmd != 0 { f.insert(.command) }
        if m & HotKeyCombo.shift != 0 { f.insert(.shift) }
        if m & HotKeyCombo.option != 0 { f.insert(.option) }
        if m & HotKeyCombo.control != 0 { f.insert(.control) }
        return f
    }

    private static let special: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func label(for event: NSEvent) -> String {
        if let s = special[event.keyCode] { return s }
        let chars = event.charactersIgnoringModifiers ?? ""
        let trimmed = chars.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "#\(event.keyCode)" }
        return trimmed.uppercased()
    }
}
