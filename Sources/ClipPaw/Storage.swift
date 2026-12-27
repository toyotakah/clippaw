import AppKit
import CryptoKit
import ImageIO

enum AppPaths {
    static let support: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("ClipPaw", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        return dir
    }()

    static let images: URL = {
        let dir = support.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let favicons: URL = {
        let dir = support.appendingPathComponent("favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var historyFile: URL { support.appendingPathComponent("history.enc") }
    static var snippetsFile: URL { support.appendingPathComponent("snippets.enc") }
    static var statsFile: URL { support.appendingPathComponent("stats.enc") }
    static var draftFile: URL { support.appendingPathComponent("editor-draft.enc") }
}

/// Small PNG favicons, one per host, in `favicons/`.
enum FaviconStore {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()

    static func fileName(forHost host: String) -> String {
        "fav-" + String(ContentHash.sha256Hex(Data(host.lowercased().utf8)).prefix(24)) + ".png"
    }

    static func url(for name: String) -> URL { AppPaths.favicons.appendingPathComponent(name) }

    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(for: name).path) }

    static func image(_ name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if let img = cache.object(forKey: name as NSString) { return img }
        guard let img = NSImage(contentsOf: url(for: name)) else { return nil }
        cache.setObject(img, forKey: name as NSString)
        return img
    }

    /// Decodes any ImageIO-readable icon (ICO/PNG/JPEG/GIF…), downsizes to ≤64px and saves PNG.
    static func save(iconData: Data, name: String) -> Bool {
        guard let src = CGImageSourceCreateWithData(iconData as CFData, nil) else { return false }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: url(for: name), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func removeOrphans(referenced: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: AppPaths.favicons.path) else { return }
        for f in files where !referenced.contains(f) {
            try? fm.removeItem(at: url(for: f))
        }
    }
}

/// PNG files on disk + an NSCache of thumbnails.
enum ImageStore {
    private static let thumbCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func url(for name: String) -> URL { AppPaths.images.appendingPathComponent(name) }

    /// Writes PNG data, returns the file name.
    @discardableResult
    static func save(png: Data, name: String? = nil) -> String? {
        let fileName = name ?? (UUID().uuidString + ".png")
        do {
            try png.write(to: url(for: fileName), options: .atomic)
            return fileName
        } catch {
            NSLog("ClipPaw: failed to save image: \(error)")
            return nil
        }
    }

    static func delete(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        thumbCache.removeObject(forKey: name as NSString)
        try? FileManager.default.removeItem(at: url(for: name))
    }

    static func data(_ name: String) -> Data? { try? Data(contentsOf: url(for: name)) }

    static func image(_ name: String) -> NSImage? { NSImage(contentsOf: url(for: name)) }

    static func invalidate(_ name: String) { thumbCache.removeObject(forKey: name as NSString) }

    /// Downsampled thumbnail (ImageIO, no full decode). Cached.
    static func thumbnail(_ name: String, maxPixel: Int = 120) -> NSImage? {
        let key = "\(name)#\(maxPixel)" as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }
        guard let src = CGImageSourceCreateWithURL(url(for: name) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbCache.setObject(img, forKey: key)
        return img
    }

    /// Converts arbitrary image data (TIFF/PNG/JPEG/HEIC…) to PNG + pixel size.
    static func normalizeToPNG(_ data: Data) -> (png: Data, width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, cg.width, cg.height)
    }

    /// Removes files that no item/snippet references.
    static func removeOrphans(referenced: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: AppPaths.images.path) else { return }
        for f in files where !referenced.contains(f) {
            try? fm.removeItem(at: url(for: f))
        }
    }
}

/// Encrypted JSON persistence for history and snippets. Writes happen on a
/// serial background queue.
final class Persistence {
    let key: SymmetricKey
    /// True when the storage key exists but could not be read. In that
    /// state nothing is loaded, moved aside, saved or deleted, so the
    /// encrypted data survives until the key is readable again.
    let keyUnavailable: Bool
    private let queue = DispatchQueue(label: "app.clippaw.persistence", qos: .utility)

    init() {
        switch KeyStore.loadOrCreateKey() {
        case .key(let k):
            key = k
            keyUnavailable = false
        case .unavailable:
            // Placeholder only; never used to encrypt/decrypt real data
            // because every entry point below checks `keyUnavailable`.
            key = SymmetricKey(size: .bits256)
            keyUnavailable = true
        }
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }

    func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard !keyUnavailable else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try EncryptedFile.read(from: url, key: key)
            return try Persistence.decoder().decode(T.self, from: data)
        } catch {
            // Don't lose data we can't read (e.g. key changed): move it aside.
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).enc")
            try? FileManager.default.moveItem(at: url, to: backup)
            NSLog("ClipPaw: could not decrypt \(url.lastPathComponent): \(error). Moved to \(backup.lastPathComponent)")
            return nil
        }
    }

    func save<T: Encodable>(_ value: T, to url: URL) {
        guard !keyUnavailable else { return }
        let key = self.key
        guard let data = try? Persistence.encoder().encode(value) else { return }
        queue.async {
            do {
                try EncryptedFile.write(data, to: url, key: key)
            } catch {
                NSLog("ClipPaw: save failed for \(url.lastPathComponent): \(error)")
            }
        }
    }

    /// Deletes a file after any pending writes to it.
    func remove(_ url: URL) {
        guard !keyUnavailable else { return }
        queue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Blocks until pending writes are done (used on quit).
    func flush() {
        queue.sync {}
    }
}
