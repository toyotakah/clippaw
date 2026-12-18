import XCTest
@testable import ClipPaw

final class PlaceholderTests: XCTestCase {
    func testNames() {
        let text = "Hello {{name}}, today is {{date}}. {{ name }} again, {{company}}. {{clipboard}}"
        XCTAssertEqual(Placeholders.names(in: text), ["name", "date", "company", "clipboard"])
        XCTAssertEqual(Placeholders.customNames(in: text), ["name", "company"])
    }

    func testMalformed() {
        XCTAssertEqual(Placeholders.names(in: "{{}} {{ }} {{open"), [])
        XCTAssertEqual(Placeholders.names(in: "{{{x}}}"), ["x"])
        XCTAssertFalse(Placeholders.hasPlaceholders("no tokens { here }"))
    }

    func testFill() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 3; comps.day = 9; comps.hour = 7; comps.minute = 5
        let date = Calendar(identifier: .gregorian).date(from: comps) ?? Date()
        let out = Placeholders.fill("Hi {{name}} — {{date}} {{time}} [{{clipboard}}] {{missing}}!",
                                    values: ["name": "Aki"], now: date, clipboard: "CB")
        XCTAssertEqual(out, "Hi Aki — 2026-03-09 07:05 [CB] !")
    }

    func testFillNoTokensIsIdentity() {
        XCTAssertEqual(Placeholders.fill("plain", values: [:]), "plain")
    }
}

final class TextTransformTests: XCTestCase {
    func testBasic() {
        XCTAssertEqual(TextTransform.trim.apply("  a b \n"), "a b")
        XCTAssertEqual(TextTransform.uppercase.apply("abc"), "ABC")
        XCTAssertEqual(TextTransform.lowercase.apply("ABC"), "abc")
        XCTAssertEqual(TextTransform.titleCase.apply("hello world"), "Hello World")
        XCTAssertEqual(TextTransform.collapseSpaces.apply("a   b\t\tc"), "a b c")
    }

    func testLineBreaks() {
        XCTAssertEqual(TextTransform.removeLineBreaks.apply("hello\nworld\r\nagain"), "hello world again")
        // No spaces inserted between Japanese lines.
        XCTAssertEqual(TextTransform.removeLineBreaks.apply("これは\nテストです"), "これはテストです")
    }

    func testLines() {
        XCTAssertEqual(TextTransform.sortLines.apply("b\na\nc"), "a\nb\nc")
        XCTAssertEqual(TextTransform.sortLines.apply("item10\nitem2"), "item2\nitem10")
        XCTAssertEqual(TextTransform.dedupeLines.apply("a\nb\na\nc\nb"), "a\nb\nc")
    }

    func testJSON() {
        XCTAssertEqual(TextTransform.jsonMinify.apply("{ \"a\" : [1, 2] }"), "{\"a\":[1,2]}")
        let pretty = TextTransform.jsonPretty.apply("{\"a\":1}")
        XCTAssertNotNil(pretty)
        XCTAssertTrue(pretty?.contains("\n") ?? false)
        XCTAssertNil(TextTransform.jsonPretty.apply("{not json"))
    }

    func testURLAndBase64() {
        XCTAssertEqual(TextTransform.urlEncode.apply("a b&c=日本"), "a%20b%26c%3D%E6%97%A5%E6%9C%AC")
        XCTAssertEqual(TextTransform.urlDecode.apply("a%20b%26c%3D%E6%97%A5%E6%9C%AC"), "a b&c=日本")
        XCTAssertEqual(TextTransform.base64Encode.apply("こんにちは"), "44GT44KT44Gr44Gh44Gv")
        XCTAssertEqual(TextTransform.base64Decode.apply("44GT44KT44Gr44Gh44Gv"), "こんにちは")
        XCTAssertEqual(TextTransform.base64Decode.apply("aGk"), "hi") // missing padding
        XCTAssertNil(TextTransform.base64Decode.apply("@@@"))
    }

    func testMarkdown() {
        XCTAssertEqual(TextTransform.markdownQuote.apply("a\n\nb"), "> a\n>\n> b")
        XCTAssertEqual(TextTransform.markdownList.apply("a\n  b  \n\nc"), "- a\n- b\n- c")
    }

    func testStats() {
        let s = TextStats("Hello world\nsecond line")
        XCTAssertEqual(s.lines, 2)
        XCTAssertEqual(s.words, 4)
        XCTAssertEqual(s.characters, 23)
        XCTAssertEqual(TextStats("").lines, 0)
    }
}

final class HashAndClassifierTests: XCTestCase {
    func testHashStableAndDistinct() {
        XCTAssertEqual(ContentHash.forText("abc"), ContentHash.forText("abc"))
        XCTAssertNotEqual(ContentHash.forText("abc"), ContentHash.forText("abd"))
        XCTAssertEqual(ContentHash.forText("abc").count, 64)
        // Different namespaces never collide for the same payload.
        XCTAssertNotEqual(ContentHash.forText("/tmp/a"), ContentHash.forFiles(["/tmp/a"]))
        XCTAssertNotEqual(ContentHash.forFiles(["/a", "/b"]), ContentHash.forFiles(["/b", "/a"]))
        XCTAssertEqual(ContentHash.sha256Hex(Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testClassifier() {
        XCTAssertEqual(ClipClassifier.kind(for: "https://example.com/path?q=1"), .link)
        XCTAssertEqual(ClipClassifier.kind(for: "  http://example.com  "), .link)
        XCTAssertEqual(ClipClassifier.kind(for: "see https://example.com"), .text)
        XCTAssertEqual(ClipClassifier.kind(for: "ftp://example.com"), .text)
        XCTAssertEqual(ClipClassifier.kind(for: "#1E90FF"), .color)
        XCTAssertEqual(ClipClassifier.kind(for: "hello"), .text)
    }
}

final class RetentionTests: XCTestCase {
    private func item(_ daysAgo: Double, kind: ClipKind = .text, pinned: Bool = false, now: Date) -> ClipItem {
        var i = ClipItem(kind: kind, text: UUID().uuidString, date: now.addingTimeInterval(-daysAgo * 86_400),
                         pinned: pinned, contentHash: UUID().uuidString)
        i.updatedAt = now.addingTimeInterval(-daysAgo * 86_400)
        return i
    }

    func testDaysAndPinned() {
        let now = Date()
        let items = [item(1, now: now), item(40, now: now), item(40, pinned: true, now: now),
                     item(10, kind: .image, now: now), item(3, kind: .image, now: now)]
        let r = Retention.prune(items, policy: RetentionPolicy(maxItems: 0, maxDays: 30, maxImageDays: 7), now: now)
        XCTAssertEqual(r.kept.count, 3)
        XCTAssertEqual(r.removed.count, 2)
        XCTAssertTrue(r.kept.contains { $0.pinned })
    }

    func testMaxItemsKeepsNewestAndPinned() {
        let now = Date()
        let items = (0..<10).map { item(Double($0), now: now) } + [item(100, pinned: true, now: now)]
        let r = Retention.prune(items, policy: RetentionPolicy(maxItems: 3, maxDays: 0, maxImageDays: 0), now: now)
        XCTAssertEqual(r.kept.filter { !$0.pinned }.count, 3)
        XCTAssertEqual(r.kept.filter { $0.pinned }.count, 1)
        XCTAssertEqual(r.removed.count, 7)
        let keptAges = r.kept.filter { !$0.pinned }.map { now.timeIntervalSince($0.updatedAt) / 86_400 }
        XCTAssertEqual(keptAges.map { Int($0.rounded()) }.sorted(), [0, 1, 2])
    }

    func testUnlimited() {
        let now = Date()
        let items = (0..<5).map { item(Double($0) * 100, now: now) }
        let r = Retention.prune(items, policy: RetentionPolicy(maxItems: 0, maxDays: 0, maxImageDays: 0), now: now)
        XCTAssertEqual(r.kept.count, 5)
    }
}

final class SyncMergeTests: XCTestCase {
    func testNewerWins() {
        let id = UUID()
        let old = Date(timeIntervalSince1970: 1000)
        let new = Date(timeIntervalSince1970: 2000)
        var local = Snippet(id: id, name: "local", text: "a", date: old)
        local.updatedAt = old
        var remote = Snippet(id: id, name: "remote", text: "b", date: old)
        remote.updatedAt = new
        let other = Snippet(name: "only remote", text: "c")
        let merged = SyncMerge.merge(local: [local], remote: [remote, other])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.name, "remote")
        XCTAssertTrue(merged.contains { $0.name == "only remote" })
    }

    func testTieKeepsLocalAndTombstonesPropagate() {
        let id = UUID()
        let t = Date(timeIntervalSince1970: 5000)
        var local = Snippet(id: id, name: "L", text: "", date: t)
        local.updatedAt = t
        var remote = local
        remote.name = "R"
        XCTAssertEqual(SyncMerge.merge(local: [local], remote: [remote]).first?.name, "L")

        var deleted = local
        deleted.isDeleted = true
        deleted.updatedAt = t.addingTimeInterval(10)
        XCTAssertEqual(SyncMerge.merge(local: [local], remote: [deleted]).first?.isDeleted, true)
    }
}

final class LinkTitleTests: XCTestCase {
    func testParseTitle() {
        XCTAssertEqual(LinkTitleFetcher.parseTitle("<html><head><TITLE lang=en>\n  Hello &amp; World  \n</TITLE></head>"), "Hello & World")
        XCTAssertEqual(LinkTitleFetcher.parseTitle("<meta property=\"og:title\" content=\"OG Title\">"), "OG Title")
        XCTAssertEqual(LinkTitleFetcher.parseTitle("<title>&#26085;&#x672C;</title>"), "日本")
        XCTAssertNil(LinkTitleFetcher.parseTitle("<html>no title</html>"))
    }

    func testParseIconHref() {
        XCTAssertEqual(LinkTitleFetcher.parseIconHref("<link rel=\"stylesheet\" href=\"a.css\"><link rel=\"icon\" href=\"/fav.png\">"), "/fav.png")
        XCTAssertEqual(LinkTitleFetcher.parseIconHref("<LINK REL='shortcut icon' HREF='https://x.test/i.ico'>"), "https://x.test/i.ico")
        // SVG skipped; apple-touch-icon used only as a fallback.
        XCTAssertEqual(LinkTitleFetcher.parseIconHref("<link rel=\"apple-touch-icon\" href=\"/t.png\"><link rel=\"icon\" href=\"/i.svg\">"), "/t.png")
        XCTAssertNil(LinkTitleFetcher.parseIconHref("<html><head></head></html>"))
    }

    func testDefaultIconURL() {
        let u = LinkTitleFetcher.defaultIconURL(for: URL(string: "https://example.com/a/b?c=1")!)
        XCTAssertEqual(u?.absoluteString, "https://example.com/favicon.ico")
    }
}

final class StatsTests: XCTestCase {
    func testDailyCountsAndTopApps() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
        let events = [
            StatEvent(date: day(2, 1), kind: .open, bundleID: "a"),
            StatEvent(date: day(2, 1), kind: .open, bundleID: "b"),
            StatEvent(date: day(2, 28), kind: .open, bundleID: "b"),
            StatEvent(date: day(2, 3), kind: .paste, bundleID: "a"),
            StatEvent(date: day(3, 1), kind: .open, bundleID: "a"),
        ]
        let feb = MonthKey(year: 2026, month: 2)
        let days = StatsMath.dailyCounts(events, kind: .open, month: feb, calendar: cal)
        XCTAssertEqual(days.count, 28)
        XCTAssertEqual(days[0].count, 2)
        XCTAssertEqual(days[27].count, 1)
        XCTAssertEqual(days.reduce(0) { $0 + $1.count }, 3)
        let top = StatsMath.topApps(events, kind: .open, month: feb, calendar: cal)
        XCTAssertEqual(top.map { $0.bundleID }, ["b", "a"])
        XCTAssertEqual(feb.adding(months: 1, calendar: cal), MonthKey(year: 2026, month: 3))
        XCTAssertEqual(MonthKey(year: 2026, month: 1).adding(months: -1, calendar: cal), MonthKey(year: 2025, month: 12))
    }
}
