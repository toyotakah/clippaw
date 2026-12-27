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
        // No value supplied → the token stays visible instead of vanishing.
        XCTAssertEqual(out, "Hi Aki — 2026-03-09 07:05 [CB] {{missing}}!")
        // An explicit empty value (blank form field) still clears it.
        XCTAssertEqual(Placeholders.fill("a{{x}}b", values: ["x": ""]), "ab")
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

    func testTieBreakIsDeterministicAndTombstonesPropagate() {
        let id = UUID()
        let t = Date(timeIntervalSince1970: 5000)
        var local = Snippet(id: id, name: "L", text: "", date: t)
        local.updatedAt = t
        var remote = local
        remote.name = "R"
        // Same winner whichever side is local, so devices converge.
        let ab = SyncMerge.merge(local: [local], remote: [remote]).first?.name
        let ba = SyncMerge.merge(local: [remote], remote: [local]).first?.name
        XCTAssertEqual(ab, ba)
        XCTAssertEqual(ab, "R")

        var deleted = local
        deleted.isDeleted = true
        deleted.updatedAt = t.addingTimeInterval(10)
        XCTAssertEqual(SyncMerge.merge(local: [local], remote: [deleted]).first?.isDeleted, true)
    }

    func testSameContentIgnoresOrder() {
        let a = Snippet(name: "a", text: "1")
        let b = Snippet(name: "b", text: "2")
        XCTAssertTrue(SyncMerge.sameContent([a, b], [b, a]))
        var changed = b
        changed.text = "3"
        XCTAssertFalse(SyncMerge.sameContent([a, b], [a, changed]))
        XCTAssertFalse(SyncMerge.sameContent([a], [a, b]))
        XCTAssertFalse(SyncMerge.sameContent([a, a], [a, a]))
    }

    func testArchiveKeepsFractionalSecondsAndReadsLegacyDates() throws {
        let when = Date(timeIntervalSince1970: 1_767_000_000.123)
        var s = Snippet(name: "x", text: "y", date: when)
        s.updatedAt = when
        let transfer = SnippetTransfer(id: s.id, name: s.name, folder: "", text: "y",
                                       imagePNG: nil, createdAt: when, updatedAt: when,
                                       isDeleted: false, sortOrder: nil)
        let archive = SnippetArchive(version: 1, exportedAt: when, snippets: [transfer])
        let data = try SnippetArchive.encoder().encode(archive)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(".123"))
        let back = try SnippetArchive.decoder().decode(SnippetArchive.self, from: data)
        XCTAssertEqual(back.snippets.first?.updatedAt.timeIntervalSince1970 ?? 0,
                       when.timeIntervalSince1970, accuracy: 0.001)

        // Whole-second dates from older versions still decode.
        let legacy = """
        {"version":1,"exportedAt":"2026-12-22T08:09:45Z","snippets":[
          {"id":"\(UUID().uuidString)","name":"old","folder":"","text":"hi",
           "createdAt":"2026-12-22T08:09:45Z","updatedAt":"2026-12-22T08:09:45Z",
           "isDeleted":false}]}
        """
        let decoded = try SnippetArchive.decoder().decode(SnippetArchive.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.snippets.first?.name, "old")
    }
}

final class SnippetOrderingTests: XCTestCase {
    private func snip(_ name: String, folder: String = "", order: Double? = nil) -> Snippet {
        Snippet(name: name, folder: folder, text: name, sortOrder: order)
    }

    func testLegacySnippetsSortByNameWithinFolder() {
        let sorted = SnippetOrdering.sorted([
            snip("b", folder: "F"), snip("a", folder: "F"), snip("z"), snip("c", folder: "A"),
        ])
        XCTAssertEqual(sorted.map { $0.name }, ["z", "c", "a", "b"])
    }

    func testManualOrderOverridesNameAndUnorderedGoLast() {
        let sorted = SnippetOrdering.sorted([
            snip("a", order: 2048), snip("z", order: 0), snip("m"),
        ])
        XCTAssertEqual(sorted.map { $0.name }, ["z", "a", "m"])
    }

    func testMaterializedPreservesDisplayOrder() {
        let input = [snip("b", folder: "F"), snip("a", folder: "F"),
                     snip("x", folder: "F", order: 5000), snip("y")]
        let out = SnippetOrdering.materialized(input)
        XCTAssertTrue(out.allSatisfy { $0.sortOrder != nil })
        // Ordered "x" stays first in F; legacy a/b follow in name order.
        XCTAssertEqual(SnippetOrdering.sorted(out).map { $0.name }, ["y", "x", "a", "b"])
        // Already-materialized input is unchanged.
        XCTAssertEqual(SnippetOrdering.materialized(out), out)
    }

    func testMaterializedSkipsTombstones() {
        var dead = snip("dead")
        dead.isDeleted = true
        let out = SnippetOrdering.materialized([dead, snip("live")])
        XCTAssertNil(out.first { $0.name == "dead" }?.sortOrder)
        XCTAssertNotNil(out.first { $0.name == "live" }?.sortOrder)
    }

    func testMovedFollowsOnMoveSemantics() {
        let list = [snip("a", order: 0), snip("b", order: 1), snip("c", order: 2), snip("d", order: 3)]
        // Drag a below c.
        XCTAssertEqual(SnippetOrdering.moved(list, from: IndexSet(integer: 0), to: 3).map { $0.name },
                       ["b", "c", "a", "d"])
        // Drag d to the top.
        XCTAssertEqual(SnippetOrdering.moved(list, from: IndexSet(integer: 3), to: 0).map { $0.name },
                       ["d", "a", "b", "c"])
        // Dropping back in place is a no-op.
        XCTAssertEqual(SnippetOrdering.moved(list, from: IndexSet(integer: 1), to: 1).map { $0.name },
                       ["a", "b", "c", "d"])
        XCTAssertEqual(SnippetOrdering.moved(list, from: IndexSet(integer: 1), to: 2).map { $0.name },
                       ["a", "b", "c", "d"])
    }

    func testOrdersBetweenNeighbours() {
        XCTAssertEqual(SnippetOrdering.orders(count: 1, after: 0, before: 1024), [512])
        XCTAssertEqual(SnippetOrdering.orders(count: 2, after: 0, before: 900), [300, 600])
        XCTAssertEqual(SnippetOrdering.orders(count: 1, after: nil, before: 0), [-1024])
        XCTAssertEqual(SnippetOrdering.orders(count: 1, after: 0, before: nil), [1024])
        XCTAssertEqual(SnippetOrdering.orders(count: 2, after: nil, before: nil), [0, 1024])
        XCTAssertNil(SnippetOrdering.orders(count: 1, after: 1, before: 1))
    }

    func testPositionAssignmentsOnlyTouchMovedSnippet() {
        let a = snip("a", order: 0), b = snip("b", order: 1024), c = snip("c", order: 2048)
        // Final order after dragging c between a and b.
        let assignments = SnippetOrdering.positionAssignments(final: [a, c, b], movingIDs: [c.id])
        XCTAssertEqual(assignments, [c.id: 512])
    }

    func testPositionAssignmentsWithTiedNeighboursStayLocal() {
        // b and c share a position (two Macs appended before syncing);
        // d is dragged between them. Only the tied neighbourhood is
        // renumbered — a keeps its position and is not reassigned.
        let a = snip("a", order: 0), b = snip("b", order: 1024)
        let c = snip("c", order: 1024), d = snip("d", order: 2048)
        let final = [a, b, d, c]
        let assignments = SnippetOrdering.positionAssignments(final: final, movingIDs: [d.id])
        XCTAssertNil(assignments[a.id])
        var applied = final.map { s -> Snippet in
            var s = s
            if let order = assignments[s.id] { s.sortOrder = order }
            return s
        }
        applied = SnippetOrdering.sorted(applied)
        XCTAssertEqual(applied.map { $0.name }, ["a", "b", "d", "c"])
        let orders = applied.compactMap { $0.sortOrder }
        XCTAssertEqual(orders, orders.sorted())
        XCTAssertEqual(Set(orders).count, orders.count)
    }

    func testSnippetDecodesWithoutSortOrder() throws {
        // Shape written by versions before manual ordering existed.
        let json = """
        {"id":"\(UUID().uuidString)","name":"old","folder":"","text":"hi",
         "createdAt":0,"updatedAt":0,"isDeleted":false}
        """
        let decoded = try JSONDecoder().decode(Snippet.self, from: Data(json.utf8))
        XCTAssertNil(decoded.sortOrder)
        XCTAssertEqual(decoded.name, "old")

        var withOrder = snip("new", order: 42)
        withOrder.updatedAt = withOrder.createdAt
        let roundTripped = try JSONDecoder().decode(
            Snippet.self, from: JSONEncoder().encode(withOrder))
        XCTAssertEqual(roundTripped.sortOrder, 42)
    }
}

final class FolderOrderingTests: XCTestCase {
    func testEmptyOrderKeepsLegacyDisplayOrder() {
        XCTAssertEqual(FolderOrdering.ordered(["B", "", "A"], order: []), ["", "A", "B"])
        XCTAssertEqual(FolderOrdering.ordered(["B", "A"], order: []), ["A", "B"])
    }

    func testManualOrderWinsAndUnknownFoldersGoLastInNameOrder() {
        XCTAssertEqual(
            FolderOrdering.ordered(["A", "B", "C", "D"], order: ["C", "A"]),
            ["C", "A", "B", "D"])
        // No Folder can be placed explicitly.
        XCTAssertEqual(
            FolderOrdering.ordered(["", "A", "B"], order: ["B", "", "A"]),
            ["B", "", "A"])
        // An unlisted No Folder keeps its traditional first place.
        XCTAssertEqual(
            FolderOrdering.ordered(["", "A", "B"], order: ["B", "A"]),
            ["", "B", "A"])
        // Duplicates in either list are dropped.
        XCTAssertEqual(
            FolderOrdering.ordered(["A", "A", "B"], order: ["B", "B", "A"]),
            ["B", "A"])
    }

    func testSnippetSortFollowsFolderOrder() {
        func snip(_ name: String, folder: String) -> Snippet {
            Snippet(name: name, folder: folder, text: name, sortOrder: 0)
        }
        let input = [snip("a", folder: "A"), snip("b", folder: "B"), snip("z", folder: "")]
        XCTAssertEqual(SnippetOrdering.sorted(input).map { $0.name }, ["z", "a", "b"])
        XCTAssertEqual(
            SnippetOrdering.sorted(input, folderOrder: ["B", "", "A"]).map { $0.name },
            ["b", "z", "a"])
    }

    func testMovedFollowsOnMoveSemantics() {
        XCTAssertEqual(FolderOrdering.moved(["", "A", "B"], from: IndexSet(integer: 0), to: 3),
                       ["A", "B", ""])
        XCTAssertEqual(FolderOrdering.moved(["", "A", "B"], from: IndexSet(integer: 2), to: 0),
                       ["B", "", "A"])
        XCTAssertEqual(FolderOrdering.moved(["", "A", "B"], from: IndexSet(integer: 1), to: 1),
                       ["", "A", "B"])
    }

    func testMergeRules() {
        let old = Date(timeIntervalSince1970: 1000)
        let new = Date(timeIntervalSince1970: 2000)
        // Newer remote wins.
        var result = FolderOrdering.merged(localOrder: ["A"], localUpdatedAt: old,
                                           remoteOrder: ["B", "A"], remoteUpdatedAt: new)
        XCTAssertEqual(result.order, ["B", "A"])
        XCTAssertEqual(result.updatedAt, new)
        XCTAssertTrue(result.adoptedRemote)
        // Older remote and ties keep local.
        result = FolderOrdering.merged(localOrder: ["A"], localUpdatedAt: new,
                                       remoteOrder: ["B"], remoteUpdatedAt: old)
        XCTAssertEqual(result.order, ["A"])
        XCTAssertFalse(result.adoptedRemote)
        result = FolderOrdering.merged(localOrder: ["A"], localUpdatedAt: new,
                                       remoteOrder: ["B"], remoteUpdatedAt: new)
        XCTAssertEqual(result.order, ["A"])
        XCTAssertFalse(result.adoptedRemote)
        // An archive without an order (old version) never erases local.
        result = FolderOrdering.merged(localOrder: ["A"], localUpdatedAt: new,
                                       remoteOrder: nil, remoteUpdatedAt: nil)
        XCTAssertEqual(result.order, ["A"])
        XCTAssertEqual(result.updatedAt, new)
        // A display order written without a timestamp never wins either.
        result = FolderOrdering.merged(localOrder: ["A"], localUpdatedAt: new,
                                       remoteOrder: ["", "A", "B"], remoteUpdatedAt: nil)
        XCTAssertEqual(result.order, ["A"])
        XCTAssertFalse(result.adoptedRemote)
        // First custom order arriving on a never-reordered device is adopted.
        result = FolderOrdering.merged(localOrder: [], localUpdatedAt: nil,
                                       remoteOrder: ["B", "", "A"], remoteUpdatedAt: old)
        XCTAssertEqual(result.order, ["B", "", "A"])
        XCTAssertTrue(result.adoptedRemote)
    }

    func testArchiveDecodesWithoutFolderOrderAndRoundTrips() throws {
        // Shape written before folder ordering existed.
        let legacy = """
        {"version":1,"exportedAt":"2026-12-22T08:09:45Z","snippets":[]}
        """
        let decoded = try SnippetArchive.decoder().decode(SnippetArchive.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.folderOrder)
        XCTAssertNil(decoded.folderOrderUpdatedAt)

        let when = Date(timeIntervalSince1970: 1_767_000_000)
        let archive = SnippetArchive(version: 1, exportedAt: when, snippets: [],
                                     folderOrder: ["B", "", "A"], folderOrderUpdatedAt: when)
        let data = try SnippetArchive.encoder().encode(archive)
        let back = try SnippetArchive.decoder().decode(SnippetArchive.self, from: data)
        XCTAssertEqual(back.folderOrder, ["B", "", "A"])
        XCTAssertEqual(back.folderOrderUpdatedAt, when)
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

    func testIsFetchableBlocksPrivateAndQueryURLs() {
        func fetchable(_ s: String) -> Bool {
            URL(string: s).map { LinkTitleFetcher.isFetchable($0) } ?? false
        }
        XCTAssertTrue(fetchable("https://example.com/article"))
        XCTAssertTrue(fetchable("http://sub.example.co.jp/a/b"))
        XCTAssertFalse(fetchable("https://example.com/reset?token=abc"))
        XCTAssertFalse(fetchable("https://user:pass@example.com/"))
        XCTAssertFalse(fetchable("http://localhost:8080/admin"))
        XCTAssertFalse(fetchable("http://127.0.0.1/"))
        XCTAssertFalse(fetchable("http://10.0.0.5/"))
        XCTAssertFalse(fetchable("http://172.16.0.1/"))
        XCTAssertFalse(fetchable("http://172.31.255.255/"))
        XCTAssertTrue(fetchable("http://172.32.0.1/"))
        XCTAssertFalse(fetchable("http://192.168.1.1/"))
        XCTAssertFalse(fetchable("http://169.254.1.1/"))
        XCTAssertFalse(fetchable("http://nas.local/"))
        XCTAssertFalse(fetchable("http://[::1]/"))
        XCTAssertFalse(fetchable("ftp://example.com/file"))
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

final class SyncTargetTests: XCTestCase {
    private let iCloudFile = URL(fileURLWithPath: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/ClipPaw/snippets.json")

    func testEmptyPathIsICloud() {
        XCTAssertEqual(SyncTarget.resolve(customFolderPath: "", iCloudFile: iCloudFile),
                       .iCloud(file: iCloudFile))
        XCTAssertEqual(SyncTarget.resolve(customFolderPath: "  \n", iCloudFile: iCloudFile),
                       .iCloud(file: iCloudFile))
    }

    func testCustomFolder() {
        let target = SyncTarget.resolve(customFolderPath: "/Users/test/Google Drive/ClipPaw",
                                        iCloudFile: iCloudFile)
        XCTAssertFalse(target.isICloud)
        XCTAssertEqual(target.file.path, "/Users/test/Google Drive/ClipPaw/snippets.json")
    }

    func testCustomFolderTrailingSlashAndTilde() {
        let target = SyncTarget.resolve(customFolderPath: "~/OneDrive/ClipPaw/",
                                        iCloudFile: iCloudFile)
        XCTAssertTrue(target.file.path.hasSuffix("/OneDrive/ClipPaw/snippets.json"))
        XCTAssertFalse(target.file.path.hasPrefix("~"))
    }
}
