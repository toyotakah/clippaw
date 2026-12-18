import AppKit

/// Run on the main actor from any thread.
func onMain(_ block: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { block() }
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { block() } }
    }
}

/// Run on the main actor after a delay (seconds).
func mainAfter(_ delay: Double, _ block: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
        MainActor.assumeIsolated { block() }
    }
}

enum Fmt {
    static func relative(_ date: Date) -> String {
        let interval = Date().timeIntervalSince(date)
        if interval < 10 { return L10n.t("time.now") }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = L10n.locale
        return f.localizedString(for: date, relativeTo: Date())
    }

    /// Compact age for list rows: "now", "2m", "3h", "5d", then a short date.
    static func short(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return L10n.t("time.nowShort") }
        let minutes = seconds / 60
        if minutes < 60 { return L10n.f("time.minutesShort", minutes) }
        let hours = minutes / 60
        if hours < 24 { return L10n.f("time.hoursShort", hours) }
        let days = hours / 24
        if days < 7 { return L10n.f("time.daysShort", days) }
        let f = DateFormatter()
        f.locale = L10n.locale
        f.setLocalizedDateFormatFromTemplate("Md")
        return f.string(from: date)
    }

    /// "63 KB"
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// Size of a file on disk, if readable.
    static func fileSize(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let n = attrs[.size] as? NSNumber else { return nil }
        return n.int64Value
    }
}

extension NSRunningApplication {
    var isClipPaw: Bool { processIdentifier == ProcessInfo.processInfo.processIdentifier }
}

/// The current frontmost app unless it's ClipPaw itself.
@MainActor func frontmostOtherApp() -> NSRunningApplication? {
    guard let app = NSWorkspace.shared.frontmostApplication, !app.isClipPaw else { return nil }
    return app
}

extension NSView {
    /// Depth-first search for the first editable NSTextField.
    func firstEditableTextField() -> NSTextField? {
        if let tf = self as? NSTextField, tf.isEditable { return tf }
        for sub in subviews {
            if let found = sub.firstEditableTextField() { return found }
        }
        return nil
    }
}
