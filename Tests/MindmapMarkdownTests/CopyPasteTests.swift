import SwiftUI
import XCTest
@testable import MindmapMarkdown

@MainActor final class CopyPasteTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = [], note: String = "") -> MindNode { MindNode(title: t, children: k, note: note) }
    private func outline(_ n: MindNode) -> String { n.title + (n.note.isEmpty ? "" : "{\(n.note)}") + (n.children.isEmpty ? "" : "(" + n.children.map(outline).joined(separator: ",") + ")") }
    private func read(_ s: String) -> String { OutlineText.topics(from: s).map(outline).joined(separator: ";") }

    override func setUp() async throws { TopicClipboard.board = NSPasteboard(name: .init("mindmap-test-\(UUID().uuidString)")) }
    override func tearDown() async throws { TopicClipboard.board.releaseGlobally(); TopicClipboard.board = .general }

    // MARK: Reading text

    func testLists() {
        XCTAssertEqual(read("- a\n  - b\n    - c\n- d"), "a(b(c));d")
        XCTAssertEqual(read("* a\n\t* b\n\t* c\n• d"), "a(b,c);d")
        XCTAssertEqual(read("1. a\n   - b\n2. c\n10) d"), "a(b);c;d")
        XCTAssertEqual(read("- [ ] milk\n- [x] eggs #buy"), "[ ] milk;[x] eggs #buy")
        XCTAssertEqual(read("milk\neggs\n\nbread"), "milk;eggs;bread", "plain lines are topics")
        XCTAssertEqual(read("a\n\tb\n\t\tc\nd"), "a(b(c));d", "tabs make levels")
        XCTAssertEqual(read("just one"), "just one"); XCTAssertEqual(read(" \n\n"), "")
        XCTAssertEqual(read("a\r\nb\rc"), "a;b;c")
        XCTAssertEqual(read("    - a\n      - b\n  - c"), "a(b);c", "a list copied from the middle of another")
    }

    func testAnAIAnswer() {
        XCTAssertEqual(read("""
        Here are some ideas:

        ## 1. **Food**

        Go early.

        - **Ramen**: try the small places
          They open at 11.
        - Sushi

        Book ahead.

        ## Trains

        Pros:
        - fast
        - on time

        Cons:
        - cost

        ---

        Want more?
        """), "Here are some ideas:;1. Food{Go early.\n\nBook ahead.}(Ramen: try the small places{They open at 11.},Sushi);Trains{Want more?}(Pros(fast,on time),Cons(cost))")
        XCTAssertEqual(read("# T\n## A\n### B\n## C\n# U"), "T(A(B),C);U")
        XCTAssertEqual(read("Ideas:\n- a\n- b"), "Ideas(a,b)")
        XCTAssertEqual(read("---\ntype: mindmap\n---\n# M\n\n- a"), "M(a)")
    }

    func testPasteAsList() {
        func list(_ s: String) -> [String] { OutlineText.list(from: s).map(\.title) }
        XCTAssertEqual(list("item 1, item 2, item 3"), ["item 1", "item 2", "item 3"]); XCTAssertEqual(list("- item 1, item 2"), ["item 1", "item 2"], "a topic copied from a map")
        XCTAssertEqual(list("milk, eggs, and bread"), ["milk", "eggs", "bread"]); XCTAssertEqual(list("salt and pepper, oil"), ["salt and pepper", "oil"])
        XCTAssertEqual(list("Rockville, MD; Kyoto, Japan"), ["Rockville, MD", "Kyoto, Japan"]); XCTAssertEqual(list("a\tb, c\td"), ["a", "b, c", "d"])
        XCTAssertEqual(list("a, b\n\n2. c,d,\r\n# e"), ["a", "b", "c", "d", "e"]); XCTAssertEqual(list("just one"), ["just one"]); XCTAssertEqual(list(" , \n"), [])
        XCTAssertEqual(list("paint (red, blue), 1,000 nails, [[Map, two|x, y]], \"a, b\""), ["paint (red, blue)", "1,000 nails", "[[Map, two|x, y]]", "\"a, b\""])
        XCTAssertEqual(list("5\" pipe, glue :(, tape"), ["5\" pipe", "glue :(", "tape"], "half a pair is an ordinary character")
        XCTAssertEqual(list("- [ ] milk, eggs"), ["[ ] milk", "[ ] eggs"]); XCTAssertEqual(list("- [X] a, b"), ["[x] a", "[x] b"])
    }

    func testNothingIsLost() {
        XCTAssertEqual(read("- run this\n\n  ```bash\n  ls -l\n  # not a heading\n  ```\n- next"), "run this{```\nls -l\n# not a heading\n```};next")
        XCTAssertEqual(read("```\nx\n```"), "Code{```\nx\n```}")
        XCTAssertEqual(read("## T\n| a | b |\n|---|---|\n| 1 | 2 |"), "T{| a | b |\n|---|---|\n| 1 | 2 |}")
        XCTAssertEqual(read("- a\n\n```\nnever closed"), "a{```\nnever closed\n```}")
        XCTAssertEqual(read("2 * 3 * 4\n__init__.py and __main__.py"), "2 * 3 * 4;__init__.py and __main__.py")
        XCTAssertEqual(read("2**3 and x ** y"), "2**3 and x ** y")
        // Whatever is pasted can be saved and opened again.
        for text in ["- a\n\n  > quote\n  1. x", "## T\n<b>hi</b>\n| a |", "```\n- x\n```\n- y"] {
            let map = n("M", OutlineText.topics(from: text)), saved = MarkdownCodec.serialize(map)
            XCTAssertNil(MapFileCheck.problem(in: saved), saved); XCTAssertTrue(MarkdownCodec.parse(saved).sameContent(as: map), saved)
        }
    }

    func testMermaid() {
        XCTAssertEqual(read("mindmap\n  root((My map))\n    Origins\n      Long history\n      ::icon(fa fa-book)\n    b[\"Tools & <br/> more\"]:::big\n      ))Bang((\n"), "My map(Origins(Long history),Tools &  more(Bang))".replacingOccurrences(of: "&  more", with: "&   more"))
        let flow = OutlineText.topics(from: "```mermaid\nflowchart TD\n    A[Start] --> B{Is it?}\n    B -->|Yes| C(OK)\n    B -- No --> D[End]\n    C --> D & E\n    %% note\n```")
        XCTAssertEqual(flow.count, 1); let map = flow[0]
        XCTAssertEqual(map.label, "Start"); XCTAssertEqual(map.children[0].label, "Is it?")
        XCTAssertEqual(map.children[0].children.map(\.label), ["Yes: OK"]) ; XCTAssertEqual(map.children[0].children[0].children.map(\.label), ["End", "E"])
        XCTAssertEqual(map.children[0].connections.map(\.label), ["No"], "a second arrow to the same box is a line")
        XCTAssertEqual(read("graph LR\nA-->B-->C\nA-.->D;"), "A(B(C),D)")
        let loop = OutlineText.topics(from: "flowchart LR\nA --> A\nB --> C\nC --> B")
        XCTAssertEqual(loop.map(\.label), ["A", "B"]); XCTAssertEqual(loop[1].children[0].label, "C"); XCTAssertEqual(loop[1].children[0].connections.map(\.target), [loop[1].blockID])
        XCTAssertNil(MermaidMap.read("flowchart TD\nA[Start] ??? B"), "a chart it can't read is not half read")
        XCTAssertTrue(read("```mermaid\nsequenceDiagram\nA->>B: hi\n```").contains("A->>B: hi"))
        XCTAssertEqual(read("- Plan\n\n  ```mermaid\n  graph TD\n  A-->B\n  ```"), "Plan(A(B))")
        XCTAssertEqual(read("```mermaid\ngraph TD\nA-->B\n```\n# P\n```mermaid\nmindmap\n  C\n```\n- after"), "A(B);P(C,after)", "charts keep their place")
        let back = n("Trip \"2\"", [n("[x] a <b> #x", [n("c")]), n("(d)")])
        XCTAssertEqual(MermaidMap.write(back), "mindmap\n  root((\"Trip #quot;2#quot;\"))\n    t2[\"☑ a #lt;b#gt; #35;x\"]\n      t3[\"c\"]\n    t4[\"(d)\"]\n")
        XCTAssertEqual(MermaidMap.read(MermaidMap.write(back)).map { $0.map(outline) }, ["Trip \"2\"(☑ a <b> #x(c),(d))"])
    }

    // MARK: Topics

    func testCopiesKeepTheirOwnLines() {
        var map = n("M", [n("A", [n("a1"), n("a2")]), n("B")])
        let a1 = map.children[0].children[0].id, a2 = map.children[0].children[1].id, b = map.children[1].id
        map.connect(a1, to: a2, label: "in"); map.connect(a1, to: b); map.connect(b, to: a1)
        let copy = map.copies(of: [map.children[0]])
        map.children[1].children += copy
        let ids = map.blockIDs, new = copy[0].children
        XCTAssertEqual(Set(new[0].connections.map { ids[$0.target] }), [new[1].id, b], "inside to the copy, outside to the original")
        XCTAssertEqual(ids[map.children[0].children[0].connections[0].target], a2, "the original is as it was")
        XCTAssertNotEqual(new[0].blockID, map.children[0].children[0].blockID)
        XCTAssertTrue(Set(copy[0].allIDs).isDisjoint(with: map.children[0].allIDs))
        // In another map, lines to topics that aren't there go away.
        let other = n("O").copies(of: [map.children[0]])
        XCTAssertEqual(other[0].children[0].connections.count, 1)
        XCTAssertEqual(map.tops(of: [a1, map.children[0].id, b]).map(\.id), [map.children[0].id, b])
    }

    func testDuplicatingAndMovingTogether() {
        var map = n("M", [n("A", [n("a1")]), n("B", [n("b1")])])
        let a = map.children[0].id, a1 = map.children[0].children[0].id, b = map.children[1].id, b1 = map.children[1].children[0].id
        XCTAssertTrue(map.canMove([a1], under: b)); XCTAssertTrue(map.canMove([a1, b1], under: b)); XCTAssertFalse(map.canMove([a1], under: a), "it's already there")
        XCTAssertFalse(map.canMove([a1, b], under: b1), "not into a branch that moves too"); XCTAssertFalse(map.canMove([a], under: a))
        map.connect(a, to: b)
        let new = map.duplicate([a, b])
        XCTAssertEqual(map.children.map(\.label), ["A", "A", "B", "B"]); XCTAssertEqual(map.children.map(\.id), [a, new[0].id, b, new[1].id])
        let ids = map.blockIDs
        XCTAssertEqual(map.children[0].connections.map { ids[$0.target] }, [b]); XCTAssertEqual(map.children[1].connections.map { ids[$0.target] }, [new[1].id])
    }

    func testTheClipboard() {
        let topic = n("[ ] a [[#^abcd|to]] ^wxyz", [n("b", note: "- n")])
        TopicClipboard.write([topic, n("c")])
        XCTAssertEqual(TopicClipboard.board.string(forType: .string), "- [ ] a\n  - b\n\n    \\- n\n\n- c\n")
        XCTAssertTrue(zip(TopicClipboard.read(), [topic, n("c")]).allSatisfy { $0.sameContent(as: $1) })
        TopicClipboard.write(text: "x\n  y")
        XCTAssertEqual(TopicClipboard.read().map(outline), ["x(y)"])
        TopicClipboard.board.clearContents(); XCTAssertTrue(TopicClipboard.read().isEmpty)
    }

    // MARK: Find and replace

    func testFinding() {
        let map = n("Trip", [n("[ ] Trip to tripoli [[Trip plan|trip]] #trip", note: "A trip."), n("x")]), topic = map.children[0].id
        var f = TextFinder(query: "trip")
        XCTAssertEqual(f.matches(in: map).count, 7); XCTAssertEqual(f.matches(in: map).filter(\.isInLink).count, 2)
        f.wholeWords = true; XCTAssertEqual(f.matches(in: map).count, 6)
        f.matchCase = true; XCTAssertEqual(f.matches(in: map).count, 3)
        XCTAssertEqual(TextFinder(query: "a.b*").matches(in: n("a.b* axb")).count, 1, "the words are not a pattern")
        XCTAssertTrue(TextFinder().matches(in: map).isEmpty)

        var next = map
        f = TextFinder(query: "trip", wholeWords: true)
        XCTAssertEqual(f.replace(f.matches(in: map), with: "$1 tour", in: &next), 4)
        XCTAssertEqual(next.title, "$1 tour"); XCTAssertEqual(next.children[0].title, "[ ] $1 tour to tripoli [[Trip plan|trip]] #$1 tour")
        XCTAssertEqual(next.children[0].note, "A $1 tour."); XCTAssertEqual(next.children[0].id, topic)
        var linked = n("M", [n("old"), n("b")]); linked.connect(linked.children[0].id, to: linked.children[1].id)
        let old = TextFinder(query: "old")
        XCTAssertEqual(old.replace(old.matches(in: linked), with: "", in: &linked), 0, "a topic keeps some words")
        XCTAssertEqual(old.replace(old.matches(in: linked), with: "new", in: &linked), 1)
        XCTAssertEqual(linked.children[0].label, "new"); XCTAssertEqual(linked.children[0].connections.count, 1)
    }

    func testStepsStartAtTheFirstMatch() {
        var s = FindState(); s.move(1, of: 3); XCTAssertEqual(s.place, 0); s.move(1, of: 3); XCTAssertEqual(s.place, 1)
        s.move(1, of: 3); s.move(1, of: 3); XCTAssertEqual(s.place, 0, "around to the start"); s.move(-1, of: 3); XCTAssertEqual(s.place, 2)
        s.move(1, of: 2); XCTAssertEqual(s.place, 0, "fewer matches than before"); s.move(1, of: 0); XCTAssertEqual(s.place, 0)
        s = FindState(); s.move(-1, of: 3); XCTAssertEqual(s.place, 2)
    }

    // MARK: The editor

    private func settle(_ s: TimeInterval = 0.4) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }
    private func show(_ doc: MindMapDocument, _ ui: EditorUIState) -> NSWindow {
        // SwiftUI sends menu commands to the focused view only in the active window. This one says it is, without being shown.
        final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true }; override var canBecomeKey: Bool { true } }
        let window = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui))
        window.layoutIfNeeded(); settle(0.8)
        // A new map starts in the brain dump field. Esc there goes to the map, as it does for a person.
        (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:))); settle()
        XCTAssertFalse(window.firstResponder is NSTextView)
        return window
    }
    private func picture(_ window: NSWindow, _ name: String) throws {
        guard let out = ProcessInfo.processInfo.environment["OUT"], let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    }

    func testEditingSeveralTopics() throws {
        continueAfterFailure = false
        let doc = MindMapDocument(root: n("M", [n("A", [n("a1"), n("a2")]), n("B", [n("b1")]), n("C")])), ui = EditorUIState(), window = show(doc, ui)
        defer { window.contentView = nil }
        let before = doc.root
        func id(_ t: String) -> UUID { var f: UUID?; func v(_ n: MindNode) { if n.title == t { f = n.id }; n.children.forEach(v) }; v(doc.root); return f! }
        /// Goes up from whatever has the keyboard to the first thing that takes the command, as the menu bar does.
        func press(_ s: Selector) -> Bool {
            var r = window.firstResponder
            while let next = r, !next.responds(to: s) { r = next.nextResponder }
            r?.perform(s, with: nil); settle(0.3)
            return r != nil
        }

        ui.selection = id("a1"); settle(); ui.extra = [id("B"), id("b1")]; settle(0.1)
        try picture(window, "several")
        XCTAssertTrue(press(#selector(NSText.copy(_:))), "the Edit menu reaches the map")
        XCTAssertEqual(TopicClipboard.board.string(forType: .string), "- a1\n- B\n  - b1\n")
        XCTAssertEqual(doc.root, before)
        ui.selection = id("C"); settle(); XCTAssertTrue(ui.extra.isEmpty, "a plain selection lets go of the others")
        XCTAssertTrue(press(#selector(NSText.paste(_:))))
        XCTAssertEqual(outline(doc.root), "M(A(a1,a2),B(b1),C(a1,B(b1)))"); XCTAssertEqual(ui.selection, doc.root.children[2].children[0].id); XCTAssertEqual(ui.extra, [doc.root.children[2].children[1].id])
        XCTAssertTrue(press(#selector(NSText.cut(_:)))); XCTAssertEqual(outline(doc.root), "M(A(a1,a2),B(b1),C)"); XCTAssertEqual(ui.selection, id("C"))
        XCTAssertTrue(press(#selector(NSResponder.selectAll(_:)))); XCTAssertEqual(ui.extra.count + 1, 6)
        XCTAssertTrue(press(#selector(NSText.cut(_:)))); XCTAssertEqual(outline(doc.root), "M"); XCTAssertEqual(ui.selection, doc.root.id)
        XCTAssertFalse(window.isVisible)
    }

    func testFindBar() throws {
        let doc = MindMapDocument(root: n("M", [n("A", [n("find me"), n("x")]), n("B", [n("me too", note: "and me")])])), ui = EditorUIState(), window = show(doc, ui)
        defer { window.contentView = nil }
        ui.find = FindState(finder: TextFinder(query: "me"), replacement: "you", showsReplace: true); settle()
        try picture(window, "find")
        XCTAssertFalse(window.isVisible)
    }
}
