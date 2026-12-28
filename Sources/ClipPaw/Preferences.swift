import Foundation
import CoreGraphics
import Combine

/// A global hotkey: virtual key code + Carbon modifier mask.
struct HotKeyCombo: Codable, Equatable {
    // Carbon modifier bits (same values as Carbon's cmdKey/shiftKey/optionKey/controlKey).
    static let cmd: UInt32 = 256
    static let shift: UInt32 = 512
    static let option: UInt32 = 2048
    static let control: UInt32 = 4096

    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyLabel: String

    var display: String {
        var s = ""
        if carbonModifiers & HotKeyCombo.control != 0 { s += "⌃" }
        if carbonModifiers & HotKeyCombo.option != 0 { s += "⌥" }
        if carbonModifiers & HotKeyCombo.shift != 0 { s += "⇧" }
        if carbonModifiers & HotKeyCombo.cmd != 0 { s += "⌘" }
        return s + keyLabel
    }

    // kVK_ANSI_V = 9, kVK_ANSI_S = 1, kVK_ANSI_E = 14, kVK_ANSI_C = 8
    /// ⇧⌘V: open the panel (hold ⇧⌘ and tap V to cycle, release to paste).
    static let defaultPanel: HotKeyCombo? = HotKeyCombo(keyCode: 9, carbonModifiers: cmd | shift, keyLabel: "V")
    /// ⇧⌘E: resume the last editor session.
    static let defaultResumeEdit: HotKeyCombo? = HotKeyCombo(keyCode: 14, carbonModifiers: cmd | shift, keyLabel: "E")
    /// Edit selected text: off by default.
    static let defaultEdit: HotKeyCombo? = nil
    /// ⌃⌘C: pick a color from the screen.
    static let defaultColorPicker: HotKeyCombo? = HotKeyCombo(keyCode: 8, carbonModifiers: control | cmd, keyLabel: "C")
    /// ⌃⌘S: capture text from a screen region.
    static let defaultOCR: HotKeyCombo? = HotKeyCombo(keyCode: 1, carbonModifiers: control | cmd, keyLabel: "S")

    /// Defaults of earlier builds; migrated once to the new defaults.
    static let legacyPanel = HotKeyCombo(keyCode: 9, carbonModifiers: option, keyLabel: "V")
    static let legacyOCR = HotKeyCombo(keyCode: 1, carbonModifiers: option, keyLabel: "S")
    static let legacyEdit = HotKeyCombo(keyCode: 14, carbonModifiers: option, keyLabel: "E")
    static let legacyEdit2 = HotKeyCombo(keyCode: 14, carbonModifiers: control | cmd, keyLabel: "E")
}

/// What ClipPaw does with copies made in a given app.
enum AppRecordMode: String, Codable, CaseIterable {
    /// Record normally (copies marked confidential are still skipped).
    case record
    /// Never read the clipboard while this app is the source.
    case never
    /// Record even copies the app marks as confidential/transient.
    case evenIfConfidential

    var titleKey: String {
        switch self {
        case .record: return "rule.record"
        case .never: return "rule.never"
        case .evenIfConfidential: return "rule.evenIfConfidential"
        }
    }
}

struct AppRule: Codable, Equatable, Identifiable {
    var bundleID: String
    /// Display name remembered when the rule was added (the app may be uninstalled later).
    var name: String
    var mode: AppRecordMode
    var id: String { bundleID }
}

enum AppearanceMode: String, CaseIterable {
    case system, light, dark
    var titleKey: String { "appearance." + rawValue }
}

enum PanelFontSize: String, CaseIterable {
    case small, medium, large
    var titleKey: String { "fontSize." + rawValue }
    var scale: CGFloat {
        switch self {
        case .small: return 0.9
        case .medium: return 1.0
        case .large: return 1.15
        }
    }
}

/// Where the history panel opens.
enum PanelPosition: String, CaseIterable {
    /// At the mouse cursor (original behaviour).
    case cursor
    /// Always the same place: centered on the screen with the mouse.
    case fixed
    var titleKey: String { "panelPosition." + rawValue }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    static let defaultAppRules: [AppRule] = [
        AppRule(bundleID: "com.apple.Passwords", name: "Passwords", mode: .never),
        AppRule(bundleID: "com.bitwarden.desktop", name: "Bitwarden", mode: .never),
        AppRule(bundleID: "com.apple.keychainaccess", name: "Keychain Access", mode: .never),
        AppRule(bundleID: "com.1password.1password", name: "1Password", mode: .never),
        AppRule(bundleID: "com.agilebits.onepassword7", name: "1Password 7", mode: .never),
        AppRule(bundleID: "com.lastpass.LastPass", name: "LastPass", mode: .never),
        AppRule(bundleID: "com.dashlane.Dashlane", name: "Dashlane", mode: .never),
    ]

    /// Retention choices (days; 0 = forever) and item limits (0 = unlimited).
    static let dayOptions: [Int] = [1, 7, 30, 90, 180, 365, 0]
    static let itemOptions: [Int] = [100, 300, 1000, 3000, 10_000, 0]

    @Published var maxItems: Int { didSet { d.set(maxItems, forKey: "maxItems") } }
    @Published var maxDays: Int { didSet { d.set(maxDays, forKey: "maxDays") } }
    @Published var fetchLinkTitles: Bool { didSet { d.set(fetchLinkTitles, forKey: "fetchLinkTitles") } }
    @Published var ocrCopiedImages: Bool { didSet { d.set(ocrCopiedImages, forKey: "ocrCopiedImages") } }
    @Published var screenshotsEnabled: Bool { didSet { d.set(screenshotsEnabled, forKey: "screenshotsEnabled") } }
    @Published var screenshotsFolder: String { didSet { d.set(screenshotsFolder, forKey: "screenshotsFolder") } }
    @Published var appRules: [AppRule] { didSet { saveRules() } }
    /// Snippet sync on/off. The name predates custom sync folders and is
    /// kept so existing installs keep their setting; it now gates sync
    /// to whichever target `syncFolderPath` selects.
    @Published var iCloudSync: Bool { didSet { d.set(iCloudSync, forKey: "iCloudSync") } }
    /// Custom sync folder (Google Drive / OneDrive / Dropbox etc.).
    /// Empty = sync via iCloud Drive, as before.
    @Published var syncFolderPath: String { didSet { d.set(syncFolderPath, forKey: "syncFolderPath") } }
    @Published var doubleCopyEnabled: Bool { didSet { d.set(doubleCopyEnabled, forKey: "doubleCopyEnabled") } }
    @Published var onboardingDone: Bool { didSet { d.set(onboardingDone, forKey: "onboardingDone") } }
    @Published var recordingPaused: Bool { didSet { d.set(recordingPaused, forKey: "recordingPaused") } }
    @Published var userFolders: [String] { didSet { d.set(userFolders, forKey: "userFolders") } }
    /// Snippet folders created explicitly (they may not contain snippets yet).
    @Published var snippetFolderNames: [String] { didSet { d.set(snippetFolderNames, forKey: "snippetFolderNames") } }
    /// Manual order of the snippet folders ("" = No Folder included).
    /// Empty = never reordered; display falls back to name order.
    @Published var snippetFolderOrder: [String] { didSet { d.set(snippetFolderOrder, forKey: "snippetFolderOrder") } }
    /// When the folder order last changed; nil = never reordered. Stored
    /// truncated to whole seconds to match the archive date precision.
    @Published var snippetFolderOrderUpdatedAt: Date? {
        didSet {
            if let snippetFolderOrderUpdatedAt {
                d.set(snippetFolderOrderUpdatedAt, forKey: "snippetFolderOrderUpdatedAt")
            } else {
                d.removeObject(forKey: "snippetFolderOrderUpdatedAt")
            }
        }
    }
    /// Show the preview panel next to the history panel.
    @Published var showPreview: Bool { didSet { d.set(showPreview, forKey: "showPreview") } }
    @Published var oneHandedPaste: Bool { didSet { d.set(oneHandedPaste, forKey: "oneHandedPaste") } }
    @Published var ocrSound: Bool { didSet { d.set(ocrSound, forKey: "ocrSound") } }
    @Published var appearance: AppearanceMode { didSet { d.set(appearance.rawValue, forKey: "appearance") } }
    @Published var fontSize: PanelFontSize { didSet { d.set(fontSize.rawValue, forKey: "fontSize") } }
    @Published var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    /// Off = choosing an item in the panel only copies it.
    @Published var autoPaste: Bool { didSet { d.set(autoPaste, forKey: "autoPaste") } }
    @Published var sampleSnippetsSeeded: Bool { didSet { d.set(sampleSnippetsSeeded, forKey: "sampleSnippetsSeeded") } }
    /// Check GitHub Releases for a new version on launch and every 24 h.
    @Published var autoCheckUpdates: Bool { didSet { d.set(autoCheckUpdates, forKey: "autoCheckUpdates") } }
    @Published var panelPosition: PanelPosition { didSet { d.set(panelPosition.rawValue, forKey: "panelPosition") } }
    /// Modifier + ⌫ that deletes selected items in the panel.
    @Published var deleteShortcut: DeleteShortcut { didSet { d.set(deleteShortcut.rawValue, forKey: "deleteShortcut") } }

    // Global shortcuts; nil = off.
    @Published var panelHotKey: HotKeyCombo? { didSet { saveHotKey(panelHotKey, "panelHotKey") } }
    @Published var resumeEditHotKey: HotKeyCombo? { didSet { saveHotKey(resumeEditHotKey, "resumeEditHotKey") } }
    @Published var editHotKey: HotKeyCombo? { didSet { saveHotKey(editHotKey, "editHotKey") } }
    @Published var colorPickerHotKey: HotKeyCombo? { didSet { saveHotKey(colorPickerHotKey, "colorPickerHotKey") } }
    @Published var ocrHotKey: HotKeyCombo? { didSet { saveHotKey(ocrHotKey, "ocrHotKey") } }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "maxItems": 1000,
            "maxDays": 30,
            "fetchLinkTitles": true,
            "ocrCopiedImages": true,
            "screenshotsEnabled": true,
            "iCloudSync": false,
            "doubleCopyEnabled": true,
            "onboardingDone": false,
            "recordingPaused": false,
            "showPreview": true,
            "oneHandedPaste": true,
            "ocrSound": true,
            "appearance": AppearanceMode.system.rawValue,
            "fontSize": PanelFontSize.medium.rawValue,
            "showMenuBarIcon": true,
            "autoPaste": true,
            "sampleSnippetsSeeded": false,
            "autoCheckUpdates": true,
            "panelPosition": PanelPosition.cursor.rawValue,
            "deleteShortcut": DeleteShortcut.commandDelete.rawValue,
        ])
        Prefs.migrateHotKeys(d)
        maxItems = d.integer(forKey: "maxItems")
        maxDays = d.integer(forKey: "maxDays")
        fetchLinkTitles = d.bool(forKey: "fetchLinkTitles")
        ocrCopiedImages = d.bool(forKey: "ocrCopiedImages")
        screenshotsEnabled = d.bool(forKey: "screenshotsEnabled")
        screenshotsFolder = d.string(forKey: "screenshotsFolder") ?? Prefs.systemScreenshotFolder()
        appRules = Prefs.loadRules(d)
        iCloudSync = d.bool(forKey: "iCloudSync")
        syncFolderPath = d.string(forKey: "syncFolderPath") ?? ""
        doubleCopyEnabled = d.bool(forKey: "doubleCopyEnabled")
        onboardingDone = d.bool(forKey: "onboardingDone")
        recordingPaused = d.bool(forKey: "recordingPaused")
        userFolders = d.stringArray(forKey: "userFolders") ?? []
        snippetFolderNames = d.stringArray(forKey: "snippetFolderNames") ?? []
        snippetFolderOrder = d.stringArray(forKey: "snippetFolderOrder") ?? []
        snippetFolderOrderUpdatedAt = d.object(forKey: "snippetFolderOrderUpdatedAt") as? Date
        showPreview = d.bool(forKey: "showPreview")
        oneHandedPaste = d.bool(forKey: "oneHandedPaste")
        ocrSound = d.bool(forKey: "ocrSound")
        appearance = AppearanceMode(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        fontSize = PanelFontSize(rawValue: d.string(forKey: "fontSize") ?? "") ?? .medium
        showMenuBarIcon = d.bool(forKey: "showMenuBarIcon")
        autoPaste = d.bool(forKey: "autoPaste")
        sampleSnippetsSeeded = d.bool(forKey: "sampleSnippetsSeeded")
        autoCheckUpdates = d.bool(forKey: "autoCheckUpdates")
        panelPosition = PanelPosition(rawValue: d.string(forKey: "panelPosition") ?? "") ?? .cursor
        deleteShortcut = DeleteShortcut(rawValue: d.string(forKey: "deleteShortcut") ?? "") ?? .commandDelete
        panelHotKey = Prefs.loadHotKey(d, "panelHotKey", fallback: HotKeyCombo.defaultPanel)
        resumeEditHotKey = Prefs.loadHotKey(d, "resumeEditHotKey", fallback: HotKeyCombo.defaultResumeEdit)
        editHotKey = Prefs.loadHotKey(d, "editHotKey", fallback: HotKeyCombo.defaultEdit)
        colorPickerHotKey = Prefs.loadHotKey(d, "colorPickerHotKey", fallback: HotKeyCombo.defaultColorPicker)
        ocrHotKey = Prefs.loadHotKey(d, "ocrHotKey", fallback: HotKeyCombo.defaultOCR)
    }

    /// Items unused for `maxDays` are removed (images too); `maxItems` caps the count. Pinned are exempt.
    var retentionPolicy: RetentionPolicy {
        RetentionPolicy(maxItems: max(0, maxItems), maxDays: max(0, maxDays), maxImageDays: 0)
    }

    // MARK: Per-app rules

    /// nil = no rule for this app (record normally).
    func recordMode(for bundleID: String?) -> AppRecordMode? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        return appRules.first { $0.bundleID == bundleID }?.mode
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(appRules) { d.set(data, forKey: "appRules") }
    }

    /// Stored rules, else rules converted from the older "excluded apps" list, else defaults.
    private static func loadRules(_ d: UserDefaults) -> [AppRule] {
        if let data = d.data(forKey: "appRules"),
           let rules = try? JSONDecoder().decode([AppRule].self, from: data) {
            return rules
        }
        if let legacy = d.stringArray(forKey: "excludedBundleIDs") {
            return legacy.map { bid in
                let name = defaultAppRules.first { $0.bundleID == bid }?.name ?? bid
                return AppRule(bundleID: bid, name: name, mode: .never)
            }
        }
        return defaultAppRules
    }

    // MARK: Hotkey storage

    private func saveHotKey(_ c: HotKeyCombo?, _ key: String) {
        if let c, let data = try? JSONEncoder().encode(c) {
            d.set(data, forKey: key)
            d.set(false, forKey: key + ".off")
        } else {
            d.removeObject(forKey: key)
            d.set(true, forKey: key + ".off")
        }
    }

    private static func loadHotKey(_ d: UserDefaults, _ key: String, fallback: HotKeyCombo?) -> HotKeyCombo? {
        if d.bool(forKey: key + ".off") { return nil }
        return loadCombo(key) ?? fallback
    }

    /// Users who never changed a shortcut get the current defaults; customised shortcuts are kept.
    private static func migrateHotKeys(_ d: UserDefaults) {
        let versionKey = "hotKeyDefaultsVersion"
        let version = d.integer(forKey: versionKey)
        guard version < 3 else { return }
        var pairs: [(String, HotKeyCombo)] = [("editHotKey", HotKeyCombo.legacyEdit2)]
        if version < 2 {
            pairs += [
                ("panelHotKey", HotKeyCombo.legacyPanel),
                ("ocrHotKey", HotKeyCombo.legacyOCR),
                ("editHotKey", HotKeyCombo.legacyEdit),
            ]
        }
        for pair in pairs {
            if let stored = loadCombo(pair.0), stored == pair.1 {
                d.removeObject(forKey: pair.0)
            }
        }
        d.set(3, forKey: versionKey)
    }

    private static func loadCombo(_ key: String) -> HotKeyCombo? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotKeyCombo.self, from: data)
    }

    /// Where macOS saves screenshots (`defaults read com.apple.screencapture location`), else ~/Desktop.
    static func systemScreenshotFolder() -> String {
        if let loc = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !loc.isEmpty {
            return (loc as NSString).expandingTildeInPath
        }
        return (NSHomeDirectory() as NSString).appendingPathComponent("Desktop")
    }
}
