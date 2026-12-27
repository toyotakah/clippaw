import AppKit
import CryptoKit
import Foundation
import Security

// MARK: - GitHub release model

struct ReleaseAsset: Decodable, Equatable {
    var name: String
    var downloadURL: URL
    var size: Int?

    enum CodingKeys: String, CodingKey {
        case name
        case downloadURL = "browser_download_url"
        case size
    }
}

struct ReleaseInfo: Decodable, Equatable {
    var tagName: String
    var name: String?
    var body: String?
    var htmlURL: URL?
    var assets: [ReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
    }
}

// MARK: - Pure logic (unit-tested)

enum UpdateLogic {
    static let checksumsAssetName = "SHA256SUMS.txt"

    /// "v1.2.0" → "1.2.0"
    static func normalize(_ tag: String) -> String {
        var s = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.first == "v" || s.first == "V" { s.removeFirst() }
        return s
    }

    /// Numeric components; a pre-release / build suffix ("-beta", "+5") is ignored.
    static func components(_ version: String) -> [Int] {
        let core = normalize(version).prefix { $0 != "-" && $0 != "+" && $0 != " " }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { part -> Int in
            Int(part.prefix { $0.isASCII && $0.isNumber }) ?? 0
        }
        return parts.isEmpty ? [0] : parts
    }

    /// Numeric, component-wise comparison ("1.10.0" > "1.9.3", "1.1" == "1.1.0").
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = components(a), y = components(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        compare(remote, local) == .orderedDescending
    }

    /// Parses `shasum -a 256` output ("<hex>  <name>" or "<hex> *<name>") → [name: lowercase hex].
    static func parseChecksums(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let hash = String(line[..<space]).lowercased()
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            var name = line[space...].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            if !name.isEmpty { out[name] = hash }
        }
        return out
    }

    static func zipAssetName(version: String) -> String { "ClipPaw-\(version)-mac.zip" }

    /// The `ClipPaw-<version>-mac.zip` asset (any `-mac.zip` as a fallback).
    static func zipAsset(in assets: [ReleaseAsset], version: String) -> ReleaseAsset? {
        let exact = zipAssetName(version: version)
        return assets.first { $0.name == exact } ?? assets.first { $0.name.hasSuffix("-mac.zip") }
    }

    static func truncatedNotes(_ body: String?, limit: Int = 1500) -> String {
        let text = (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return L10n.t("update.noNotes") }
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "…"
    }
}

// MARK: - Errors

enum UpdateError: LocalizedError {
    case http(Int)
    case rateLimited
    case noRelease
    case invalidResponse
    case noAsset
    case checksumMissing
    case checksumMismatch
    case signingMismatch
    case unzip(String)
    case badBundle(String)
    case replace(String)
    case restoreFailed(String)

    var errorDescription: String? {
        switch self {
        case .http(let code): return L10n.f("update.err.http", code)
        case .rateLimited: return L10n.t("update.err.rateLimit")
        case .noRelease: return L10n.t("update.err.noRelease")
        case .invalidResponse: return L10n.t("update.err.invalid")
        case .noAsset: return L10n.t("update.err.noAsset")
        case .checksumMissing: return L10n.t("update.err.checksumMissing")
        case .checksumMismatch: return L10n.t("update.err.checksum")
        case .signingMismatch: return L10n.t("update.err.signing")
        case .unzip(let s): return L10n.f("update.err.unzip", s)
        case .badBundle(let s): return L10n.f("update.err.bundle", s)
        case .replace(let s): return L10n.f("update.err.replace", s)
        case .restoreFailed(let path): return L10n.f("update.err.restore", path)
        }
    }
}

enum UpdateStep {
    case download, verify, extract, install, relaunch

    var titleKey: String {
        switch self {
        case .download: return "update.step.download"
        case .verify: return "update.step.verify"
        case .extract: return "update.step.extract"
        case .install: return "update.step.install"
        case .relaunch: return "update.step.relaunch"
        }
    }
}

struct InstallJob {
    var zipURL: URL
    var zipName: String
    /// SHA256SUMS.txt is required: an update without it is refused.
    var checksumsURL: URL
    var version: String
    var bundleURL: URL
    var bundleID: String
}

// MARK: - Blocking network / file work (call from a background queue only)

enum UpdateInstaller {
    private final class Box: @unchecked Sendable {
        var data: Data?
        var error: Error?
    }

    private static func request(_ url: URL, accept: String?, timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("ClipPaw", forHTTPHeaderField: "User-Agent")
        if let accept { req.setValue(accept, forHTTPHeaderField: "Accept") }
        return req
    }

    private static func check(_ response: URLResponse?) throws {
        guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return
        case 403, 429:
            if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" || http.statusCode == 429 {
                throw UpdateError.rateLimited
            }
            throw UpdateError.http(http.statusCode)
        default:
            throw UpdateError.http(http.statusCode)
        }
    }

    static func fetch(_ url: URL, accept: String? = nil) throws -> Data {
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request(url, accept: accept, timeout: 30)) { data, response, error in
            defer { sem.signal() }
            if let error { box.error = error; return }
            do {
                try UpdateInstaller.check(response)
                box.data = data ?? Data()
            } catch { box.error = error }
        }
        task.resume()
        sem.wait()
        if let e = box.error { throw e }
        guard let data = box.data else { throw UpdateError.invalidResponse }
        return data
    }

    static func fetchLatest(_ url: URL) throws -> ReleaseInfo {
        let data: Data
        do {
            data = try fetch(url, accept: "application/vnd.github+json")
        } catch UpdateError.http(404) {
            throw UpdateError.noRelease
        }
        do {
            return try JSONDecoder().decode(ReleaseInfo.self, from: data)
        } catch {
            throw UpdateError.invalidResponse
        }
    }

    static func download(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) throws {
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.downloadTask(with: request(url, accept: nil, timeout: 60)) { tmp, response, error in
            defer { sem.signal() }
            if let error { box.error = error; return }
            do {
                try UpdateInstaller.check(response)
                guard let tmp else { throw UpdateError.invalidResponse }
                // The temporary file is deleted when this handler returns: move it now.
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
            } catch { box.error = error }
        }
        let observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
        task.resume()
        sem.wait()
        observation.invalidate()
        if let e = box.error { throw e }
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// DER data of the leaf signing certificate, or nil when the bundle
    /// is ad-hoc signed / unsigned / its signature does not validate.
    static func leafCertificate(of bundleURL: URL) -> Data? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &code) == errSecSuccess,
              let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(), nil) == errSecSuccess else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSSigningInformation))
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let dict = info as NSDictionary?,
              let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { return nil }
        return SecCertificateCopyData(leaf) as Data
    }

    /// True when the running copy can't be replaced in place (DMG, App Translocation,
    /// read-only volume, no write permission, or not running from an .app bundle).
    static func cannotUpdateInPlace(_ bundleURL: URL, expectedBundleID: String) -> Bool {
        let path = bundleURL.path
        if bundleURL.pathExtension != "app" { return true }
        if Bundle.main.bundleIdentifier != expectedBundleID { return true }
        if path.contains("/AppTranslocation/") { return true }
        if let v = try? bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]), v.volumeIsReadOnly == true { return true }
        let fm = FileManager.default
        if !fm.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path) { return true }
        if !fm.isWritableFile(atPath: path) { return true }
        return false
    }

    /// Download → verify → unzip → check bundle → strip quarantine → swap bundles.
    /// On return the new app is at `job.bundleURL`; on throw the original app is in place.
    static func install(_ job: InstallJob, report: @escaping @Sendable (UpdateStep, Double?) -> Void) throws {
        let fm = FileManager.default
        // A temp dir on the same volume as the app, so the swap is a pair of renames.
        let work: URL
        let backup: URL
        let backupBesideApp: Bool
        if let w = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                               appropriateFor: job.bundleURL, create: true) {
            work = w
            backup = w.appendingPathComponent("ClipPaw-previous.app", isDirectory: true)
            backupBesideApp = false
        } else {
            work = fm.temporaryDirectory.appendingPathComponent("ClipPaw-update-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            // The temp dir may be on another volume; keep the backup move a plain rename.
            backup = job.bundleURL.deletingLastPathComponent()
                .appendingPathComponent(".ClipPaw-previous-" + UUID().uuidString + ".app", isDirectory: true)
            backupBesideApp = true
        }

        let zip = work.appendingPathComponent(job.zipName)
        let extracted = work.appendingPathComponent("extracted", isDirectory: true)
        let newApp: URL
        do {
            report(.download, 0)
            try download(job.zipURL, to: zip) { report(.download, $0) }

            report(.verify, nil)
            let text = String(decoding: try fetch(job.checksumsURL), as: UTF8.self)
            guard let expected = UpdateLogic.parseChecksums(text)[job.zipName] else {
                throw UpdateError.checksumMissing
            }
            guard try sha256Hex(of: zip) == expected else { throw UpdateError.checksumMismatch }

            report(.extract, nil)
            try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
            let unzip = run("/usr/bin/ditto", ["-x", "-k", zip.path, extracted.path])
            guard unzip.status == 0 else { throw UpdateError.unzip(unzip.output) }

            var app = extracted.appendingPathComponent("ClipPaw.app", isDirectory: true)
            if !fm.fileExists(atPath: app.path) {
                let found = (try? fm.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)) ?? []
                guard let any = found.first(where: { $0.pathExtension == "app" }) else {
                    throw UpdateError.badBundle("ClipPaw.app not found")
                }
                app = any
            }
            let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
            let bid = info?["CFBundleIdentifier"] as? String
            guard bid == job.bundleID else {
                throw UpdateError.badBundle("bundle id \(bid ?? "?")")
            }
            let ver = info?["CFBundleShortVersionString"] as? String ?? "?"
            guard UpdateLogic.compare(ver, job.version) == .orderedSame else {
                throw UpdateError.badBundle("version \(ver) ≠ \(job.version)")
            }
            let exe = info?["CFBundleExecutable"] as? String ?? "ClipPaw"
            guard fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/" + exe).path) else {
                throw UpdateError.badBundle("executable missing")
            }
            // When the running copy is certificate-signed, the update
            // must be signed with the same leaf certificate (ad-hoc
            // local builds have no leaf and skip this check).
            if let currentLeaf = leafCertificate(of: job.bundleURL),
               leafCertificate(of: app) != currentLeaf {
                throw UpdateError.signingMismatch
            }
            // Not fatal: the attribute is usually absent (URLSession doesn't quarantine).
            run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
            newApp = app
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }

        report(.install, nil)
        do {
            try fm.moveItem(at: job.bundleURL, to: backup)
        } catch {
            try? fm.removeItem(at: work)
            throw UpdateError.replace(error.localizedDescription)
        }
        do {
            try fm.moveItem(at: newApp, to: job.bundleURL)
        } catch {
            let reason = error.localizedDescription
            // Restore the previous version.
            if fm.fileExists(atPath: job.bundleURL.path) { try? fm.removeItem(at: job.bundleURL) }
            do {
                try fm.moveItem(at: backup, to: job.bundleURL)
            } catch {
                throw UpdateError.restoreFailed(backup.path)
            }
            try? fm.removeItem(at: work)
            throw UpdateError.replace(reason)
        }
        // A backup in the temporary folder is left for the system to clean up.
        try? fm.removeItem(at: zip)
        try? fm.removeItem(at: extracted)
        if backupBesideApp { try? fm.removeItem(at: backup) }
    }
}

// MARK: - Updater (UI + scheduling)

@MainActor final class Updater: ObservableObject {
    static let shared = Updater()

    static let bundleID = "app.clippaw.mac"
    static let latestAPI = URL(string: "https://api.github.com/repos/toyotakah/clippaw/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/toyotakah/clippaw/releases/latest")!
    private static let lastCheckKey = "updateLastCheck"
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    enum Phase { case idle, checking, updating }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastCheck: Date?

    /// A manual check is waiting for the current check's result (show alerts).
    private var userWaiting = false
    private var presentingAlert = false
    private var timer: Timer?
    private var progressWindow: UpdateProgressWindow?

    var isBusy: Bool { phase != .idle }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private init() {
        lastCheck = UserDefaults.standard.object(forKey: Updater.lastCheckKey) as? Date
    }

    /// Automatic check a few seconds after launch, then at most once per 24 h.
    func start() {
        mainAfter(6) { Updater.shared.automaticCheck(onLaunch: true) }
        let t = Timer(timeInterval: 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { Updater.shared.automaticCheck(onLaunch: false) }
        }
        // .default mode only: never fires while an alert is running modally.
        RunLoop.main.add(t, forMode: .default)
        timer = t
    }

    private func automaticCheck(onLaunch: Bool) {
        guard Prefs.shared.autoCheckUpdates, phase == .idle, !presentingAlert else { return }
        if !onLaunch, let last = lastCheck, Date().timeIntervalSince(last) < Updater.checkInterval { return }
        check(userInitiated: false)
    }

    /// Menu bar / Settings → About.
    func checkNow() {
        switch phase {
        case .updating:
            progressWindow?.show()
        case .checking:
            userWaiting = true
        case .idle:
            guard !presentingAlert else { return }
            check(userInitiated: true)
        }
    }

    private func check(userInitiated: Bool) {
        phase = .checking
        userWaiting = userInitiated
        let url = Updater.latestAPI
        DispatchQueue.global(qos: .utility).async {
            let result = Result<ReleaseInfo, Error>(catching: { try UpdateInstaller.fetchLatest(url) })
            onMain { Updater.shared.finishCheck(result) }
        }
    }

    private func finishCheck(_ result: Result<ReleaseInfo, Error>) {
        let user = userWaiting
        userWaiting = false
        phase = .idle
        switch result {
        case .failure(let error):
            // Automatic check failures stay silent.
            if user { showError(L10n.t("update.checkFailed"), error, releasePage: nil) }
        case .success(let release):
            let now = Date()
            lastCheck = now
            UserDefaults.standard.set(now, forKey: Updater.lastCheckKey)
            let remote = UpdateLogic.normalize(release.tagName)
            if UpdateLogic.isNewer(remote, than: Updater.currentVersion) {
                presentUpdate(release, version: remote)
            } else if user {
                showUpToDate()
            }
        }
    }

    // MARK: Alerts

    private func presentUpdate(_ release: ReleaseInfo, version: String) {
        guard !presentingAlert else { return }
        presentingAlert = true
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L10n.f("update.available.title", version)
        alert.informativeText = L10n.f("update.available.info", Updater.currentVersion)
        alert.accessoryView = notesView(UpdateLogic.truncatedNotes(release.body))
        alert.addButton(withTitle: L10n.t("update.now"))
        let later = alert.addButton(withTitle: L10n.t("update.later"))
        later.keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L10n.t("update.openPage"))
        let response = alert.runModal()
        presentingAlert = false
        switch response {
        case .alertFirstButtonReturn:
            mainAfter(0.05) { Updater.shared.beginUpdate(release, version: version) }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(release.htmlURL ?? Updater.releasesPage)
        default:
            break
        }
    }

    private func notesView(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 180)
        scroll.borderType = .bezelBorder
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.isSelectable = true
            tv.font = .systemFont(ofSize: 12)
            tv.textContainerInset = NSSize(width: 4, height: 6)
            tv.string = text
        }
        return scroll
    }

    private func showUpToDate() {
        presentingAlert = true
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L10n.t("update.upToDate.title")
        alert.informativeText = L10n.f("update.upToDate.info", Updater.currentVersion)
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.runModal()
        presentingAlert = false
    }

    private func showError(_ title: String, _ error: Error, releasePage: URL?) {
        presentingAlert = true
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        var info = error.localizedDescription
        if releasePage != nil { info += "\n\n" + L10n.t("update.manualHint") }
        alert.informativeText = info
        alert.addButton(withTitle: L10n.t("common.ok"))
        if releasePage != nil { alert.addButton(withTitle: L10n.t("update.openPage")) }
        let response = alert.runModal()
        presentingAlert = false
        if response == .alertSecondButtonReturn, let releasePage {
            NSWorkspace.shared.open(releasePage)
        }
    }

    private func showCannotUpdateInPlace(_ page: URL) {
        presentingAlert = true
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L10n.t("update.cannotInPlace.title")
        alert.informativeText = L10n.t("update.cannotInPlace.info")
        alert.addButton(withTitle: L10n.t("update.openPage"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        let response = alert.runModal()
        presentingAlert = false
        if response == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
    }

    // MARK: Update flow

    private func beginUpdate(_ release: ReleaseInfo, version: String) {
        guard phase == .idle else { return }
        let page = release.htmlURL ?? Updater.releasesPage
        let bundleURL = Bundle.main.bundleURL
        if UpdateInstaller.cannotUpdateInPlace(bundleURL, expectedBundleID: Updater.bundleID) {
            showCannotUpdateInPlace(page)
            return
        }
        guard let zip = UpdateLogic.zipAsset(in: release.assets, version: version) else {
            showError(L10n.t("update.failed"), UpdateError.noAsset, releasePage: page)
            return
        }
        guard let sums = release.assets.first(where: { $0.name == UpdateLogic.checksumsAssetName }) else {
            showError(L10n.t("update.failed"), UpdateError.checksumMissing, releasePage: page)
            return
        }
        let job = InstallJob(zipURL: zip.downloadURL, zipName: zip.name, checksumsURL: sums.downloadURL,
                             version: version, bundleURL: bundleURL, bundleID: Updater.bundleID)

        phase = .updating
        let window = UpdateProgressWindow()
        progressWindow = window
        window.update(.download, 0)
        window.show()

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result<Void, Error>(catching: {
                try UpdateInstaller.install(job) { step, fraction in
                    onMain { Updater.shared.progressWindow?.update(step, fraction) }
                }
            })
            onMain { Updater.shared.finishUpdate(result, job: job, page: page) }
        }
    }

    private func finishUpdate(_ result: Result<Void, Error>, job: InstallJob, page: URL) {
        switch result {
        case .failure(let error):
            progressWindow?.close()
            progressWindow = nil
            phase = .idle
            showError(L10n.t("update.failed"), error, releasePage: page)
        case .success:
            progressWindow?.update(.relaunch, nil)
            relaunch(bundlePath: job.bundleURL.path)
            // Give the progress window a moment to draw, then quit (applicationWillTerminate saves state).
            mainAfter(0.3) { NSApp.terminate(nil) }
        }
    }

    /// Opens the new copy with `/usr/bin/open -n` once this process has exited
    /// (avoids two instances fighting over hotkeys / storage).
    private func relaunch(bundlePath: String) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "i=0; while kill -0 \(pid) 2>/dev/null && [ $i -lt 150 ]; do sleep 0.2; i=$((i+1)); done; exec /usr/bin/open -n \"$0\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, bundlePath]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            // Fallback: launch right away.
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-n", bundlePath]
            try? open.run()
        }
    }
}

// MARK: - Progress panel

@MainActor private final class UpdateProgressWindow {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 96),
                        styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = L10n.t("update.progress.title")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating

        bar.style = .bar
        bar.isIndeterminate = true
        bar.minValue = 0
        bar.maxValue = 1
        bar.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 96))
        content.addSubview(label)
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            bar.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        ])
        panel.contentView = content
    }

    func show() {
        if !panel.isVisible { panel.center() }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func update(_ step: UpdateStep, _ fraction: Double?) {
        label.stringValue = L10n.t(step.titleKey)
        if let fraction {
            if bar.isIndeterminate {
                bar.stopAnimation(nil)
                bar.isIndeterminate = false
            }
            bar.doubleValue = min(max(fraction, 0), 1)
        } else {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
    }

    func close() {
        bar.stopAnimation(nil)
        panel.orderOut(nil)
    }
}
