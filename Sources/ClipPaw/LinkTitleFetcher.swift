import Foundation

/// Title + favicon location of a fetched page.
struct LinkMetadata {
    var title: String?
    /// Icon declared by the page, else `/favicon.ico` of the final host. nil if the host was unreachable.
    var iconURL: URL?
}

/// Fetches `<title>` and the favicon location for copied links (background, best effort).
enum LinkTitleFetcher {
    static let maxBytes = 512 * 1024
    static let maxIconBytes = 256 * 1024
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko)"

    /// Only plain public http(s) URLs are fetched: no query string (it
    /// may carry a one-time token that a GET would consume), no
    /// credentials, and no private/local destinations (SSRF guard for
    /// copied links).
    static func isFetchable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        if let query = url.query, !query.isEmpty { return false }
        if url.user != nil || url.password != nil { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return !isPrivateHost(host)
    }

    static func isPrivateHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        // IPv6 literals (URL.host strips the brackets).
        if host.contains(":") {
            return host == "::1" || host == "::"
                || host.hasPrefix("fe8") || host.hasPrefix("fe9")
                || host.hasPrefix("fea") || host.hasPrefix("feb")
                || host.hasPrefix("fc") || host.hasPrefix("fd")
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
              let a = Int(parts[0]), let b = Int(parts[1]),
              (0...255).contains(a), (0...255).contains(b),
              parts.allSatisfy({ (Int($0) ?? 256) <= 255 }) else {
            // A single numeric label ("2130706433") or hex form can also
            // encode an IPv4 address; refuse anything that is not a
            // plain dotted hostname.
            return !host.contains(".") && host.allSatisfy { $0.isNumber || $0 == "x" || ("a"..."f").contains($0) }
        }
        switch a {
        case 0, 10, 127: return true
        case 172: return (16...31).contains(b)
        case 192: return b == 168
        case 169: return b == 254
        default: return false
        }
    }

    /// Session whose redirects are re-checked against `isFetchable`, so a
    /// public URL cannot bounce the fetch onto a private address.
    private static let session: URLSession = {
        URLSession(configuration: .default, delegate: RedirectGuard.shared, delegateQueue: nil)
    }()

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        static let shared = RedirectGuard()
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            if let url = request.url, LinkTitleFetcher.isFetchable(url) {
                completionHandler(request)
            } else {
                completionHandler(nil)
            }
        }
    }

    /// `completion` runs on a background queue.
    static func fetch(_ url: URL, completion: @escaping (LinkMetadata) -> Void) {
        guard isFetchable(url) else { completion(LinkMetadata()); return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: req) { data, response, _ in
            guard let data, let response else { completion(LinkMetadata()); return }
            let finalURL = response.url ?? url
            let fallbackIcon = defaultIconURL(for: finalURL)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                completion(LinkMetadata(title: nil, iconURL: fallbackIcon)); return
            }
            if let mime = response.mimeType?.lowercased(), !mime.contains("html") {
                completion(LinkMetadata(title: nil, iconURL: fallbackIcon)); return
            }
            let slice = data.prefix(maxBytes)
            let html = decode(Data(slice), encodingName: response.textEncodingName)
            var icon = fallbackIcon
            if let href = parseIconHref(html), let resolved = URL(string: href, relativeTo: finalURL)?.absoluteURL,
               isFetchable(resolved) {
                icon = resolved
            }
            completion(LinkMetadata(title: parseTitle(html), iconURL: icon))
        }
        task.resume()
    }

    static func defaultIconURL(for pageURL: URL) -> URL? {
        guard let scheme = pageURL.scheme, let host = pageURL.host, !host.isEmpty else { return nil }
        var c = URLComponents()
        c.scheme = scheme
        c.host = host
        c.port = pageURL.port
        c.path = "/favicon.ico"
        return c.url
    }

    /// Downloads icon bytes (≤ maxIconBytes). `completion` runs on a background queue.
    static func fetchIcon(_ url: URL, completion: @escaping (Data?) -> Void) {
        guard isFetchable(url) else { completion(nil); return }
        var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 8)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: req) { data, response, _ in
            guard let data, !data.isEmpty, data.count <= maxIconBytes else { completion(nil); return }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 { completion(nil); return }
            if let mime = response?.mimeType?.lowercased(), mime.contains("html") || mime.contains("svg") {
                completion(nil); return
            }
            completion(data)
        }
        task.resume()
    }

    /// `href` of the best `<link rel="…icon…">` (plain icon preferred over apple-touch-icon; SVG skipped).
    static func parseIconHref(_ html: String) -> String? {
        guard let linkRE = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        var touch: String?
        for m in linkRE.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attribute("href", in: tag), !href.isEmpty else { continue }
            let lowerHref = href.lowercased()
            if lowerHref.hasSuffix(".svg") || lowerHref.hasPrefix("data:") { continue }
            if (attribute("type", in: tag) ?? "").lowercased().contains("svg") { continue }
            if rel.contains("apple-touch") || rel.contains("mask") {
                if touch == nil, !rel.contains("mask") { touch = href }
                continue
            }
            return decodeEntities(href)
        }
        return touch.map { decodeEntities($0) }
    }

    /// Value of `name="…"` / `name='…'` inside a tag.
    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b" + name + "\\s*=\\s*(\"([^\"]*)\"|'([^']*)')"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = tag as NSString
        guard let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for group in [2, 3] {
            let r = m.range(at: group)
            if r.location != NSNotFound { return ns.substring(with: r).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    static func decode(_ data: Data, encodingName: String?) -> String {
        if let name = encodingName {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if enc != .utf8, let s = String(data: data, encoding: enc) { return s }
            }
        }
        // Sniff <meta charset> for common Japanese legacy encodings.
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        if head.contains("shift_jis") || head.contains("shift-jis") || head.contains("sjis") || head.contains("windows-31j") {
            if let s = String(data: data, encoding: .shiftJIS) { return s }
        }
        if head.contains("euc-jp"), let s = String(data: data, encoding: .japaneseEUC) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    /// Extracts `<title>` (or og:title as fallback) and decodes basic entities.
    static func parseTitle(_ html: String) -> String? {
        var raw: String?
        if let r = html.range(of: "<title[^>]*>([\\s\\S]*?)</title>", options: [.regularExpression, .caseInsensitive]) {
            let tag = String(html[r])
            if let gt = tag.firstIndex(of: ">"), let end = tag.range(of: "</", options: .backwards) {
                raw = String(tag[tag.index(after: gt)..<end.lowerBound])
            }
        }
        if raw == nil || raw?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true,
           let r = html.range(of: "<meta[^>]+property=[\"']og:title[\"'][^>]*>", options: [.regularExpression, .caseInsensitive]) {
            let tag = String(html[r])
            if let c = tag.range(of: "content=[\"']([^\"']*)[\"']", options: [.regularExpression, .caseInsensitive]) {
                var v = String(tag[c]).dropFirst("content=".count)
                v = v.dropFirst().dropLast()
                raw = String(v)
            }
        }
        guard let found = raw else { return nil }
        let collapsed = decodeEntities(found)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? nil : String(collapsed.prefix(300))
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "#39": "'"]
        while i < s.endIndex {
            let ch = s[i]
            if ch == "&", let semi = s[i...].firstIndex(of: ";"), s.distance(from: i, to: semi) <= 10 {
                let entity = String(s[s.index(after: i)..<semi])
                var replacement: String?
                if let n = named[entity.lowercased()] {
                    replacement = n
                } else if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    if let v = UInt32(entity.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
                } else if entity.hasPrefix("#") {
                    if let v = UInt32(entity.dropFirst()), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
                }
                if let replacement {
                    out += replacement
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(ch)
            i = s.index(after: i)
        }
        return out
    }
}
