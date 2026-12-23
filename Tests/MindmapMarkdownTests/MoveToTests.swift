import SwiftUI
import XCTest
@testable import MindmapMarkdown

/// Moving topics by name, and changing tasks from the list, in maps with and without a window.
@MainActor final class MoveToTests: XCTestCase {
    private var folder: URL!
    private var holders: [NSDocument] = []
    private func n(_ t: String, _ k: [MindNode] = []) -> MindNode { MindNode(title: t, children: k) }
    private func outline(_ n: MindNode) -> String { n.title + (n.children.isEmpty ? "" : "(" + n.children.map(outline).joined(separator: ",") + ")") }
    private func settle(_ s: TimeInterval = 0.4) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws {
        for h in holders { h.updateChangeCount(.changeCleared); NSDocumentController.shared.removeDocument(h); h.windowControllers.forEach { $0.window?.contentView = nil } }
        holders = []
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ body: String, top: String = "") throws -> URL {
        let file = folder.appendingPathComponent(name + ".md")
        try "---\ntype: mindmap\n\(top)---\n# \(name)\n\n\(body)".write(to: file, atomically: true, encoding: .utf8)
        return file
    }
    private func saved(_ file: URL) throws -> String { outline(try MapStore.read(file).root) }

    /// A map that counts as open, in a window that's never shown.
    private func open(_ file: URL, edit: Bool = false) throws -> (doc: MindMapDocument, ui: EditorUIState, undo: UndoManager, window: NSWindow) {
        final class Holder: NSDocument { override class var autosavesInPlace: Bool { false } }
        final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true } }
        let map = try MapStore.read(file), doc = MindMapDocument(root: map.root, frontMatter: map.frontMatter), ui = EditorUIState(), holder = Holder()
        let window = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; holder.fileURL = file; holder.addWindowController(NSWindowController(window: window))
        NSDocumentController.shared.addDocument(holder); holders.append(holder)
        if edit { window.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui)); window.layoutIfNeeded(); settle(0.8) }
        OpenMaps.register(doc, window, ui)
        XCTAssertNotNil(OpenMaps.find(file))
        return (doc, ui, holder.undoManager!, window)
    }

    func testPlaces() {
        let a = folder.appendingPathComponent("Trip.md"), b = folder.appendingPathComponent("Work.md")
        let maps = [(file: a, root: n("Japan", [n("Food", [n("Ramen")]), n("Inbox", [n("Food ideas")])])), (file: b, root: n("Work", [n("[ ] Food budget 📅 2026-12-31")]))]
        func titles(_ q: String) -> [String] { BranchMover.places(in: maps, matching: q).map { $0.title + "@" + $0.path.map(String.init).joined(separator: ".") + ":" + $0.detail } }
        let f = folder.lastPathComponent
        XCTAssertEqual(titles(""), ["Trip@:Map in “\(f)”", "Work@:Map in “\(f)”"]); XCTAssertEqual(titles("japan"), ["Trip@:Map in “\(f)”"])
        XCTAssertEqual(titles("FOOD"), ["Food@0:Trip", "Food budget@0:Work"], "not the loose thoughts")
        // A place is found again when it moved, unless another one could be meant.
        let map = n("M", [n("A", [n("Food")]), n("B", [n("Food")]), n("y")]), places = BranchMover.places(in: [(a, map)], matching: "food"), y = BranchMover.places(in: [(a, map)], matching: "y")[0]
        XCTAssertEqual(places.map { $0.find(in: map) }, [[0, 0], [1, 0]]); XCTAssertEqual(y.find(in: n("M", [n("y"), n("A")])), [0]); XCTAssertNil(y.find(in: n("M")))
        XCTAssertNil(places[0].find(in: n("M", [map.children[1], map.children[0]])), "that would be the one under B")
        XCTAssertNil(places[0].find(in: n("M", [n("A"), map.children[1]])), "the one under A is gone")
    }

    func testToAMapThatIsClosed() throws {
        let other = try write("Other", "- Shelf\n  - old ^k3f9ab\n"), here = try write("Here", "- Keep [[#^k3f9ab]]\n- [ ] Move 📅 2026-12-31 ^k3f9ab\n  - in [[#^abcd23]]\n- End ^abcd23\n")
        let map = MindMapDocument(root: try MapStore.read(here).root), undo = UndoManager(), before = map.root
        let shelf = try XCTUnwrap(BranchMover.places(in: [(other, try MapStore.read(other).root)], matching: "shelf").first)
        try BranchMover.move([before.children[1].id], in: map, undo: undo, to: shelf)
        let there = try MapStore.read(other).root
        XCTAssertEqual(there.children[0].children.map(\.label), ["old", "Move"]); XCTAssertEqual(there.children[0].children[1].due?.iso, "2026-12-31")
        XCTAssertEqual(there.children[0].children[1].children.map(\.title), ["in"], "a line to a topic that stayed can't come along")
        XCTAssertNotEqual(there.children[0].children[1].blockID, "k3f9ab", "that ID is taken")
        XCTAssertEqual(map.root.children.map(\.label), ["Keep", "End"]); XCTAssertEqual(map.root.children[0].connections, [])
        undo.undo(); XCTAssertEqual(map.root, before)

        // When it can't be added there, it stays here.
        try "---\ntype: mindmap\n---\n# Other\n\n- Nothing\n".write(to: other, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try BranchMover.move([before.children[1].id], in: map, undo: undo, to: shelf)); XCTAssertEqual(map.root, before); XCTAssertEqual(try saved(other), "Other(Nothing)")
        try "---\ntype: mindmap\n---\n# Other\n\n- Shelf\n\n| a | b |\n|---|---|\n".write(to: other, atomically: true, encoding: .utf8)
        let text = try String(contentsOf: other, encoding: .utf8)
        XCTAssertThrowsError(try BranchMover.move([before.children[1].id], in: map, undo: undo, to: shelf)); XCTAssertEqual(map.root, before); XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), text)
    }

    func testPrivateTopicsStayPrivate() throws {
        let other = try write("Other", "- Shelf\n- Safe #private\n"), hidden = try write("Hidden", "- x\n", top: "ai: false\n")
        let root = n("M", [n("Secret #private", [n("[ ] a"), n("b")]), n("open")]), maps = try [other, hidden].map { ($0, try MapStore.read($0).root) }
        func move(_ path: [Int], _ name: String, in map: MindMapDocument) throws { try BranchMover.move([map.root[path: path].id], in: map, undo: nil, to: try XCTUnwrap(BranchMover.places(in: maps, matching: name).first)) }
        let map = MindMapDocument(root: root)
        try move([0, 0], "shelf", in: map); try move([0, 0], "safe", in: map); try move([1], "shelf", in: map)
        XCTAssertEqual(try saved(other), "Other(Shelf([ ] a #private,open),Safe #private(b))")
        let all = MindMapDocument(root: n("M", [n("c"), n("d")]), frontMatter: try MapStore.read(hidden).frontMatter)
        try move([0], "hidden", in: all); try move([0], "other", in: all)
        XCTAssertEqual(try saved(hidden), "Hidden(x,c)"); XCTAssertTrue(try saved(other).hasSuffix(",d #private)"))
    }

    func testToAMapThatIsOpen() throws {
        let other = try write("Other", "- Shelf\n"), there = try open(other), map = MindMapDocument(root: n("M", [n("a"), n("b", [n("c")])])), ids = map.root.children.map(\.id)
        there.doc.apply("", undo: nil) { $0.children[0].children.append(MindNode(title: "not saved yet")) }
        try BranchMover.move(ids, in: map, undo: nil, to: XCTUnwrap(BranchMover.places(in: [(other, there.doc.root)], matching: "shelf").first))
        XCTAssertEqual(outline(there.doc.root), "Other(Shelf(not saved yet,a,b(c)))"); XCTAssertEqual(outline(map.root), "M"); XCTAssertEqual(try saved(other), "Other(Shelf)", "its window saves it")
        there.undo.undo(); XCTAssertEqual(outline(there.doc.root), "Other(Shelf(not saved yet))")
    }

    func testFromTheKeyboard() throws {
        let other = try write("Other", "- Shelf\n"), here = try write("Here", "- Alpha\n  - one\n  - two\n- Beta\n  - deep\n    - Gamma\n")
        let e = try open(here, edit: true), root = e.doc.root
        func field(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable && $0.placeholderAttributedString?.string.hasPrefix("Move") == true ? $0 : nil } ?? v.subviews.lazy.compactMap(field).first }
        func send(_ words: String) throws {
            let f = try XCTUnwrap(field(e.window.contentView!)), editor = try XCTUnwrap(f.currentEditor() as? NSTextView)
            editor.insertText(words, replacementRange: editor.selectedRange()); settle(); editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); settle()
        }
        func ask(_ ids: [UUID]) { e.ui.selection = ids[0]; settle(); e.ui.extra = Set(ids.dropFirst()); settle(); e.ui.paletteQuery = ""; e.ui.showPalette = true; e.ui.moving = ids; settle(0.6) }
        e.ui.window = e.window
        ask([root.children[0].children[0].id, root.children[0].children[1].id])
        if let out = ProcessInfo.processInfo.environment["OUT"] {
            let v = e.window.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/moveto.png"))
        }
        try send("gamma")
        XCTAssertEqual(outline(e.doc.root), "Here(Alpha,Beta(deep(Gamma(one,two))))"); XCTAssertFalse(e.ui.showPalette); XCTAssertNil(e.ui.moving); XCTAssertEqual(e.ui.selection, root.children[0].children[0].id)
        // It isn't offered to go inside itself.
        ask([root.children[1].id]); try send("deep"); XCTAssertEqual(outline(e.doc.root), "Here(Alpha,Beta(deep(Gamma(one,two))))")
        // To another map, by its name.
        ask([root.children[0].id]); try send("shelf"); XCTAssertEqual(outline(e.doc.root), "Here(Beta(deep(Gamma(one,two))))"); XCTAssertEqual(try saved(other), "Other(Shelf(Alpha))")
        XCTAssertEqual(e.ui.selection, root.id); XCTAssertFalse(e.window.isVisible)
    }

    func testTypingADateInTheEditor() throws {
        let e = try open(try write("Here", "- Alpha\n"), edit: true), id = e.doc.root.children[0].id
        func rename(_ id: UUID, _ words: String) throws {
            e.ui.selection = id; settle(0.2); e.ui.editText = words; e.ui.editing = id; settle(0.6)
            let editor = try XCTUnwrap(e.window.firstResponder as? NSTextView); editor.doCommand(by: #selector(NSResponder.insertNewline(_:))); settle(0.3)
        }
        try rename(id, "Pay rent @tomorrow"); XCTAssertEqual(e.doc.root.children[0].title, "[ ] Pay rent 📅 " + DueDate.today.adding(.day, 1).iso)
        try rename(e.doc.root.id, "Plan @friday"); XCTAssertEqual(e.doc.root.title, "Plan @friday", "the center is a name")
    }

    // MARK: The list of tasks

    func testCheckingOffTasks() async throws {
        let a = try write("A", "- [ ] one\n- [ ] two 📅 2026-12-31\n"), b = try write("B", "- [ ] three\n"), there = try open(b)
        let model = OpenTasksModel(); model.refresh(near: a); await model.finish()
        func state() -> [String] { model.groups.map { g in g.name + ": " + g.items.map(\.topic.title).joined(separator: ", ") } }
        func item(_ t: String) -> OpenTasks.Item { model.items.first { $0.topic.shown == t }! }
        let dated = state()[0].components(separatedBy: ":")[0]
        XCTAssertEqual(state(), ["\(dated): [ ] two 📅 2026-12-31", "A: [ ] one", "B: [ ] three"])
        model.toggle(item("one")); model.toggle(item("one")); await model.finish(); XCTAssertEqual(try saved(a), "A([ ] one,[ ] two 📅 2026-12-31)", "the second click takes back the first")
        model.toggle(item("one")); model.toggle(item("three")); await model.finish()
        XCTAssertNil(model.problem); XCTAssertEqual(try saved(a), "A([x] one,[ ] two 📅 2026-12-31)"); XCTAssertEqual(outline(there.doc.root), "B([x] three)"); XCTAssertEqual(try saved(b), "B([ ] three)")
        XCTAssertEqual(state(), ["\(dated): [ ] two 📅 2026-12-31", "A: [x] one", "B: [x] three"], "they stay, to be able to change your mind")
        there.undo.undo(); XCTAssertEqual(outline(there.doc.root), "B([ ] three)")
        model.toggle(item("one")); model.change(item("two"), .due(.today)); await model.finish()
        XCTAssertEqual(try saved(a), "A([ ] one,[ ] two 📅 \(DueDate.today.iso))"); XCTAssertEqual(state().first, "Today: [ ] two 📅 \(DueDate.today.iso)")
        model.toggle(item("one")); await model.finish(); model.startOver(); await model.finish(); XCTAssertFalse(state().contains { $0.contains("one") })
        // If the file changed in the meantime, another task isn't changed by mistake.
        let old = item("two"); try "---\ntype: mindmap\n---\n# A\n\n- [ ] new\n- [ ] other\n".write(to: a, atomically: true, encoding: .utf8)
        model.toggle(old); await model.finish(); XCTAssertNotNil(model.problem); XCTAssertEqual(try saved(a), "A([ ] new,[ ] other)")
    }

    func testByDay() {
        let today = DueDate(iso: "2026-12-23")!, f = folder.appendingPathComponent("T.md"), g = folder.appendingPathComponent("S.md")
        let maps = [(file: f, root: n("T", [n("[ ] later 📅 2027-01-05"), n("[ ] now 📅 2026-12-23"), n("[ ] week 📅 2026-12-30"), n("[ ] soon 📅 2026-12-24"), n("[ ] none"), n("idea 📅 2026-12-23"), n("[x] did 📅 2026-12-01")])), (file: g, root: n("S", [n("[ ] late 📅 2026-12-20"), n("[ ] now too 📅 2026-12-23")]))]
        func list(_ q: String = "", _ kept: Set<String> = []) -> [String] { OpenTasks.groups(in: maps, matching: q, today: today, keeping: kept).map { $0.name + ": " + $0.items.map(\.topic.shown).joined(separator: ", ") } }
        XCTAssertEqual(list(), ["Overdue: late", "Today: now too, now", "Next 7 Days: soon, week", "Later: later", "T: none"])
        XCTAssertEqual(list("today"), ["Today: now too, now"]); XCTAssertEqual(list("2027-01"), ["Later: later"]); XCTAssertEqual(list("s"), ["Overdue: late", "Today: now too", "Next 7 Days: soon"])
        XCTAssertEqual(list("did", [f.path + "\ndid"]), ["Overdue: did"])
        // Of two that say the same, only the one just marked done stays.
        let same = n("M", [n("[x] x"), n("[ ] x")]), kept = try! XCTUnwrap(OpenTasks.groups(in: [(f, same)]).first?.items.first?.key)
        XCTAssertEqual(OpenTasks.groups(in: [(f, n("M", [n("[x] x"), n("[x] x")]))], keeping: [kept]).flatMap(\.items).map(\.path), [[1]])
        let twins = n("M", [n("[ ] x"), n("[ ] x"), n("[x] y"), n("[ ] y")]), items = OpenTasks.groups(in: [(f, twins)]).flatMap(\.items)
        XCTAssertEqual(OpenTasks.place(of: items[1], in: twins), [1]); XCTAssertNil(OpenTasks.place(of: items[1], in: n("M", [n("[ ] x"), n("z", [n("[ ] x")])])), "either could be meant")
        let notes = [MindNode(title: "[ ] x", note: "first"), MindNode(title: "[ ] x", note: "second")], listed = OpenTasks.groups(in: [(f, n("M", notes))]).flatMap(\.items)
        XCTAssertEqual(OpenTasks.place(of: listed[0], in: n("M", notes)), [0]); XCTAssertNil(OpenTasks.place(of: listed[0], in: n("M", notes.reversed())), "that would be the other one")
        XCTAssertNil(OpenTasks.place(of: listed[0], in: n("M", [notes[1]])), "the first is gone")
        XCTAssertEqual(OpenTasks.place(of: items[2], in: n("M", [n("[x] y"), n("[ ] y")])), [1], "not the one that's done")
    }
}
