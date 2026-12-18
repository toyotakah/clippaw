import AppKit
import SwiftUI

/// Small transient toast near the bottom of the screen under the mouse.
@MainActor enum HUD {
    private static var panel: NSPanel?
    private static var token = 0

    static func show(_ message: String, symbol: String = "checkmark.circle.fill", duration: Double = 1.6) {
        let view = HUDView(message: message, symbol: symbol)
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isReleasedWhenClosed = false
            panel = p
        }
        p.contentView = hosting
        p.setContentSize(size)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.18))
        }
        p.alphaValue = 1
        p.orderFrontRegardless()

        token += 1
        let current = token
        mainAfter(duration) {
            guard current == token, let p = panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: {
                onMain {
                    if current == token { p.orderOut(nil) }
                }
            })
        }
    }
}

@MainActor private struct HUDView: View {
    let message: String
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(3)
                .frame(maxWidth: 380, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .padding(6)
    }
}
