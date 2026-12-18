import XCTest
@testable import ClipPaw

final class UpdateLogicTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(UpdateLogic.normalize("v1.1.0"), "1.1.0")
        XCTAssertEqual(UpdateLogic.normalize(" V2.0 "), "2.0")
        XCTAssertEqual(UpdateLogic.normalize("1.0.0"), "1.0.0")
    }

    func testCompareNumeric() {
        XCTAssertEqual(UpdateLogic.compare("1.10.0", "1.9.3"), .orderedDescending)
        XCTAssertEqual(UpdateLogic.compare("1.1", "1.1.0"), .orderedSame)
        XCTAssertEqual(UpdateLogic.compare("v1.0.0", "1.0.1"), .orderedAscending)
        XCTAssertEqual(UpdateLogic.compare("2.0.0-beta.1", "2.0.0"), .orderedSame)
        XCTAssertTrue(UpdateLogic.isNewer("v1.1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateLogic.isNewer("v1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateLogic.isNewer("0.9.9", than: "1.0.0"))
    }

    func testParseChecksums() {
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "B", count: 64)
        let text = "\(a)  ClipPaw-1.1.0.dmg\n\(b) *ClipPaw-1.1.0-mac.zip\nnot a checksum line\n"
        let sums = UpdateLogic.parseChecksums(text)
        XCTAssertEqual(sums["ClipPaw-1.1.0.dmg"], a)
        XCTAssertEqual(sums["ClipPaw-1.1.0-mac.zip"], b.lowercased())
        XCTAssertEqual(sums.count, 2)
    }

    func testZipAssetSelection() {
        let u = URL(string: "https://example.com/x")!
        let assets = [
            ReleaseAsset(name: "ClipPaw-1.1.0.dmg", downloadURL: u, size: nil),
            ReleaseAsset(name: "ClipPaw-1.1.0-mac.zip", downloadURL: u, size: nil),
            ReleaseAsset(name: "SHA256SUMS.txt", downloadURL: u, size: nil),
        ]
        XCTAssertEqual(UpdateLogic.zipAsset(in: assets, version: "1.1.0")?.name, "ClipPaw-1.1.0-mac.zip")
        XCTAssertEqual(UpdateLogic.zipAsset(in: assets, version: "9.9.9")?.name, "ClipPaw-1.1.0-mac.zip")
        XCTAssertNil(UpdateLogic.zipAsset(in: [assets[0]], version: "1.1.0"))
    }

    func testDecodeRelease() throws {
        let json = """
        {"tag_name":"v1.1.0","name":"ClipPaw 1.1.0","body":"notes","html_url":"https://github.com/toyotakah/clippaw/releases/tag/v1.1.0",
         "assets":[{"name":"ClipPaw-1.1.0-mac.zip","browser_download_url":"https://github.com/a/b.zip","size":123}]}
        """
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(json.utf8))
        XCTAssertEqual(r.tagName, "v1.1.0")
        XCTAssertEqual(r.assets.first?.size, 123)
    }

    func testTruncatedNotes() {
        XCTAssertEqual(UpdateLogic.truncatedNotes("abc", limit: 10), "abc")
        XCTAssertEqual(UpdateLogic.truncatedNotes(String(repeating: "x", count: 20), limit: 5), "xxxxx…")
        XCTAssertFalse(UpdateLogic.truncatedNotes(nil).isEmpty)
    }
}
