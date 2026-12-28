import XCTest
@testable import ClipPaw

final class OCRLanguagesTests: XCTestCase {
    func testJapanesePreferred() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["ja-JP", "en-US"]), ["ja-JP", "en-US"])
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["ja"]), ["ja-JP", "en-US"])
    }

    func testKoreanPreferred() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["ko-KR"]), ["ko-KR", "ja-JP", "en-US"])
    }

    func testChineseTaiwanUsesTraditional() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["zh-TW"]), ["zh-Hant", "ja-JP", "en-US"])
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh-HK"), "zh-Hant")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh_MO"), "zh-Hant")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh-Hant-TW"), "zh-Hant")
    }

    func testChineseMainlandUsesSimplified() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["zh-CN"]), ["zh-Hans", "ja-JP", "en-US"])
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh"), "zh-Hans")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh-Hans-CN"), "zh-Hans")
        // An explicit script wins over the region.
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "zh-Hans-HK"), "zh-Hans")
    }

    func testOtherMappings() {
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "de-AT"), "de-DE")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "fr-CA"), "fr-FR")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "en-GB"), "en-US")
        XCTAssertEqual(OCRLanguages.recognitionLanguage(for: "ja-JP@calendar=japanese"), "ja-JP")
    }

    func testUnknownLanguagesOnly() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["ru-RU", "xx", ""]), ["ja-JP", "en-US"])
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: []), ["ja-JP", "en-US"])
        XCTAssertNil(OCRLanguages.recognitionLanguage(for: "es-ES"))
    }

    func testNoDuplicates() {
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["en-GB", "en-US", "ja", "ja-JP"]),
                       ["en-US", "ja-JP"])
        XCTAssertEqual(OCRLanguages.recognitionLanguages(preferred: ["zh-TW", "zh-Hant-HK"]),
                       ["zh-Hant", "ja-JP", "en-US"])
    }

    func testLimit() {
        let result = OCRLanguages.recognitionLanguages(preferred: ["ko", "de", "fr", "zh-Hans", "zh-Hant", "en"])
        XCTAssertEqual(result, ["ko-KR", "de-DE", "fr-FR", "zh-Hans", "zh-Hant"])
        XCTAssertEqual(result.count, OCRLanguages.maxCount)
    }
}

final class DeleteShortcutTests: XCTestCase {
    private func deletes(_ s: DeleteShortcut, cmd: Bool = false, opt: Bool = false, ctrl: Bool = false,
                         empty: Bool) -> Bool {
        s.deletes(command: cmd, option: opt, control: ctrl, queryIsEmpty: empty)
    }

    func testCommandDeleteKeepsOriginalRule() {
        // ⌘⌫ always; any ⌫ while the search field is empty.
        XCTAssertTrue(deletes(.commandDelete, cmd: true, empty: false))
        XCTAssertTrue(deletes(.commandDelete, cmd: true, empty: true))
        XCTAssertTrue(deletes(.commandDelete, empty: true))
        XCTAssertFalse(deletes(.commandDelete, empty: false))
        XCTAssertFalse(deletes(.commandDelete, opt: true, empty: false))
        XCTAssertFalse(deletes(.commandDelete, ctrl: true, empty: false))
        XCTAssertTrue(deletes(.commandDelete, opt: true, empty: true))
    }

    func testControlDelete() {
        XCTAssertTrue(deletes(.controlDelete, ctrl: true, empty: false))
        XCTAssertTrue(deletes(.controlDelete, ctrl: true, empty: true))
        XCTAssertTrue(deletes(.controlDelete, empty: true))
        XCTAssertFalse(deletes(.controlDelete, empty: false))
        // ⌘⌫ / ⌥⌫ go to the search field instead.
        XCTAssertFalse(deletes(.controlDelete, cmd: true, empty: false))
        XCTAssertFalse(deletes(.controlDelete, cmd: true, empty: true))
        XCTAssertFalse(deletes(.controlDelete, opt: true, empty: true))
    }

    func testOptionDelete() {
        XCTAssertTrue(deletes(.optionDelete, opt: true, empty: false))
        XCTAssertTrue(deletes(.optionDelete, empty: true))
        XCTAssertFalse(deletes(.optionDelete, empty: false))
        XCTAssertFalse(deletes(.optionDelete, cmd: true, empty: false))
        XCTAssertFalse(deletes(.optionDelete, ctrl: true, empty: true))
    }

    func testRawValuesAreStable() {
        // Persisted in UserDefaults.
        XCTAssertEqual(DeleteShortcut(rawValue: "commandDelete"), .commandDelete)
        XCTAssertEqual(DeleteShortcut(rawValue: "controlDelete"), .controlDelete)
        XCTAssertEqual(DeleteShortcut(rawValue: "optionDelete"), .optionDelete)
    }
}
