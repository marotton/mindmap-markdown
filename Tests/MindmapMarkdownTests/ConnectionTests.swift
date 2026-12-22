import SwiftUI
import XCTest
@testable import MindmapMarkdown

@MainActor final class ConnectionTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = [], note: String = "") -> MindNode { MindNode(title: t, children: k, note: note) }

    func testTitlesKeepTheirParts() {
        let p = TitleParts("[x] Buy paint #buy [[#^aaaa1]] [[#^bbbb2|needs it]] ^cccc3")
        XCTAssertEqual(p.done, true); XCTAssertEqual(p.words, "Buy paint #buy"); XCTAssertEqual(p.blockID, "cccc3")
        XCTAssertEqual(p.connections, [Connection(target: "aaaa1"), Connection(target: "bbbb2", label: "needs it")])
        XCTAssertEqual(p.title, "[x] Buy paint #buy [[#^aaaa1]] [[#^bbbb2|needs it]] ^cccc3")
        for plain in ["x ^2", "a^bcde", "2 ^ 3", "^abcd", "[[#^abc]]", "[[#^aaaa1]]", "[ ] [[#^aaaa1|x]]", "[[#^aaaa1]] then words", "a ^aaaa1 b", "", "[ ] ", "C# ^"] {
            let q = TitleParts(plain)
            XCTAssertNil(q.blockID, plain); XCTAssertEqual(q.connections, [], plain); XCTAssertEqual(q.title, plain, plain)
        }
        var node = n("[ ] old [[#^aaaa1]] ^cccc3")
        node.setLabel("new words"); XCTAssertEqual(node.title, "[ ] new words [[#^aaaa1]] ^cccc3")
        node.setDone(nil); XCTAssertEqual(node.title, "new words [[#^aaaa1]] ^cccc3"); XCTAssertEqual(node.shown, "new words"); XCTAssertEqual(node.links, [])
    }

    func testConnectingRenamingAndRemoving() {
        var map = n("M", [n("A", [n("a")]), n("B")])
        let a = map.children[0].children[0].id, b = map.children[1].id
        XCTAssertTrue(map.connect(a, to: b, label: "be]cause |x"))
        let id = map.children[1].blockID!
        XCTAssertEqual(map.children[0].children[0].title, "a [[#^\(id)|be cause x]]"); XCTAssertEqual(id.count, 6)
        XCTAssertTrue(map.connect(a, to: b)); XCTAssertEqual(map.children[0].children[0].title, "a [[#^\(id)]]", "one line, not two")
        XCTAssertFalse(map.connect(a, to: a)); XCTAssertFalse(map.connect(a, to: UUID()))
        let again = MarkdownCodec.parse(MarkdownCodec.serialize(map))
        XCTAssertNil(MapFileCheck.problem(in: MarkdownCodec.serialize(map)))
        let lines = MindLayout(root: again, style: .balanced, look: NodeStyle(ThemeLibrary.named("signal"))).lines
        XCTAssertEqual(lines.count, 1); XCTAssertEqual(lines[0].from, again.children[0].children[0].id)
        map.disconnect(a, id)
        XCTAssertEqual(map.children[0].children[0].title, "a"); XCTAssertEqual(map.children[1].title, "B", "the unused ID goes too")
    }

    func testLinesFollowFoldingDeletingAndMerging() {
        let doc = MindMapDocument(root: n("M", [n("A", [n("a")]), n("B"), n("C")]))
        let A = doc.root.children[0].id, a = doc.root.children[0].children[0].id, B = doc.root.children[1].id, C = doc.root.children[2].id
        doc.apply("", undo: nil) { $0.connect(a, to: B); $0.connect(C, to: a); $0.connect(A, to: a) }
        func lines() -> [MindLayout.Line] { MindLayout(root: doc.root, style: .topDown, look: NodeStyle(ThemeLibrary.named("signal"))).lines }
        XCTAssertEqual(lines().count, 3)
        doc.apply("", undo: nil) { $0.update(A) { $0.collapsed = true } }
        XCTAssertEqual(Set(lines().map { [$0.from, $0.to] }), [[A, B], [C, A]], "they lead to the folded branch, and not from it to itself")
        // Merging B with C: the line from C now starts at the joined topic, and the one to B still arrives.
        doc.apply("", undo: nil) { $0.mergeWithNext(B) }
        XCTAssertEqual(Set(lines().map { [$0.from, $0.to] }), [[A, B], [B, A]])
        doc.apply("", undo: nil) { _ = $0.remove(a) }
        XCTAssertEqual(doc.root.children[1].connections, []); XCTAssertEqual(doc.root.children[0].title, "A")
    }

    func testMergingTwoTopicsThatBothHaveLines() {
        var map = n("M", [n("one ^aaaa1"), n("two [[#^aaaa1]] ^bbbb2", [n("k [[#^bbbb2]]", [n("deep [[#^bbbb2|so]]")])]), n("x [[#^aaaa1]] [[#^bbbb2|why]]"), n("y [[#^bbbb2]]")])
        map.mergeWithNext(map.children[0].id)
        XCTAssertEqual(map.children.map(\.title), ["one two ^aaaa1", "x [[#^aaaa1]]", "y [[#^aaaa1]]"])
        XCTAssertEqual(map.children[0].children[0].title, "k [[#^aaaa1]]"); XCTAssertEqual(map.children[0].children[0].children[0].title, "deep [[#^aaaa1|so]]")
    }

    func testLinksThatWereAlreadyBrokenAreLeftAlone() {
        let doc = MindMapDocument(root: n("M", [n("A [[#^gone1]]"), n("B")]))
        doc.apply("", undo: nil) { $0.children[1].title = "C" }
        XCTAssertEqual(doc.root.children[0].title, "A [[#^gone1]]")
        XCTAssertEqual(MindLayout(root: doc.root, style: .right, look: NodeStyle(ThemeLibrary.named("signal"))).lines, [])
    }

    // MARK: Moving a branch

    func testMovingABranchToItsOwnMap() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("maps/sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vault) }
        let here = vault.appendingPathComponent("maps/Main.md")
        try MapOpener.write(n("Main"), to: here)
        let undo = UndoManager()
        let doc = MindMapDocument(root: n("Main", [
            n("[ ] Garage: phase 1 #home [[#^outer]] ^garag", [n("Bench [[#^light]]"), n("Lights ^light")], note: "about it"), n("Other [[#^garag]] ^outer"), n("Third")]))
        let id = doc.root.children[0].id, before = doc.root
        let name = MindNode.fileName(for: doc.root.children[0].label); XCTAssertEqual(name, "Garage phase 1")
        let file = vault.appendingPathComponent("maps/\(name).md")
        try BranchMover.move(id, in: doc, undo: undo, to: file, from: here, library: vault)
        let made = try MapStore.read(file).root
        XCTAssertEqual(made.title, "Garage: phase 1 #home ^garag"); XCTAssertEqual(made.note, "about it")
        XCTAssertEqual(made.children.map(\.title), ["Bench [[#^light]]", "Lights ^light"], "lines inside the branch stay")
        XCTAssertEqual(doc.root.children[0].title, "[ ] [[Garage phase 1]] #home [[#^outer]] ^garag")
        XCTAssertEqual(doc.root.children[0].children.count, 0); XCTAssertEqual(doc.root.children[0].note, "")
        XCTAssertEqual(doc.root.children[1].title, "Other [[#^garag]] ^outer", "lines to the topic left behind still work")
        let link = doc.root.children[0].links[0], files = MapLibrary.markdownFiles(in: vault)
        XCTAssertEqual(link.resolve(from: here, in: files)?.resolvingSymlinksInPath().path, file.path)
        undo.undo(); XCTAssertEqual(doc.root, before)

        // A name that another map nearby has: the link uses the path. An existing file is never replaced.
        try MapOpener.write(n("near"), to: vault.appendingPathComponent("maps/Third.md"))
        let third = doc.root.children[2].id
        XCTAssertThrowsError(try BranchMover.move(third, in: doc, undo: nil, to: vault.appendingPathComponent("maps/Third.md"), from: here, library: vault))
        try BranchMover.move(third, in: doc, undo: nil, to: vault.appendingPathComponent("maps/sub/Third.md"), from: here, library: vault)
        XCTAssertEqual(doc.root.children[2].title, "[[maps/sub/Third|Third]]")

        // Somewhere links can't reach: nothing changes, and no stray file is left.
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).md"), now = doc.root
        XCTAssertThrowsError(try BranchMover.move(doc.root.children[1].id, in: doc, undo: nil, to: outside, from: here, library: vault))
        XCTAssertEqual(doc.root, now); XCTAssertFalse(FileManager.default.fileExists(atPath: outside.path))
    }

    func testFileNamesForBranches() {
        for (words, name) in [("a/b: c", "a b c"), ("[[Kyoto|the map]] #x", "the map"), ("#tag", "Branch"), ("C# notes", "C notes"), (".hidden", "hidden"), ("x | y ^ z", "x y z")] {
            XCTAssertEqual(MindNode.fileName(for: words), name)
        }
    }
}
