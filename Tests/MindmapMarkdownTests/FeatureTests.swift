import XCTest
@testable import MindmapMarkdown

final class FeatureTests: XCTestCase {
    private func leaf(_ t: String) -> MindNode { MindNode(title: t) }
    private lazy var map = MindNode(title: "Center", children: [
        MindNode(title: "A", children: [leaf("[x] one #Buy"), leaf("[ ] two"), MindNode(title: "[ ] three", children: [leaf("[x] deep #call")])]),
        MindNode(title: "B", children: [leaf("plain #buy")]),
        leaf("C"),
    ])
    private func id(_ label: String, in n: MindNode? = nil) -> UUID {
        func find(_ n: MindNode) -> UUID? { n.label == label ? n.id : n.children.lazy.compactMap(find).first }
        return find(n ?? map)!
    }

    // MARK: Tasks

    func testTaskBoxes() {
        var n = leaf("[ ] paint")
        XCTAssertEqual(n.isDone, false); XCTAssertEqual(n.label, "paint")
        n.setDone(true); XCTAssertEqual(n.title, "[x] paint")
        n.setLabel("sand"); XCTAssertEqual(n.title, "[x] sand")
        n.setLabel("[ ] prime"); XCTAssertEqual(n.title, "[ ] prime")
        n.setDone(nil); XCTAssertEqual(n.title, "prime"); XCTAssertNil(n.isDone)
        n.setDone(false); XCTAssertEqual(n.title, "[ ] prime")
        XCTAssertNil(leaf("[y] no").isDone); XCTAssertNil(leaf("[ ]no").isDone)
    }

    func testProgressCountsEveryLevelBelow() {
        XCTAssertEqual(map.children[0].progress.done, 2); XCTAssertEqual(map.children[0].progress.total, 4)
        XCTAssertEqual(map.children[1].progress.total, 0)
        let nodes = MindLayout(root: map, style: .balanced, look: NodeStyle(ThemeLibrary.named("signal"))).nodes
        XCTAssertEqual(nodes.first { $0.label == "A" }?.progress, "2/4")
        XCTAssertNil(nodes.first { $0.label == "B" }?.progress)
    }

    // MARK: Tags and focus

    func testTags() {
        XCTAssertEqual(leaf("see #a-b and #x/y, C# #5 #2nd a#no").tags, ["a-b", "x/y", "2nd"])
        XCTAssertEqual(map.tagCounts.map(\.tag), ["buy", "call"]); XCTAssertEqual(map.tagCounts.map(\.count), [2, 1])
        XCTAssertEqual(map.withParents(Set(map.matches(TopicFilter(tags: ["call"])))), [map.id, id("A"), id("three"), id("deep #call")])
        XCTAssertEqual(map.withParents(Set(map.matches(TopicFilter(tags: ["none"])))), [])
    }

    func testFocusKeepsThePathAndEverythingBelow() {
        XCTAssertEqual(map.focusSet(on: id("three")), [map.id, id("A"), id("three"), id("deep #call")])
        XCTAssertEqual(map.focusSet(on: map.id).count, map.descendantCount + 1)
        XCTAssertEqual(map.focusSet(on: UUID()), [])
    }

    // MARK: Brain dump

    func testInboxRoundTripAndFiling() {
        let doc = MindMapDocument(root: map)
        doc.apply("Add", undo: nil) { $0.addToInbox(MindNode(title: "call the printer")) }
        doc.apply("Add", undo: nil) { $0.addToInbox(MindNode(title: "second")) }
        XCTAssertEqual(doc.root.inbox.map(\.title), ["call the printer", "second"])
        XCTAssertFalse(doc.root.arranged.children.contains { $0.title == "Inbox" })
        let saved = MarkdownCodec.serialize(doc.root)
        XCTAssertTrue(saved.hasSuffix("## Inbox\n\n- call the printer\n- second\n"), saved)
        XCTAssertNil(MapFileCheck.problem(in: saved))
        XCTAssertEqual(MarkdownCodec.parse(saved).inbox.map(\.title), ["call the printer", "second"])

        doc.apply("Add main branch", undo: nil) { _ = $0.addChild(to: $0.id, title: "D") }
        XCTAssertEqual(doc.root.children.last?.title, "Inbox", "the inbox stays last")
        for item in doc.root.inbox { doc.apply("File", undo: nil) { _ = $0.reparent(item.id, under: self.id("B")) } }
        XCTAssertEqual(doc.root.find(id("B"))?.children.map(\.title), ["plain #buy", "call the printer", "second"])
        XCTAssertFalse(doc.root.children.contains { $0.title == "Inbox" }, "an emptied inbox goes away")
    }

    func testAnEmptyBranchCalledInboxIsNotRemoved() {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [leaf("Inbox"), leaf("A")]))
        doc.apply("Rename", undo: nil) { $0.children[1].title = "B" }
        XCTAssertEqual(doc.root.children.map(\.title), ["Inbox", "B"])
        XCTAssertEqual(doc.root.arranged.children.count, 2)
    }

    func testAnEmptyInboxTopicIsUsedNotDeleted() {
        let mine = leaf("Inbox")
        let doc = MindMapDocument(root: MindNode(title: "M", children: [mine, leaf("A")]))
        doc.apply("Add", undo: nil) { $0.addToInbox(MindNode(title: "x")) }
        XCTAssertEqual(doc.root.children.map(\.title), ["A", "Inbox"])
        XCTAssertEqual(doc.root.children.last?.id, mine.id)
        // Another topic with the same name survives the inbox being emptied.
        doc.apply("Add", undo: nil) { $0.children.insert(MindNode(title: "Inbox"), at: 0) }
        doc.apply("File", undo: nil) { map in let x = map.inbox[0].id; let a = map.children.first { $0.title == "A" }!.id; _ = map.reparent(x, under: a) }
        XCTAssertEqual(doc.root.children.map(\.title), ["Inbox", "A"])
        XCTAssertEqual(doc.root.children[1].children.map(\.title), ["x"])
    }

    func testUndoRestoresTheInbox() {
        let doc = MindMapDocument(root: map), undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping(); doc.apply("Add", undo: undo) { $0.addToInbox(MindNode(title: "x")) }; undo.endUndoGrouping()
        undo.beginUndoGrouping(); let x = doc.root.inbox[0].id
        doc.apply("File", undo: undo) { _ = $0.reparent(x, under: self.id("C")) }; undo.endUndoGrouping()
        undo.undo(); XCTAssertEqual(doc.root.inbox.count, 1)
        undo.undo(); XCTAssertEqual(doc.root, map)
    }

    // MARK: Views

    func testArrowKeysInListViews() {
        let look = NodeStyle(ThemeLibrary.named("signal"))
        let outline = MindLayout(root: map, style: .outline, look: look)
        XCTAssertEqual(outline.neighbor(of: map.id, .down), id("A"))
        XCTAssertEqual(outline.neighbor(of: id("deep #call"), .down), id("B"))
        XCTAssertEqual(outline.neighbor(of: id("two"), .left), id("A"))
        XCTAssertEqual(outline.neighbor(of: id("three"), .right), id("deep #call"))
        XCTAssertNil(outline.neighbor(of: id("C"), .down))
        let down = MindLayout(root: map, style: .topDown, look: look)
        XCTAssertEqual(down.neighbor(of: map.id, .down), id("A"))
        XCTAssertEqual(down.neighbor(of: id("A"), .right), id("B"))
        XCTAssertEqual(down.neighbor(of: id("B"), .left), id("A"))
        XCTAssertEqual(down.neighbor(of: id("A"), .up), map.id)
        XCTAssertEqual(down.neighbor(of: id("B"), .up), map.id)
        XCTAssertNil(down.neighbor(of: id("deep #call"), .down), "stays in its column")
        XCTAssertNil(down.neighbor(of: id("C"), .right))
    }

    func testPaletteMatching() {
        let titles = ["Zoom to Fit", "Focus on Selected Branch", "Outline View", "Refocus lens"]
        XCTAssertEqual(MapCommand.rank("focus", titles), [1, 3])
        XCTAssertEqual(MapCommand.rank("view out", titles), [2])
        XCTAssertEqual(MapCommand.rank("", titles), [0, 1, 2, 3])
        XCTAssertEqual(MapCommand.rank("nope", titles), [])
    }

    // MARK: Export

    func testOPMLIsValidAndEscaped() throws {
        let root = MindNode(title: "R & D", children: [MindNode(title: "[x] a <b> \"c\"", children: [leaf("[ ] d")]), leaf("e")])
        let xml = try XMLDocument(xmlString: Exporter.opml(root))
        XCTAssertEqual(try xml.nodes(forXPath: "/opml/body/outline/@text").map(\.stringValue), ["R & D"])
        XCTAssertEqual(try xml.nodes(forXPath: "//outline[@_status='checked']/@text").map(\.stringValue), ["a <b> \"c\""])
        XCTAssertEqual(try xml.nodes(forXPath: "//outline[@_status='unchecked']/@text").map(\.stringValue), ["d"])
    }

    @MainActor func testPictureAndPDFExports() throws {
        let theme = Theme(ThemeLibrary.named("signal"), dark: false)
        for style in LayoutStyle.allCases {
            let layout = MindLayout(root: map, style: style, look: theme.look)
            let png = try XCTUnwrap(Exporter.data(.png, document: map, layout: layout, theme: theme))
            XCTAssertEqual(NSBitmapImageRep(data: png)?.pixelsWide ?? 0, Int(layout.size.width.rounded(.up)) * 2, accuracy: 2)
            let pdf = try XCTUnwrap(Exporter.data(.pdf, document: map, layout: layout, theme: theme))
            let page = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: pdf as CFData)!)?.page(at: 1))
            XCTAssertEqual(page.getBoxRect(.mediaBox).width, layout.size.width, accuracy: 1)
        }
    }

    // MARK: Settings

    func testProtectionsCanBeTurnedOff() {
        let note = "---\ntype: project\n---\n# N\n\n```\ncode\n```\n"
        XCTAssertEqual(MapFileCheck.problem(in: note), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: note, requireType: false), .unsupported(["code blocks"]))
        XCTAssertEqual(MapFileCheck.problem(in: "# N\n\n- a\n", requireType: false), nil)
        XCTAssertEqual(MapFileCheck.problem(in: "text\n", requireType: false), .unsupported(["text above the title"]))
        XCTAssertNil(MapFileCheck.problem(in: note, requireType: false, refuseUnsupported: false))
        XCTAssertEqual(MapFileCheck.problem(in: note, requireType: true, refuseUnsupported: false), .notMarkedAsMap)
    }
}
