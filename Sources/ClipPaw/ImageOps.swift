import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// CoreGraphics image operations. Rects/points are in image pixel coordinates
/// with a TOP-LEFT origin (as the user sees the image).
enum ImageOps {
    static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Converts a top-left rect into CoreGraphics bottom-left space.
    static func flip(_ r: CGRect, height: Int) -> CGRect {
        CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height)
    }

    static func clampRect(_ r: CGRect, to img: CGImage) -> CGRect {
        r.standardized.integral.intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
    }

    static func crop(_ img: CGImage, rect: CGRect) -> CGImage? {
        let r = clampRect(rect, to: img)
        guard r.width >= 1, r.height >= 1 else { return nil }
        return img.cropping(to: r) // CGImage cropping uses top-left pixel coordinates
    }

    static func highlight(_ img: CGImage, rect: CGRect, color: CGColor) -> CGImage? {
        let r = clampRect(rect, to: img)
        guard r.width >= 1, r.height >= 1, let ctx = context(width: img.width, height: img.height) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.setFillColor(color)
        ctx.setBlendMode(.multiply)
        ctx.fill(flip(r, height: img.height))
        return ctx.makeImage()
    }

    static func pixelate(_ img: CGImage, rect: CGRect) -> CGImage? {
        let r = clampRect(rect, to: img)
        guard r.width >= 2, r.height >= 2 else { return nil }
        let ci = CIImage(cgImage: img)
        let target = flip(r, height: img.height)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        let scale = max(6, min(r.width, r.height) / 10)
        filter.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: target.minX, y: target.minY), forKey: kCIInputCenterKey)
        guard let pix = filter.outputImage?.cropped(to: target) else { return nil }
        let composed = pix.composited(over: ci)
        let ctx = CIContext(options: nil)
        return ctx.createCGImage(composed, from: ci.extent)
    }

    /// Freehand pen stroke through `points` (top-left image coordinates).
    static func drawStroke(_ img: CGImage, points: [CGPoint], color: CGColor, lineWidth: CGFloat) -> CGImage? {
        guard let first = points.first, let ctx = context(width: img.width, height: img.height) else { return nil }
        let h = CGFloat(img.height)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.setStrokeColor(color)
        ctx.setLineWidth(max(1, lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: first.x, y: h - first.y))
        if points.count == 1 {
            ctx.addLine(to: CGPoint(x: first.x + 0.01, y: h - first.y)) // a dot
        } else {
            for p in points.dropFirst() {
                ctx.addLine(to: CGPoint(x: p.x, y: h - p.y))
            }
        }
        ctx.strokePath()
        return ctx.makeImage()
    }

    static func drawText(_ img: CGImage, text: String, at point: CGPoint, fontSize: CGFloat, color: NSColor) -> CGImage? {
        guard !text.isEmpty, let ctx = context(width: img.width, height: img.height) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = max(1, fontSize / 10)
        shadow.shadowOffset = NSSize(width: 0, height: -max(1, fontSize / 20))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: color,
            .shadow: shadow,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        str.draw(at: NSPoint(x: point.x, y: CGFloat(img.height) - point.y - size.height))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Numbered marker: a filled circle of `color` with a white number,
    /// centered on `center` (top-left image coordinates). 1–3 digits are
    /// scaled to fit inside the circle.
    static func drawNumberMarker(_ img: CGImage, center: CGPoint, number: Int, diameter: CGFloat, color: CGColor) -> CGImage? {
        guard diameter >= 4, let ctx = context(width: img.width, height: img.height) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let c = CGPoint(x: center.x, y: CGFloat(img.height) - center.y)
        let r = diameter / 2
        let circle = CGRect(x: c.x - r, y: c.y - r, width: diameter, height: diameter)

        // Disc with a soft shadow, then a thin white rim for contrast on any background.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -max(1, diameter / 30)),
                      blur: max(1, diameter / 12),
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.setFillColor(color)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        let rim = max(1, diameter * 0.06)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(rim)
        ctx.strokeEllipse(in: circle.insetBy(dx: rim / 2, dy: rim / 2))

        // Number: start from a size per digit count, then shrink to the inner width.
        let label = String(number)
        let factor: CGFloat = label.count <= 1 ? 0.6 : (label.count == 2 ? 0.5 : 0.4)
        var font = NSFont.monospacedDigitSystemFont(ofSize: diameter * factor, weight: .bold)
        func attributed(_ f: NSFont) -> NSAttributedString {
            NSAttributedString(string: label, attributes: [.font: f, .foregroundColor: NSColor.white])
        }
        var str = attributed(font)
        let maxWidth = diameter * 0.72
        let measured = str.size().width
        if measured > maxWidth, measured > 0 {
            font = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize * maxWidth / measured, weight: .bold)
            str = attributed(font)
        }
        let width = str.size().width
        // Center the digits (baseline to cap height) on the circle's center.
        let baseline = c.y - font.capHeight / 2
        let gc = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        str.draw(at: NSPoint(x: c.x - width / 2, y: baseline + font.descender))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// True if the file's extension denotes an image type (PNG, JPEG, HEIC…).
    static func isImageFile(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// Full-size image from a file with its EXIF orientation applied.
    static func loadOriented(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let size = pixelSize(of: src) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Downscaled preview of an image file (orientation applied).
    static func thumbnail(of url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Pixel size of an image file as displayed (width/height swapped for
    /// rotated EXIF orientations).
    static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return pixelSize(of: src)
    }

    private static func pixelSize(of src: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0 else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation) ? (h, w) : (w, h)
    }

    static func resize(_ img: CGImage, width: Int) -> CGImage? {
        guard width > 0, img.width > 0 else { return nil }
        let height = max(1, Int((Double(img.height) * Double(width) / Double(img.width)).rounded()))
        guard let ctx = context(width: width, height: height) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    static func rotate90(_ img: CGImage, clockwise: Bool) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = context(width: h, height: w) else { return nil }
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(w))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(h), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Draws onto white (for JPEG, which has no alpha).
    static func flattened(_ img: CGImage) -> CGImage? {
        guard let ctx = context(width: img.width, height: img.height) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func encode(_ img: CGImage, type: UTType, quality: Double = 0.9) -> Data? {
        let source = (type == .jpeg) ? (flattened(img) ?? img) : img
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if type != .png { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, source, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static var writableTypeIDs: Set<String> {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return Set(ids)
    }

    static var canWriteWebP: Bool { writableTypeIDs.contains(UTType.webP.identifier) }
}
