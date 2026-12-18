import XCTest
@testable import ClipPaw

final class ColorConversionTests: XCTestCase {
    func testHexDetection() {
        XCTAssertTrue(ColorParser.isHexColorText("#fff"))
        XCTAssertTrue(ColorParser.isHexColorText("#FF8800"))
        XCTAssertTrue(ColorParser.isHexColorText("  #ff880080\n"))
        XCTAssertFalse(ColorParser.isHexColorText("ff8800"))   // '#' required for detection
        XCTAssertTrue(ColorParser.isHexColorText("#ff88"))     // #RGBA
        XCTAssertFalse(ColorParser.isHexColorText("#12345"))
        XCTAssertFalse(ColorParser.isHexColorText("#ggg"))
        XCTAssertFalse(ColorParser.isHexColorText("#ffffff text"))
    }

    func testParseHex() throws {
        let c = try XCTUnwrap(ColorParser.parse("#FF8000"))
        XCTAssertEqual(c.r255, 255)
        XCTAssertEqual(c.g255, 128)
        XCTAssertEqual(c.b255, 0)
        XCTAssertEqual(c.a, 1, accuracy: 0.0001)

        let short = try XCTUnwrap(ColorParser.parse("#0f0"))
        XCTAssertEqual(short.g255, 255)
        XCTAssertEqual(short.r255, 0)

        let alpha = try XCTUnwrap(ColorParser.parse("#00000080"))
        XCTAssertEqual(alpha.a, 128.0 / 255.0, accuracy: 0.001)
    }

    func testParseRGBAndHSL() throws {
        let rgb = try XCTUnwrap(ColorParser.parse("rgb(10, 20, 30)"))
        XCTAssertEqual(rgb.r255, 10)
        XCTAssertEqual(rgb.g255, 20)
        XCTAssertEqual(rgb.b255, 30)

        let rgba = try XCTUnwrap(ColorParser.parse("rgba(255 0 0 / 50%)"))
        XCTAssertEqual(rgba.r255, 255)
        XCTAssertEqual(rgba.a, 0.5, accuracy: 0.001)

        let hsl = try XCTUnwrap(ColorParser.parse("hsl(120, 100%, 50%)"))
        XCTAssertEqual(hsl.r255, 0)
        XCTAssertEqual(hsl.g255, 255)
        XCTAssertEqual(hsl.b255, 0)

        XCTAssertNil(ColorParser.parse("not a color"))
    }

    func testHSLRoundTrip() {
        let samples = ["#336699", "#FF0000", "#00FF00", "#123456", "#FFFFFF", "#000000", "#C0FFEE"]
        for hex in samples {
            guard let c = ColorParser.parseHex(hex) else { return XCTFail(hex) }
            let back = ColorConvert.fromHSL(ColorConvert.toHSL(c))
            XCTAssertEqual(back.r255, c.r255, hex)
            XCTAssertEqual(back.g255, c.g255, hex)
            XCTAssertEqual(back.b255, c.b255, hex)
        }
    }

    func testHSLValues() {
        let red = RGBColor(r: 1, g: 0, b: 0)
        let hsl = ColorConvert.toHSL(red)
        XCTAssertEqual(hsl.h, 0, accuracy: 0.01)
        XCTAssertEqual(hsl.s, 1, accuracy: 0.001)
        XCTAssertEqual(hsl.l, 0.5, accuracy: 0.001)
        XCTAssertEqual(ColorConvert.hslString(red), "hsl(0, 100%, 50%)")
    }

    func testOKLCHReferenceValues() {
        // Reference values from the OKLab specification / CSS Color 4.
        let red = ColorConvert.toOKLCH(RGBColor(r: 1, g: 0, b: 0))
        XCTAssertEqual(red.l, 0.6280, accuracy: 0.001)
        XCTAssertEqual(red.c, 0.2577, accuracy: 0.001)
        XCTAssertEqual(red.h, 29.23, accuracy: 0.1)

        let white = ColorConvert.toOKLCH(RGBColor(r: 1, g: 1, b: 1))
        XCTAssertEqual(white.l, 1.0, accuracy: 0.001)
        XCTAssertEqual(white.c, 0, accuracy: 0.001)

        let blue = ColorConvert.toOKLCH(RGBColor(r: 0, g: 0, b: 1))
        XCTAssertEqual(blue.l, 0.4520, accuracy: 0.001)
        XCTAssertEqual(blue.c, 0.3132, accuracy: 0.001)
        XCTAssertEqual(blue.h, 264.05, accuracy: 0.1)
    }

    func testFormatting() {
        let c = RGBColor(r255: 255, g255: 128, b255: 0)
        XCTAssertEqual(ColorConvert.hexString(c), "#FF8000")
        XCTAssertEqual(ColorConvert.rgbString(c), "rgb(255, 128, 0)")
        XCTAssertTrue(ColorConvert.oklchString(c).hasPrefix("oklch("))
        let translucent = RGBColor(r255: 0, g255: 0, b255: 0, a: 0.5)
        XCTAssertEqual(ColorConvert.rgbString(translucent), "rgba(0, 0, 0, 0.5)")
        XCTAssertEqual(ColorConvert.hexString(translucent), "#00000080")
    }
}
