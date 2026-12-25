import AppKit
import SwiftUI
import CoreGraphics

/// Which privacy permission the drag guide is for.
@MainActor enum PermissionKind {
    case accessibility
    case screenRecording

    var settingsURLString: String {
        switch self {
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        }
    }

    /// Short permission name used inside the guide text.
    var name: String {
        switch self {
        case .accessibility: return L10n.t("guide.axName")
        case .screenRecording: return L10n.t("guide.screenName")
        }
    }

    var isGranted: Bool {
        switch self {
        case .accessibility: return PasteService.hasAccessibility
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        }
    }
}

@MainActor
private final class PermissionGuideModel: ObservableObject {
    let kind: PermissionKind
    @Published var granted = false

    init(kind: PermissionKind) {
        self.kind = kind
    }
}

/// Floating guide shown while granting a permission in System Settings.
///
/// Opens the relevant Privacy page and floats a small panel near the bottom
/// of the screen with a draggable ClipPaw card. Dragging the card into the
/// settings list adds ClipPaw.app there, which is much easier than finding
/// it through the "+" file picker (and helps when a stale entry from an
/// older signature has to be removed and re-added). The panel polls the
/// grant state and closes itself once the permission is on.
@MainActor enum PermissionDragGuide {
    private static var panel: NSPanel?
    private static var timer: Timer?
    private static var deadline: Date?
    private static var token = 0

    /// Open System Settings for `kind` and show the drag guide panel.
    /// If the permission is already granted, only Settings is opened.
    static func show(_ kind: PermissionKind) {
        if let url = URL(string: kind.settingsURLString) {
            NSWorkspace.shared.open(url)
        }
        guard !kind.isGranted else { return }

        close()
        token += 1
        let current = token
        let model = PermissionGuideModel(kind: kind)
        let view = PermissionGuideView(model: model) { close() }
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize

        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isReleasedWhenClosed = false
        p.contentView = hosting
        p.setContentSize(size)
        panel = p

        // Bottom center of the screen the mouse is on, like the HUD, so it
        // sits below the Settings window's list.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 24))
        }
        p.orderFrontRegardless()

        deadline = Date().addingTimeInterval(300)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            onMain {
                guard current == token else { return }
                if kind.isGranted {
                    model.granted = true
                    stopTimer()
                    mainAfter(1.8) {
                        if current == token { close() }
                    }
                } else if let deadline, Date() > deadline {
                    close()
                }
            }
        }
    }

    static func close() {
        token += 1
        stopTimer()
        panel?.orderOut(nil)
        panel = nil
        deadline = nil
    }

    private static func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

@MainActor private struct PermissionGuideView: View {
    @ObservedObject var model: PermissionGuideModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if model.granted {
                    Label(L10n.f("guide.granted", model.kind.name),
                          systemImage: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.green)
                } else {
                    Text(L10n.f("guide.dragTitle", model.kind.name))
                        .font(.system(size: 15, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if !model.granted {
                // Draggable app card: dropping it on the Settings list adds
                // ClipPaw.app, same as dragging it from Finder.
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 36, height: 36)
                    Text("ClipPaw")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "hand.draw")
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12))
                )
                .onDrag {
                    NSItemProvider(object: Bundle.main.bundleURL as NSURL)
                }

                Text(L10n.t("guide.alreadyListed"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.kind == .screenRecording {
                Text(L10n.t("guide.screenRestart"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .padding(6)
    }
}
