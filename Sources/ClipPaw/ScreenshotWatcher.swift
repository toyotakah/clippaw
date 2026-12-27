import AppKit

/// Polls a folder (default: the macOS screenshot location) and adds new images to history.
@MainActor final class ScreenshotWatcher {
    private var timer: Timer?
    private var known = Set<String>()
    private var folder: URL?
    private let exts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif"]

    func configure(enabled: Bool, folderPath: String) {
        timer?.invalidate()
        timer = nil
        guard enabled, !folderPath.isEmpty else { folder = nil; return }
        let url = URL(fileURLWithPath: folderPath, isDirectory: true)
        folder = url
        // Only files that appear after enabling are added.
        known = Set(listImages(in: url).map { $0.lastPathComponent })
        let t = Timer(timeInterval: 2.0, repeats: true) { _ in
            MainActor.assumeIsolated { AppController.shared.screenshots.scan() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func listImages(in dir: URL) -> [URL] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir,
                                                     includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        return urls.filter { exts.contains($0.pathExtension.lowercased()) }
    }

    /// Marks everything currently in the folder as seen, so screenshots
    /// taken while recording was paused are not added after resuming.
    func markCurrentAsKnown() {
        guard let folder else { return }
        known.formUnion(listImages(in: folder).map { $0.lastPathComponent })
    }

    func scan() {
        guard let folder else { return }
        if Prefs.shared.recordingPaused {
            markCurrentAsKnown()
            return
        }
        let now = Date()
        for url in listImages(in: folder) where !known.contains(url.lastPathComponent) {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = values?.fileSize ?? 0
            let mtime = values?.contentModificationDate ?? now
            // Wait until the file is fully written.
            guard size > 0, now.timeIntervalSince(mtime) > 0.8 else { continue }
            known.insert(url.lastPathComponent)
            AppState.shared.ingestImageFile(url, source: SourceInfo(name: L10n.t("src.screenshot"), bundleID: "com.apple.screencaptureui"))
        }
    }
}
