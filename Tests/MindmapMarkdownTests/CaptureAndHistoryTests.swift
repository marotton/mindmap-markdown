import PDFKit
import SwiftUI
import XCTest
@testable import MindmapMarkdown

final class CaptureAndHistoryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    // MARK: Capture

    func testCaptureAddsToTheInboxAndKeepsTheRest() throws {
        let map = try file("m.md", "---\ncreated: 2026-01-02\ntype: mindmap\ntags: [a, b]\n---\n\n# M\n\n## A\n\nnote\n\n- [ ] x\n")
        try Capture.add("first\nsecond line", toFile: map)
        try Capture.add("- another", toFile: map)
        let saved = try text(map)
        XCTAssertTrue(saved.hasPrefix("---\ncreated: 2026-01-02\n"), saved)
        XCTAssertTrue(saved.contains("tags: [a, b]\n---\n"))
        XCTAssertTrue(saved.hasSuffix("# M\n\n## A\n\nnote\n\n- [ ] x\n\n## Inbox\n\n- first second line\n- - another\n"), saved)
        XCTAssertEqual(MarkdownCodec.parse(saved).inbox.map(\.title), ["first second line", "- another"])
    }

    func testCaptureLeavesOtherFilesAlone() throws {
        let note = "---\ntype: project\n---\n# N\n", rich = "---\ntype: mindmap\n---\n# M\n\n```\ncode\n```\n"
        for (name, body) in [("note.md", note), ("rich.md", rich)] {
            let url = try file(name, body)
            XCTAssertThrowsError(try Capture.add("x", toFile: url)) { XCTAssertTrue($0.localizedDescription.contains(name)) }
            XCTAssertEqual(try text(url), body)
        }
        let gone = folder.appendingPathComponent("gone.md")
        XCTAssertThrowsError(try Capture.add("x", toFile: gone))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path), "a missing map isn't created silently")
    }

    func testManyCapturesAtOnceAreAllKept() throws {
        let map = try file("m.md", "---\ntype: mindmap\n---\n# M\n")
        DispatchQueue.concurrentPerform(iterations: 200) { i in
            do { try Capture.add("thought \(i)", toFile: map) } catch { XCTFail("\(error)") }
        }
        XCTAssertEqual(Set(MarkdownCodec.parse(try text(map)).inbox.map(\.title)), Set((0..<200).map { "thought \($0)" }))
    }

    @MainActor func testAFailedCaptureKeepsTheText() async throws {
        let panel = CapturePanel()
        UserDefaults.standard.setVolatileDomain([Capture.fileKey: folder.appendingPathComponent("gone.md").path], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        panel.text = "don't lose me"
        await panel.submit()
        XCTAssertEqual(panel.text, "don't lose me")
        XCTAssertNotNil(panel.problem)
        let map = try file("ok.md", "---\ntype: mindmap\n---\n# M\n")
        UserDefaults.standard.setVolatileDomain([Capture.fileKey: map.path], forName: UserDefaults.argumentDomain)
        await panel.submit()
        XCTAssertEqual(panel.text, ""); XCTAssertNil(panel.problem)
        XCTAssertEqual(MarkdownCodec.parse(try text(map)).inbox.map(\.title), ["don't lose me"])
    }

    @MainActor func testTypingOrReturnWhileSavingIsSafe() async throws {
        let map = try file("m.md", "---\ntype: mindmap\n---\n# M\n")
        UserDefaults.standard.setVolatileDomain([Capture.fileKey: map.path], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        let panel = CapturePanel()
        panel.text = "one"
        let first = Task { await panel.submit() }, again = Task { await panel.submit() }
        await Task.yield()
        panel.text = "two"
        await first.value; await again.value
        XCTAssertEqual(panel.text, "two", "new words stay in the box")
        await panel.submit()
        XCTAssertEqual(panel.text, "")
        XCTAssertEqual(MarkdownCodec.parse(try text(map)).inbox.map(\.title), ["one", "two"])
    }

    @MainActor func testAMapOpenedDuringACaptureGetsTheThoughtOnce() {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A")]))
        Capture.addIfMissing("late", to: doc, undo: nil)
        Capture.addIfMissing("late", to: doc, undo: nil)
        XCTAssertEqual(doc.root.inbox.map(\.title), ["late"])
        // Filed under a branch in the meantime: still there, so not added again.
        let id = doc.root.inbox[0].id, a = doc.root.children[0].id
        doc.apply("File", undo: nil) { _ = $0.reparent(id, under: a) }
        Capture.addIfMissing("late", to: doc, undo: nil)
        XCTAssertEqual(doc.root.inbox.count, 0)
    }

    // MARK: Printing

    @MainActor func testPrintoutIsLightTrimmedAndFitsThePage() throws {
        let map = MindNode(title: "Center", children: (1...8).map { MindNode(title: "Branch \($0)", children: [MindNode(title: "topic", note: "n")]) })
        for theme in ThemeLibrary.all {
            for style in LayoutStyle.allCases {
                let page = try XCTUnwrap(Exporter.printout(map, style: style, themeID: theme.id))
                XCTAssertEqual(page.pageCount, 1)
                let light = Theme(theme.light == nil ? ThemeLibrary.named("signal") : theme, dark: false)
                let full = MindLayout(root: map, style: style, look: light.look).size
                let box = try XCTUnwrap(page.page(at: 0)).bounds(for: .mediaBox)
                XCTAssertEqual(box.width, full.width - 2 * (MindLayout.padding - 24), accuracy: 1)
                let job = try XCTUnwrap(Exporter.printOperation(page))
                XCTAssertEqual(job.printInfo.orientation, box.width > box.height ? .landscape : .portrait)
            }
        }
        let page = try XCTUnwrap(Exporter.printout(map, style: .balanced, themeID: "midnight"))
        XCTAssertTrue(page.string?.contains("Branch 3") ?? false, "text stays text")
    }

    // MARK: History

    func testVersionsAreListedNewestFirstAndCompared() throws {
        let head = "---\ntype: mindmap\n---\n"
        let map = try file("m.md", head + "# M\n\n- c\n")
        for (i, body) in ["# M\n\n- a\n", "# M\n\n- a\n- b\n"].enumerated() {
            let old = try file("old\(i).md", head + body)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 3600)], ofItemAtPath: old.path)
            _ = try NSFileVersion.addOfItem(at: map, withContentsOf: old)
        }
        let versions = MapVersion.all(of: map)
        XCTAssertEqual(versions.count, 2)
        XCTAssertGreaterThan(versions[0].date, versions[1].date)
        let newest = try XCTUnwrap(versions[0].load(name: "m")), now = MarkdownCodec.parse(try text(map))
        XCTAssertEqual(newest.children.map(\.title), ["a", "b"])
        XCTAssertEqual(MapVersion.summary(newest, now), "2 topics not in the map now, 1 topic added or changed since")
        XCTAssertEqual(MapVersion.summary(now, MarkdownCodec.parse(try text(map))), "Same as now")
        try NSFileVersion.removeOtherVersionsOfItem(at: map)
        XCTAssertEqual(MapVersion.all(of: map).count, 0)
    }

    func testReorderingIsNotCalledTheSame() {
        let a = MindNode(title: "M", children: [MindNode(title: "x"), MindNode(title: "y")])
        let b = MindNode(title: "M", children: [MindNode(title: "y"), MindNode(title: "x")])
        XCTAssertEqual(MapVersion.summary(a, b), "Same topics, arranged differently")
        var folded = a; folded.children[0].collapsed = true
        XCTAssertTrue(a.sameContent(as: folded))
    }
}
