// Generates an original ClipPaw app icon (.iconset PNGs) using AppKit drawing.
// Usage: swift Tools/make-icon.swift <output.iconset>
// Then:  iconutil -c icns <output.iconset> -o AppIcon.icns
import AppKit

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <out.iconset>\n".utf8))
    exit(1)
}
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func drawIcon(size px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: px, height: px)
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let s = CGFloat(px)

    // Background: rounded square (macOS icon grid ~ 82% of canvas) with a teal → indigo gradient.
    let inset = s * 0.09
    let bgRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bg = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.19, yRadius: s * 0.19)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(calibratedRed: 0.10, green: 0.62, blue: 0.66, alpha: 1).setFill()
    bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    if let gradient = NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.74, blue: 0.72, alpha: 1),
                                 ending: NSColor(calibratedRed: 0.27, green: 0.30, blue: 0.78, alpha: 1)) {
        gradient.draw(in: bg, angle: -60)
    }

    // Clipboard board.
    let boardW = s * 0.46, boardH = s * 0.56
    let board = NSRect(x: (s - boardW) / 2, y: s * 0.19, width: boardW, height: boardH)
    let boardPath = NSBezierPath(roundedRect: board, xRadius: s * 0.05, yRadius: s * 0.05)
    NSColor.white.withAlphaComponent(0.96).setFill()
    boardPath.fill()

    // Clip at the top.
    let clipW = s * 0.22, clipH = s * 0.085
    let clip = NSRect(x: (s - clipW) / 2, y: board.maxY - clipH * 0.55, width: clipW, height: clipH)
    let clipPath = NSBezierPath(roundedRect: clip, xRadius: clipH * 0.35, yRadius: clipH * 0.35)
    NSColor(calibratedRed: 0.17, green: 0.20, blue: 0.33, alpha: 1).setFill()
    clipPath.fill()

    // Paw print on the board.
    let pawColor = NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.25, alpha: 1)
    pawColor.setFill()
    let cx = s / 2, cy = board.minY + boardH * 0.40
    let pad = NSBezierPath(ovalIn: NSRect(x: cx - s * 0.105, y: cy - s * 0.085, width: s * 0.21, height: s * 0.165))
    pad.fill()
    let toeW = s * 0.068, toeH = s * 0.085
    let toes: [(CGFloat, CGFloat)] = [(-0.125, 0.085), (-0.045, 0.145), (0.045, 0.145), (0.125, 0.085)]
    for (dx, dy) in toes {
        let r = NSRect(x: cx + s * dx - toeW / 2, y: cy + s * dy - toeH / 2 + s * 0.02, width: toeW, height: toeH)
        NSBezierPath(ovalIn: r).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

var failed = false
for (name, px) in entries {
    if let data = drawIcon(size: px) {
        do { try data.write(to: outDir.appendingPathComponent(name)) } catch { failed = true }
    } else {
        failed = true
    }
}
exit(failed ? 1 : 0)
