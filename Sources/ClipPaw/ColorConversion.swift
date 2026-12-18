import Foundation

/// sRGB color with components in 0...1.
struct RGBColor: Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = RGBColor.clamp(r)
        self.g = RGBColor.clamp(g)
        self.b = RGBColor.clamp(b)
        self.a = RGBColor.clamp(a)
    }

    init(r255: Int, g255: Int, b255: Int, a: Double = 1) {
        self.init(r: Double(r255) / 255, g: Double(g255) / 255, b: Double(b255) / 255, a: a)
    }

    static func clamp(_ v: Double) -> Double {
        if v.isNaN { return 0 }
        return min(1, max(0, v))
    }

    var r255: Int { Int((r * 255).rounded()) }
    var g255: Int { Int((g * 255).rounded()) }
    var b255: Int { Int((b * 255).rounded()) }
}

struct HSL: Equatable {
    /// Hue in degrees 0..<360, saturation and lightness 0...1.
    var h: Double
    var s: Double
    var l: Double
}

struct OKLCH: Equatable {
    /// Lightness 0...1, chroma (~0...0.4), hue degrees 0..<360.
    var l: Double
    var c: Double
    var h: Double
}

enum ColorParser {
    private static let hexDigits = Set("0123456789abcdefABCDEF")

    /// Strict detection used by the clipboard monitor: `#RGB`, `#RGBA`,
    /// `#RRGGBB` or `#RRGGBBAA` (leading `#` required to avoid catching numbers).
    static func isHexColorText(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("#") else { return false }
        let body = t.dropFirst()
        guard [3, 4, 6, 8].contains(body.count) else { return false }
        return body.allSatisfy { hexDigits.contains($0) }
    }

    /// Parses hex with or without `#`.
    static func parseHex(_ s: String) -> RGBColor? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") { t.removeFirst() }
        guard [3, 4, 6, 8].contains(t.count), t.allSatisfy({ hexDigits.contains($0) }) else { return nil }
        if t.count == 3 || t.count == 4 {
            t = t.map { "\($0)\($0)" }.joined()
        }
        guard let value = UInt64(t, radix: 16) else { return nil }
        if t.count == 6 {
            return RGBColor(r255: Int((value >> 16) & 0xFF), g255: Int((value >> 8) & 0xFF), b255: Int(value & 0xFF))
        }
        return RGBColor(r255: Int((value >> 24) & 0xFF), g255: Int((value >> 16) & 0xFF),
                        b255: Int((value >> 8) & 0xFF), a: Double(value & 0xFF) / 255)
    }

    /// Accepts hex, `rgb()/rgba()` and `hsl()/hsla()` (comma or space separated, `/ alpha`).
    static func parse(_ input: String) -> RGBColor? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return nil }
        if s.hasPrefix("rgb") {
            guard let args = arguments(of: s), args.count >= 3 else { return nil }
            func channel(_ a: String) -> Double? {
                if a.hasSuffix("%") { return Double(a.dropLast()).map { $0 / 100 } }
                return Double(a).map { $0 / 255 }
            }
            guard let r = channel(args[0]), let g = channel(args[1]), let b = channel(args[2]) else { return nil }
            let alpha = args.count >= 4 ? alphaValue(args[3]) : 1
            return RGBColor(r: r, g: g, b: b, a: alpha ?? 1)
        }
        if s.hasPrefix("hsl") {
            guard let args = arguments(of: s), args.count >= 3 else { return nil }
            var hs = args[0]
            if hs.hasSuffix("deg") { hs = String(hs.dropLast(3)) }
            guard let h = Double(hs),
                  let sat = Double(args[1].replacingOccurrences(of: "%", with: "")),
                  let lig = Double(args[2].replacingOccurrences(of: "%", with: "")) else { return nil }
            let alpha = args.count >= 4 ? alphaValue(args[3]) : 1
            var c = ColorConvert.fromHSL(HSL(h: h, s: sat / 100, l: lig / 100))
            c.a = RGBColor.clamp(alpha ?? 1)
            return c
        }
        return parseHex(s)
    }

    private static func alphaValue(_ a: String) -> Double? {
        if a.hasSuffix("%") { return Double(a.dropLast()).map { $0 / 100 } }
        return Double(a)
    }

    /// Extracts the argument list inside parentheses, splitting on commas, spaces and `/`.
    private static func arguments(of s: String) -> [String]? {
        guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), open < close else { return nil }
        let inner = s[s.index(after: open)..<close]
        let parts = inner
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .split(separator: " ")
            .map { String($0) }
            .filter { !$0.isEmpty }
        return parts
    }
}

enum ColorConvert {
    static func toHSL(_ c: RGBColor) -> HSL {
        let maxV = max(c.r, c.g, c.b)
        let minV = min(c.r, c.g, c.b)
        let l = (maxV + minV) / 2
        let d = maxV - minV
        if d < 1e-9 { return HSL(h: 0, s: 0, l: l) }
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == c.r {
            h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0)
        } else if maxV == c.g {
            h = (c.b - c.r) / d + 2
        } else {
            h = (c.r - c.g) / d + 4
        }
        h *= 60
        return HSL(h: normalizeHue(h), s: s, l: l)
    }

    static func fromHSL(_ hsl: HSL) -> RGBColor {
        let h = normalizeHue(hsl.h) / 360
        let s = RGBColor.clamp(hsl.s)
        let l = RGBColor.clamp(hsl.l)
        if s == 0 { return RGBColor(r: l, g: l, b: l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func hue2rgb(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 1.0 / 2 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return RGBColor(r: hue2rgb(h + 1.0 / 3), g: hue2rgb(h), b: hue2rgb(h - 1.0 / 3))
    }

    static func srgbToLinear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// sRGB → OKLab → OKLCH (Björn Ottosson's reference matrices).
    static func toOKLCH(_ c: RGBColor) -> OKLCH {
        let r = srgbToLinear(c.r), g = srgbToLinear(c.g), b = srgbToLinear(c.b)
        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
        let l_ = cbrt(l), m_ = cbrt(m), s_ = cbrt(s)
        let L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
        let A = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
        let B = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        let C = (A * A + B * B).squareRoot()
        var H = atan2(B, A) * 180 / .pi
        if C < 1e-4 { H = 0 }
        return OKLCH(l: L, c: C, h: normalizeHue(H))
    }

    static func normalizeHue(_ h: Double) -> Double {
        if h.isNaN || h.isInfinite { return 0 }
        var v = h.truncatingRemainder(dividingBy: 360)
        if v < 0 { v += 360 }
        return v
    }

    // MARK: Formatting

    static func hexString(_ c: RGBColor) -> String {
        var s = String(format: "#%02X%02X%02X", c.r255, c.g255, c.b255)
        if c.a < 0.999 { s += String(format: "%02X", Int((c.a * 255).rounded())) }
        return s
    }

    static func rgbString(_ c: RGBColor) -> String {
        if c.a < 0.999 {
            return "rgba(\(c.r255), \(c.g255), \(c.b255), \(format(c.a, 2)))"
        }
        return "rgb(\(c.r255), \(c.g255), \(c.b255))"
    }

    static func hslString(_ c: RGBColor) -> String {
        let hsl = toHSL(c)
        let h = Int(hsl.h.rounded()) % 360
        let s = Int((hsl.s * 100).rounded())
        let l = Int((hsl.l * 100).rounded())
        if c.a < 0.999 {
            return "hsla(\(h), \(s)%, \(l)%, \(format(c.a, 2)))"
        }
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    static func oklchString(_ c: RGBColor) -> String {
        let o = toOKLCH(c)
        var s = "oklch(\(format(o.l * 100, 1))% \(format(o.c, 3)) \(format(o.h, 1))"
        if c.a < 0.999 { s += " / \(format(c.a, 2))" }
        return s + ")"
    }

    static func format(_ v: Double, _ digits: Int) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if s == "-0" { s = "0" }
        return s
    }
}
