import SwiftUI
import AppKit

/// Frosted, translucent window background. `cornerRadius > 0` masks it to a
/// rounded rectangle (maskImage is the supported way to round a behind-window
/// NSVisualEffectView).
@MainActor struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        if cornerRadius > 0 { v.maskImage = VisualEffectBackground.roundedMask(radius: cornerRadius) }
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Hosting view that reacts to the first click even when its window is not key
/// (used for the preview panel, which never becomes key).
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Font scale for the panel + preview (Settings › Font size).
private struct PanelFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var panelFontScale: CGFloat {
        get { self[PanelFontScaleKey.self] }
        set { self[PanelFontScaleKey.self] = newValue }
    }
}

enum PanelMetrics {
    static let cornerRadius: CGFloat = 24
    static let searchHeight: CGFloat = 42
    static let chipHeight: CGFloat = 30
    static let textRowHeight: CGFloat = 38
    static let imageRowHeight: CGFloat = 72
}

/// Stable color per snippet folder (derived from the name; no stored setting).
enum FolderColor {
    private static let palette: [Color] = [.orange, .green, .purple, .pink, .teal, .yellow, .red, .indigo, .mint, .brown]

    static func color(for folder: String) -> Color {
        guard !folder.isEmpty else { return .gray }
        // djb2 over unicode scalars: deterministic across launches (unlike hashValue).
        var h: UInt32 = 5381
        for u in folder.unicodeScalars {
            h = (h &<< 5) &+ h &+ u.value
        }
        return palette[Int(h % UInt32(palette.count))]
    }
}

/// App icons by bundle id, cached (urlForApplication is too slow to call per row).
@MainActor enum AppIconCache {
    private static var cache: [String: NSImage] = [:]
    private static var missing = Set<String>()

    static func icon(bundleID: String?) -> NSImage? {
        guard let bid = bundleID, !bid.isEmpty else { return nil }
        if let img = cache[bid] { return img }
        if missing.contains(bid) { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else {
            missing.insert(bid)
            return nil
        }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        cache[bid] = img
        return img
    }

    private static var names: [String: String] = [:]

    /// Localized app name ("パスワード", "Safari"…), nil if the app isn't installed.
    static func displayName(bundleID: String?) -> String? {
        guard let bid = bundleID, !bid.isEmpty else { return nil }
        if let n = names[bid] { return n }
        if missing.contains(bid) { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else {
            missing.insert(bid)
            return nil
        }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        names[bid] = name
        return name
    }
}

/// Rounded "pill" label used by the panel and editors: title + dimmed key hint.
@MainActor struct PillLabel: View {
    let title: String
    var hint: String? = nil
    var symbol: String? = nil
    var icon: NSImage? = nil
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            }
            if let symbol {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            }
            Text(title).font(.system(size: 12, weight: .semibold))
            if let hint {
                Text(hint)
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.6)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .foregroundStyle(prominent ? Color.white : Color.primary)
        .background(
            Capsule(style: .continuous)
                .fill(prominent ? Color.accentColor : Color.primary.opacity(0.08))
        )
        .contentShape(Capsule(style: .continuous))
    }
}

/// Small round blue badge with a number (multi-selection order).
@MainActor struct NumberBadge: View {
    let number: Int
    var size: CGFloat = 18

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.6, weight: .bold, design: .rounded))
            .foregroundStyle(Color.white)
            .frame(minWidth: size, minHeight: size)
            .padding(.horizontal, number > 9 ? 3 : 0)
            .background(Capsule().fill(Color.accentColor))
    }
}

/// "…" menu button with no indicator, using only macOS 12+ menu styling
/// (replaces the deprecated `.menuStyle(.borderlessButton)`).
@MainActor struct EllipsisMenu<Content: View>: View {
    var symbol: String = "ellipsis"
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
