import XCTest
@testable import MindmapMarkdown

final class NoteTests: XCTestCase {
    private let top = "---\ntype: mindmap\n---\n\n"

    func testNotesAreParagraphsUnderTheirTopic() {
        let map = MindNode(title: "M", children: [
            MindNode(title: "A", children: [
                MindNode(title: "[ ] a", children: [MindNode(title: "deep", note: "under deep")], note: "first\nsecond\n\nthird"),
                MindNode(title: "b"),
            ], note: "about A"),
            MindNode(title: "B"),
        ], note: "about M")
        let saved = MarkdownCodec.serialize(map)
        let body = """
        # M

        about M

        ## A

        about A

        - [ ] a

          first
          second

          third

          - deep

            under deep

        - b

        ## B

        """
        XCTAssertTrue(saved.hasSuffix(body), saved)
        XCTAssertNil(MapFileCheck.problem(in: saved))
        XCTAssertEqual(shape(MarkdownCodec.parse(saved)), shape(map))
    }

    func testNoteLinesThatLookLikeMarkdownStayInTheNote() {
        let lines = ["- x", "* x", "+", "# x", "1. x", "12) x", "1\\. x", "1\\\\. x", "123456789. x", "1234567890. x", "> x", "| a |", "```", "~~~", "---", "===", "***", "* * *",
                     "<!-- x -->", "<b>", "\\- x", "\\\\- x", "\\", "\\x", "[ ] x", "1.5 x", "#tag", "-x", "2026-12-21", "a - b", "$x$"]
        for line in lines {
            let map = MindNode(title: "M", children: [MindNode(title: "A", note: "before\n\(line)\nafter"), MindNode(title: "B", note: line)], note: line)
            let saved = MarkdownCodec.serialize(map)
            XCTAssertNil(MapFileCheck.problem(in: saved), "\(line)\n\(saved)")
            XCTAssertEqual(shape(MarkdownCodec.parse(saved)), shape(map), "\(line)\n\(saved)")
        }
        XCTAssertEqual(NoteText.escape("plain - text"), "plain - text")
        XCTAssertEqual(NoteText.unescape("\\[x\\]"), "\\[x\\]", "other backslashes are left alone")
    }

    func testTextThatCannotBeANoteIsRefused() {
        func check(_ body: String) -> [String] {
            if case .unsupported(let kinds)? = MapFileCheck.problem(in: top + body) { return kinds }
            return []
        }
        XCTAssertEqual(check("# M\nright below\n\n## A\n\ntext\n\n- a\n\n  note\n  - b\n"), [])
        XCTAssertEqual(check("intro\n\n# M\n"), ["text above the title"])
        XCTAssertEqual(check("# M\n\n- a\n\nafter\n"), ["text after a list"])
        XCTAssertEqual(check("# M\n\n- a\n  - b\n\n  after b\n"), ["text after a list"])
        XCTAssertEqual(check("# M\n\n- a\n  wrapped\n"), ["wrapped lines"])
        XCTAssertEqual(check("# M\n\nTitle\n===\n"), ["underlined headings"])
        XCTAssertEqual(check("# M\n\n<div>\n"), ["HTML"])
        XCTAssertEqual(check("# M\n\n- a\n\n      code\n"), ["indented code"])
        XCTAssertEqual(check("# M\n\n    code\n"), ["indented code"])
    }

    // MARK: Random maps and files

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private func shape(_ n: MindNode) -> String {
        "(\(n.title)|\(n.note)|\(n.children.map(shape).joined()))"
    }

    func testAnyMapReopensExactly() {
        var rng = Seeded(state: 7)
        let bits = ["a", "- b", "#", "# c", "1. d", "[ ] e", "---", "```", "| f |", "> g", "\\", "\\- h", "C#", "===", "<!-- i -->", "* * *", "é 🍜", "[[j]]", "#k", "1\\. l", "~~~", "+", "^abcd1", "[[#^abcd1]]", "[[#^zz99|why]]", "x ^2"]
        func text(_ max: Int) -> String { (0..<Int.random(in: 1...max, using: &rng)).map { _ in bits.randomElement(using: &rng)! }.joined(separator: " ") }
        func note() -> String {
            guard Int.random(in: 0..<2, using: &rng) == 0 else { return "" }
            return NoteText.tidy((0..<Int.random(in: 1...4, using: &rng)).map { _ in Bool.random(using: &rng) ? text(2) : "" }.joined(separator: "\n"))
        }
        func node(_ depth: Int) -> MindNode {
            let kids = depth > 4 ? 0 : Int.random(in: 0...3, using: &rng)
            return MindNode(title: text(3), children: (0..<kids).map { _ in node(depth + 1) }, note: note())
        }
        for _ in 0..<1500 {
            let map = node(0), saved = MarkdownCodec.serialize(map)
            if let problem = MapFileCheck.problem(in: saved) { return XCTFail("\(problem)\n\(saved)") }
            let again = MarkdownCodec.parse(saved)
            if shape(again) != shape(map) { return XCTFail("changed\n\(saved)\n\(shape(map))\n\(shape(again))") }
        }
    }

    func testAnyFileThatOpensKeepsItsWordsInOrder() {
        var rng = Seeded(state: 11), opened = 0
        let starts = ["", "", "", "- ", "- ", "* ", "+ ", "# ", "## ", "### ", "#### ", "1. ", "1234567890. ", "> ", "| ", "```", "---", "===", "<b>", "\\- ", "- [ ] "]
        let indents = ["", "", "", "  ", "  ", "    ", "      ", "\t", " ", "   "]
        func words(_ s: String) -> [String] {
            s.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        for _ in 0..<40000 {
            var n = 0
            let body = (0..<Int.random(in: 1...9, using: &rng)).map { _ -> String in
                if Int.random(in: 0..<3, using: &rng) == 0 { return "" }
                n += 1
                return indents.randomElement(using: &rng)! + starts.randomElement(using: &rng)! + "w\(n)"
            }.joined(separator: "\n")
            let file = top + "# Title\n" + body + "\n"
            guard MapFileCheck.problem(in: file) == nil else { continue }
            opened += 1
            let saved = MarkdownCodec.serialize(MarkdownCodec.parse(file))
            let after = String(saved[saved.range(of: "\n---\n")!.upperBound...])
            if words("Title\n" + body) != words(after) { return XCTFail("lost or moved words\n\(file)\n=>\n\(after)") }
            if MapFileCheck.problem(in: saved) != nil { return XCTFail("won't reopen\n\(saved)") }
            if MarkdownCodec.serialize(MarkdownCodec.parse(saved)) != saved { return XCTFail("not stable\n\(file)\n=>\n\(saved)") }
        }
        XCTAssertGreaterThan(opened, 3000)
    }

    // MARK: Branch edits

    func testSplitAndMerge() {
        var map = MindNode(title: "M", children: [MindNode(title: "[x] one two", children: [MindNode(title: "kid")], note: "n1"), MindNode(title: "last")])
        let id = map.children[0].id
        let second = map.split(id, first: "one", rest: "two")
        XCTAssertEqual(map.children.map(\.title), ["[x] one", "[x] two", "last"])
        XCTAssertEqual(map.children[1].id, second)
        XCTAssertEqual(map.children[0].children.count, 1); XCTAssertEqual(map.children[0].note, "n1")
        map.children[1].note = "n2"; map.children[1].setDone(false); map.children[1].children = [MindNode(title: "kid 2")]
        map.mergeWithNext(id)
        XCTAssertEqual(map.children.map(\.title), ["[ ] one two", "last"])
        XCTAssertEqual(map.children[0].note, "n1\n\nn2")
        XCTAssertEqual(map.children[0].children.map(\.title), ["kid", "kid 2"])
        let before = map
        map.mergeWithNext(map.children[1].id); map.mergeWithNext(map.id)
        XCTAssertNil(map.split(map.id, first: "a", rest: "b")); XCTAssertNil(map.split(id, first: "", rest: "b"))
        XCTAssertEqual(map, before, "nothing after it, or the center: no change")
    }

    func testFoldToLevel() {
        var map = MindNode(title: "0", children: [MindNode(title: "1", children: [MindNode(title: "2", children: [MindNode(title: "3")])]), MindNode(title: "leaf")])
        func visible() -> Int { MindLayout(root: map, style: .outline, look: NodeStyle(ThemeLibrary.named("signal"))).nodes.count }
        map.fold(toLevel: 1); XCTAssertEqual(visible(), 3); XCTAssertFalse(map.children[1].collapsed)
        map.fold(toLevel: 2); XCTAssertEqual(visible(), 4)
        map.fold(toLevel: nil); XCTAssertEqual(visible(), 5)
    }
}
