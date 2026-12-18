import SwiftUI
import AppKit
import CoreGraphics

@MainActor struct OnboardingView: View {
    let close: () -> Void

    @PawState private var axGranted = PasteService.hasAccessibility
    @PawState private var screenGranted = CGPreflightScreenCaptureAccess()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    static let accessibilityURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let screenRecordingURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("onb.welcome")).font(.title2.bold())
                    Text(L10n.t("onb.subtitle")).foregroundStyle(.secondary)
                }
            }

            permissionRow(
                symbol: "keyboard",
                title: L10n.t("onb.axTitle"),
                detail: L10n.t("onb.axDetail"),
                granted: axGranted,
                request: {
                    PasteService.requestAccessibility()
                    open(OnboardingView.accessibilityURL)
                })

            permissionRow(
                symbol: "text.viewfinder",
                title: L10n.t("onb.screenTitle"),
                detail: L10n.t("onb.screenDetail"),
                granted: screenGranted,
                request: {
                    _ = CGRequestScreenCaptureAccess()
                    open(OnboardingView.screenRecordingURL)
                })

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("onb.shortcutsTitle")).font(.headline)
                Text(L10n.t("onb.shortcuts"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L10n.t("onb.restartNote"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack {
                Button(L10n.t("onb.skip")) { finish() }
                Spacer()
                Button(L10n.t("onb.done")) { finish() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 520, minHeight: 480)
        .onReceive(timer) { _ in
            axGranted = PasteService.hasAccessibility
            screenGranted = CGPreflightScreenCaptureAccess()
        }
    }

    private func permissionRow(symbol: String, title: String, detail: String, granted: Bool, request: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .frame(width: 32)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.headline)
                    if granted {
                        Label(L10n.t("onb.granted"), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(granted ? L10n.t("onb.openSettings") : L10n.t("onb.grant")) { request() }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }

    private func finish() {
        Prefs.shared.onboardingDone = true
        close()
    }
}
