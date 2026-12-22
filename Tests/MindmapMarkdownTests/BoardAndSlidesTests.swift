import SwiftUI
import XCTest
@testable import MindmapMarkdown

@MainActor final class BoardAndSlidesTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = [], note: String = "") -> MindNode { MindNode(title: t, children: k, note: note) }
    private func outline(_ n: MindNode) -> String { n.title + (n.children.isEmpty ? "" : "(" + n.children.map(outline).joined(separator: ",") + ")") }
    private lazy var map = n("Launch", [n("To do", [n("[ ] Write the page #web", [n("[x] outline"), n("[ ] pictures")], note: "Keep it short."), n("[ ] Price")]),
                                        n("Doing", [n("Icon")]), n("Done")])
    private func id(_ t: String, in m: MindNode? = nil) -> UUID { var f: UUID?; func v(_ n: MindNode) { if n.label == t { f = n.id }; n.children.forEach(v) }; v(m ?? map); return f! }
    private var look: NodeStyle { Theme(ThemeLibrary.named("signal"), dark: false).look }
    private func shoot(_ v: some View, _ size: CGSize, _ name: String) throws {
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: v); w.layoutIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        let view = w.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png")); XCTAssertFalse(w.isVisible); w.contentView = nil
    }

    // MARK: The board

    func testLayout() throws {
        let l = MindLayout(root: map, style: .board, look: look)
        XCTAssertEqual(l.columns.map(\.id), map.children.map(\.id)); XCTAssertEqual(l.cards.map(\.id), [id("Write the page #web"), id("Price"), id("Icon")])
        XCTAssertEqual(l.nodes.count, 9); XCTAssertEqual(Set(l.columns.map(\.frame.height)).count, 1)
        for i in l.columns.indices.dropFirst() { XCTAssertGreaterThan(l.columns[i].frame.minX, l.columns[i - 1].frame.maxX) }
        let card = l.cards[0].frame
        for t in ["Write the page #web", "outline", "pictures"] { XCTAssertTrue(card.contains(l[id(t)]!.frame), t) }
        for c in l.cards { XCTAssertTrue(l.columns.contains { $0.frame.contains(c.frame) }) }
        for (i, a) in l.nodes.enumerated() { for b in l.nodes[(i + 1)...] { XCTAssertTrue(a.frame.intersection(b.frame).isEmpty, "\(a.label) \(b.label)") } }
        XCTAssertTrue(CGRect(origin: .zero, size: l.size).contains(l.columns.last!.frame))
        // Long words stay inside the card.
        let long = n("M", [n("C", [n("[ ] " + String(repeating: "wordy ", count: 30), [n(String(repeating: "deep ", count: 30))], note: "x")])]), ll = MindLayout(root: long, style: .board, look: look)
for node in ll.nodes where node.depth > 1 { XCTAssertTrue(ll.cards[0].frame.contains(node.frame)) }
        // The worst case: every icon, on every level.
        func deep(_ level: Int) -> MindNode { n("[ ] [[Map|link]] " + String(repeating: "wordy ", count: 12), level == 0 ? [n("[x] z")] : [deep(level - 1)], note: "x") }
        for theme in ThemeLibrary.all {
            let look = Theme(theme, dark: false).look, all = MindLayout(root: n("M", [deep(8)]), style: .board, look: look)
            for node in all.nodes where node.depth > 0 {
                let icons = [node.isDone != nil, !node.links.isEmpty, !node.note.isEmpty].filter { $0 }.count
                let count = node.progress.map { TextMeasure.size($0, font: look.progressFont).width + NodeStyle.gap } ?? 0
                let used = node.textSize.width + CGFloat(icons) * (NodeStyle.checkbox + NodeStyle.gap) + count + look.padding(node.depth).width * 2
                XCTAssertLessThanOrEqual(used, node.frame.width, "\(theme.name), level \(node.depth)")
                XCTAssertTrue(all.columns[0].frame.contains(node.frame))
            }
        }
        XCTAssertTrue(MindLayout(root: n("Empty"), style: .board, look: look).columns.isEmpty)
        try shoot(MapCanvas(layout: l, theme: Theme(ThemeLibrary.named("signal"), dark: false)).background(Color(hex: "#FAFAF8")!), l.size, "board-light")
        try shoot(ZStack { MapCanvas(layout: l, theme: Theme(ThemeLibrary.named("signal"), dark: true), selection: id("Price"), tints: [id("Write the page #web"): .green]) }.background(Color.black), l.size, "board-dark")
    }

    func testWhereADropGoes() {
        let l = MindLayout(root: map, style: .board, look: look)
        func slot(_ p: CGPoint, _ t: String) -> String {
            guard let s = l.slot(at: p, for: id(t), in: map) else { return "-" }
            return map.find(s.parent)!.label + "/" + (s.before.map { map.find($0)!.label } ?? "end")
        }
        let first = l.cards[0].frame, second = l.cards[1].frame, doing = l.columns[1].frame, done = l.columns[2].frame
        XCTAssertEqual(slot(CGPoint(x: first.midX, y: first.minY + 2), "Icon"), "To do/Write the page #web"); XCTAssertEqual(slot(CGPoint(x: first.midX, y: second.minY + 2), "Icon"), "To do/Price")
        XCTAssertEqual(slot(CGPoint(x: first.midX, y: second.maxY + 50), "Icon"), "To do/end"); XCTAssertEqual(slot(CGPoint(x: done.midX, y: done.midY), "Icon"), "Done/end", "an empty column")
        XCTAssertEqual(slot(CGPoint(x: doing.midX, y: doing.minY), "outline"), "Doing/Icon", "part of a card can become one"); XCTAssertEqual(slot(CGPoint(x: done.maxX + 200, y: 0), "Icon"), "-")
        XCTAssertEqual(slot(CGPoint(x: doing.minX + 5, y: doing.minY), "Done"), "Launch/Doing"); XCTAssertEqual(slot(CGPoint(x: done.maxX, y: doing.minY), "To do"), "Launch/end")
        XCTAssertEqual(slot(CGPoint(x: done.maxX + 200, y: doing.midY), "To do"), "-", "a column let go of outside the board stays"); XCTAssertEqual(slot(CGPoint(x: doing.midX, y: doing.maxY + 200), "Icon"), "-")
        // Arrow keys.
        XCTAssertEqual(l.neighbor(of: id("Price"), .right), id("Icon")); XCTAssertEqual(l.neighbor(of: id("Icon"), .right), id("Done")); XCTAssertEqual(l.neighbor(of: id("To do"), .right), id("Doing"))
        XCTAssertNil(l.neighbor(of: id("To do"), .left)); XCTAssertEqual(l.neighbor(of: id("To do"), .down), id("Write the page #web")); XCTAssertNil(l.neighbor(of: id("Price"), .down)); XCTAssertEqual(l.neighbor(of: id("To do"), .up), map.id)
    }

    func testCardsStayInOrder() {
        func after(_ move: [String], _ before: String?, _ parent: String = "Y") -> String {
            var m = n("M", [n("X", [n("a"), n("b")]), n("Y", [n("c"), n("d"), n("e")])])
            m.move(move.map { id($0, in: m) }, under: id(parent, in: m), before: before.map { id($0, in: m) }); return outline(m)
        }
        var folded = map; folded.update(id("Doing")) { $0.collapsed = true }; folded.move([id("Price")], under: id("Doing"), before: nil)
        XCTAssertFalse(folded.find(id("Doing"))!.collapsed); XCTAssertEqual(folded.find(id("Doing"))!.children.map(\.label), ["Icon", "Price"])
        XCTAssertEqual(after(["a", "b"], "c"), "M(X,Y(a,b,c,d,e))"); XCTAssertEqual(after(["a", "b"], nil), "M(X,Y(c,d,e,a,b))"); XCTAssertEqual(after(["a", "d"], "d"), "M(X(b),Y(c,a,d,e))")
        XCTAssertEqual(after(["e"], "c"), "M(X(a,b),Y(e,c,d))"); XCTAssertEqual(after(["c", "e"], "e"), "M(X(a,b),Y(d,c,e))"); XCTAssertEqual(after(["Y"], "X", "M"), "M(Y(c,d,e),X(a,b))")
    }

    func testTheBoardInTheEditor() throws {
        let doc = MindMapDocument(root: map), ui = EditorUIState(); ui.showInbox = true
        doc.suggest([.add(n("Ask Sam"), parent: id("Doing"), before: nil)], client: "Claude", reason: "Someone has to approve it.")
        UserDefaults.standard.register(defaults: ["layoutStyle": "board"]); defer { UserDefaults.standard.register(defaults: ["layoutStyle": "balanced"]) }
        ui.slot = .init(parent: id("Doing"), before: id("Icon"))
        try shoot(ContentView(document: doc, ui: ui), CGSize(width: 1200, height: 700), "board")
    }

    // MARK: Presenting

    func testSlides() {
        let deep = n("M", [n("A", [n("a1", [n("x", [n("y")])]), n("a2")], note: "say this"), n("B"), n("C", [n("c1")]), n("Inbox", [n("later")])])
        /// What can be seen, without what's folded.
        func seen(_ n: MindNode) -> String { n.title + (n.children.isEmpty || n.collapsed ? "" : "(" + n.children.map(seen).joined(separator: ",") + ")") }
        let s = Slide.all(deep)
        XCTAssertEqual(s.map { seen($0.map) }, ["M(A,B,C)", "A(a1(x),a2)", "a1(x(y))", "C(c1)"]); XCTAssertEqual(s[2].above, ["M", "A"]); XCTAssertEqual(s[1].note, "say this")
        XCTAssertTrue(s[1].map.children[0].children[0].collapsed, "shows that there's more")
        XCTAssertEqual(Slide.all(deep, from: deep.children[2].id).map { outline($0.map) }, ["C(c1)"]); XCTAssertEqual(Slide.all(n("One")).count, 1)
        XCTAssertEqual(Slide.all(n("M", [n("a"), n("b", note: "talk")])).map { outline($0.map) }, ["M(a,b)", "b"], "a topic with a note is worth a slide")
        let shown = Slide.all(map, from: id("Write the page #web"))[0]; XCTAssertEqual(shown.note, "Keep it short."); XCTAssertEqual(shown.picture.note, ""); XCTAssertNil(shown.picture.isDone); XCTAssertEqual(shown.picture.children[0].isDone, true)
        let noted = n("M", [n("A", [n("a1", note: "one"), n("a2", [n("x", note: "two")])], note: "all"), n("B", [n("b1", [n("c", [n("d")], note: "own")], note: "mine")])])
        let slides = Slide.all(noted)
        XCTAssertEqual(slides.map(\.title), ["M", "A", "B", "b1"]); XCTAssertEqual(slides.map(\.note), ["", "all\n\na1: one\n\nx: two", "", "mine\n\nc: own"], "every note is on exactly one slide")
        let p = Presentation(s); var ended = false
        func press(_ k: KeyEquivalent) -> Bool { p.handle(k) { ended = true } }
        XCTAssertTrue(press(.leftArrow)); XCTAssertEqual(p.place, 0); XCTAssertTrue(press(.space)); XCTAssertTrue(press(.rightArrow)); XCTAssertEqual(p.place, 2)
        XCTAssertTrue(press(.end)); XCTAssertTrue(press(.space)); XCTAssertEqual(p.place, 3); XCTAssertNil(p.next); XCTAssertTrue(press(.home)); XCTAssertEqual(p.next?.title, "A")
        XCTAssertTrue(press("n")); XCTAssertTrue(p.showsNotes); XCTAssertFalse(press("q")); XCTAssertFalse(ended); XCTAssertTrue(press(.escape)); XCTAssertTrue(ended)
        XCTAssertEqual(SpeakerView.time(65), "1:05"); XCTAssertEqual(SpeakerView.time(3725), "1:02:05")
    }

    func testPresentationPictures() throws {
        let show = Presentation(Slide.all(map)), theme = Theme(ThemeLibrary.named("signal"), dark: false)
        try shoot(PresentationView(show: show, theme: theme, end: {}), CGSize(width: 1200, height: 700), "slide1")
        show.go(to: 1); show.showsNotes = true
        try shoot(PresentationView(show: Presentation(Slide.all(map, from: id("Write the page #web"))), theme: theme, end: {}), CGSize(width: 1200, height: 700), "slide2")
        try shoot(SpeakerView(show: Presentation(Slide.all(map, from: id("Write the page #web")))), CGSize(width: 760, height: 520), "speaker")
    }

    // MARK: Links

    func testLinks() throws {
        var m = map
        let price = id("Price"); m.addLinkID(price); m.addLinkID(price)
        let block = try XCTUnwrap(m.find(price)?.blockID); XCTAssertTrue(block.hasPrefix("link-")); XCTAssertEqual(m.find(price)?.label, "Price")
        let file = URL(fileURLWithPath: "/a b/Müll & (1)+.md"), link = TopicLink(file: file, topic: m.find(price)), url = link.url
        XCTAssertEqual(TopicLink(url), link); XCTAssertFalse(url.absoluteString.contains(where: { " ()+".contains($0) }), url.absoluteString)
        XCTAssertEqual(TopicLink(TopicLink(file: file, topic: nil).url), TopicLink(file: file, topic: nil))
        for bad in ["https://open?file=/a.md", "mindmap-markdown://delete?file=/a.md", "mindmap-markdown://open", "mindmap-markdown://open?file=a.md", "mindmap-markdown://open?file=/etc/hosts"] { XCTAssertNil(TopicLink(URL(string: bad)!), bad) }
        // It survives saving, renaming and moving, and falls back on the words.
        var saved = MarkdownCodec.parse(MarkdownCodec.serialize(m)); XCTAssertEqual(saved.place(id: block, title: nil), [0, 1])
        let same = saved.children[0].children[1].id; saved.update(same) { $0.setLabel("Cost") }; _ = saved.reparent(same, under: saved.children[2].id)
        XCTAssertEqual(saved.place(id: block, title: "Price"), [2, 0]); XCTAssertEqual(saved.place(id: "gone", title: "icon"), [1, 0]); XCTAssertNil(saved.place(id: "gone", title: nil)); XCTAssertNil(saved.place(id: nil, title: "zzz"))
        // Removing a line to it leaves the link working.
        let icon = saved.children[1].children[0].id; saved.connect(icon, to: same); saved.disconnect(icon, block); XCTAssertEqual(saved.find(same)?.blockID, block)
        // A line's own ID becomes one that stays, and one written by hand is never touched.
        var lined = n("M", [n("a"), n("b"), n("c ^my-id")]); let a = lined.children[0].id, b = lined.children[1].id, c = lined.children[2].id
        lined.connect(a, to: b); let made = lined.find(b)!.blockID!; lined.addLinkID(b); let stays = lined.find(b)!.blockID!
        XCTAssertEqual(stays, "link-" + made); XCTAssertEqual(lined.find(a)?.connections.map(\.target), [stays]); lined.disconnect(a, stays); XCTAssertEqual(lined.find(b)?.blockID, stays)
        lined.addLinkID(c); lined.connect(a, to: c); lined.disconnect(a, "my-id"); XCTAssertEqual(lined.find(c)?.blockID, "my-id")
        // Two topics with the same words.
        let twins = n("M", [n("x", [n("Same")]), n("y", [n("Same")])]), second = TopicLink(file: file, topic: twins.children[1].children[0], at: [1, 0])
        XCTAssertEqual(second.at, "2.1"); XCTAssertEqual(TopicLink(second.url), second); XCTAssertEqual(twins.place(id: nil, title: "same", at: "2.1"), [1, 0]); XCTAssertEqual(twins.place(id: nil, title: "same", at: "9.9"), [0, 0]); XCTAssertEqual(twins.place(id: nil, title: "same", at: "2"), [0, 0])
        var other = n("M", [n("a"), n("b")]); other.connect(other.children[0].id, to: other.children[1].id); other.disconnect(other.children[0].id, other.children[1].blockID!); XCTAssertNil(other.children[1].blockID)
    }

    func testLinksToATopicInAnotherMap() {
        let l = MapLink.find(in: "see [[Trip#^link-ab12|Museum]] and [[Trip#Food]] and [[Trip]]")
        XCTAssertEqual(l.map(\.anchor), ["^link-ab12", "Food", ""]); XCTAssertEqual(l.map(\.target), ["Trip", "Trip", "Trip"])
        XCTAssertEqual(MapLink.names(l).map(\.name), ["Museum", "Trip#Food", "Trip"]); XCTAssertEqual(MapLink.names(MapLink.find(in: "[[a]] [[a]]")).count, 1)
        let m = n("Trip", [n("Food"), n("Museum ^link-ab12")])
        XCTAssertEqual(m.place(anchor: "^link-ab12"), [1]); XCTAssertEqual(m.place(anchor: "food"), [0]); XCTAssertNil(m.place(anchor: "")); XCTAssertNil(m.place(anchor: "^nope"))
        XCTAssertTrue(TitleParts("a [[#^k3f9|x]] ^link-ab12").blockID == "link-ab12")
    }

    func testAIAppsGetLinks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("M.md"), text = MarkdownCodec.serialize(map); try text.write(to: file, atomically: true, encoding: .utf8)
        let tools = AITools(); tools.access = { AIAccess(isEnabled: true, abilities: [.read], folder: folder) }; tools.openFiles = { [] }
        let r = try await tools.call(AITools.all.first { $0.name == "get_link" }!, ["map": "M", "topic": "1.2"], client: "T")
        let link = try XCTUnwrap(TopicLink(URL(string: r["url"] as! String)!)); XCTAssertEqual(link.title, "Price"); XCTAssertEqual(map.place(id: link.id, title: link.title), [0, 1])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text, "the map isn't changed")
    }
}
