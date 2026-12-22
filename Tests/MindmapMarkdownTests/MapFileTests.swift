import XCTest
@testable import MindmapMarkdown

final class MapFileTests: XCTestCase {
    private let top = "---\ntype: mindmap\n---\n\n"
    private func check(_ body: String) -> MapFileCheck.Problem? { MapFileCheck.problem(in: top + body) }

    func testOnlyMarkedFilesOpen() {
        XCTAssertEqual(MapFileCheck.problem(in: "# Note\n\n- a\n"), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: ""), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: "---\ntype: project\n---\n# Note\n"), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: "---\ntype: mindmap\n# never closed\n"), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: "---\nmeta:\n  type: mindmap\n---\n# Note\n"), .notMarkedAsMap)
        XCTAssertEqual(MapFileCheck.problem(in: "# Note\n\ntype: mindmap\n"), .notMarkedAsMap)
    }

    func testMarkerSpellings() {
        for line in ["type: mindmap", "type: \"mindmap\"", "type: 'mindmap'", "Type:  Mindmap ", "type: mindmap # a map"] {
            XCTAssertNil(MapFileCheck.problem(in: "---\ntags: [a]\n\(line)\n---\n# Map\n- a\n"), line)
        }
        XCTAssertNil(MapFileCheck.problem(in: "---\r\ntype: mindmap\r\n---\r\n# Map\r\n\r\n- a\r\n"))
    }

    func testContentThatWouldBeLostIsRefused() {
        XCTAssertEqual(check("# M\n\n```swift\n- not a topic\n```\n"), .unsupported(["code blocks"]))
        XCTAssertEqual(check("# M\n\n| A | B |\n|---|---|\n"), .unsupported(["tables"]))
        XCTAssertEqual(check("# M\n\n<!-- note -->\n"), .unsupported(["comments"]))
        XCTAssertNil(check("# M\n\n-\n"), "an empty bullet")
        XCTAssertEqual(check("# M\n\n> said\n"), .unsupported(["quotes"]))
        XCTAssertEqual(check("# M\n\n1. first\n"), .unsupported(["numbered lists"]))
        XCTAssertEqual(check("# M\n\n- a\n\n---\n\n* * *\n"), .unsupported(["divider lines"]))
        XCTAssertEqual(check("# M\n\nIntro.\n\n- a\n  more\n"), .unsupported(["wrapped lines"]))
        XCTAssertEqual(check("# M\n\n> a\n\n~~~\nx\n~~~\n"), .unsupported(["quotes", "code blocks"]))
    }

    func testIndentedCodeIsNotABullet() {
        XCTAssertEqual(check("# M\n\n    - code\n"), .unsupported(["indented code"]))
        XCTAssertEqual(check("# M\n\n\t- code\n"), .unsupported(["indented code"]))
        XCTAssertEqual(check("# M\n\n- a\n\n## B\n\n    - code\n"), .unsupported(["indented code"]))
        XCTAssertEqual(check("# M\n\n- a\n\n      - code\n"), .unsupported(["indented code"]))
        XCTAssertEqual(check("# M\n\n-     code\n"), .unsupported(["indented code"]))
    }

    func testNestedBulletsOpenWithAnyUsualIndent() {
        for unit in ["  ", "   ", "    ", "\t"] {
            let body = "# M\n\n- a\n\(unit)- b\n\(unit)\(unit)- c\n\n\(unit)- d\n- e\n"
            XCTAssertNil(check(body), body)
        }
    }

    func testErrorNamesFileAndContent() {
        let error = MapFileCheck.error(for: .unsupported(["tables"]), fileName: "plan.md")
        XCTAssertTrue(error.localizedDescription.contains("plan.md"))
        XCTAssertTrue(error.localizedDescription.contains("tables"))
    }

    func testTasksSurviveSaving() {
        let body = "# M\n\n## Branch\n\n- [ ] open\n  - child\n- [x] done\n\n## Other\n\n- a\n"
        let saved = MarkdownCodec.serialize(MarkdownCodec.parse(top + body))
        XCTAssertTrue(saved.hasSuffix(body), saved)
        let direct = MarkdownCodec.serialize(MarkdownCodec.parse(top + "# M\n\n- [ ] open\n  - child\n"))
        XCTAssertTrue(direct.hasSuffix("# M\n\n- [ ] open\n  - child\n"), direct)
    }

    /// Whatever someone types as a title, the app must be able to reopen its own file.
    func testAppAlwaysReopensWhatItSaves() {
        let odd = ["", "```", "| a | b |", "<!-- x -->", "1. one", "> q", "---", "[ ] task", "# hash", "C#", "- dash", "a: b"]
        for title in odd {
            let map = MindNode(title: title, children: [
                MindNode(title: title, children: [MindNode(title: title, children: [MindNode(title: title)])]),
                MindNode(title: "plain"),
            ])
            let saved = MarkdownCodec.serialize(map)
            XCTAssertNil(MapFileCheck.problem(in: saved), "\(title)\n\(saved)")
            XCTAssertEqual(MarkdownCodec.serialize(MarkdownCodec.parse(saved)), saved, title)
        }
    }

    func testLineBreaksOfEveryKind() {
        for (name, mark) in [("vertical tab", "\u{b}"), ("form feed", "\u{c}"), ("return", "\r"), ("next line", "\u{85}"), ("line", "\u{2028}"), ("paragraph", "\u{2029}"), ("both", "\r\n")] {
            for title in ["first\(mark)second", "first\(mark)- second"] {
                let saved = MarkdownCodec.serialize(MindNode(title: title, children: [MindNode(title: title, children: [MindNode(title: title)]), MindNode(title: title)]))
                XCTAssertNil(MapFileCheck.problem(in: saved), name)
                let wanted = title.replacingOccurrences(of: mark, with: " "), again = MarkdownCodec.parse(saved)
                XCTAssertEqual([again.title, again.children[0].title, again.children[0].children[0].title], [wanted, wanted, wanted], name)
            }
            XCTAssertEqual(OutlineText.topics(from: "a\(mark)b").map(\.title), ["a", "b"], name)
        }
    }

    func testWindowsLineEndings() {
        let text = "---\ntype: mindmap\ntags:\n  - x\naliases: [y]\ncreated: 2026-01-02\n---\n\n# M\n\n## A\n\nline one\nline two\n\n- b\n", crlf = text.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(FrontMatter.parse(crlf), FrontMatter.parse(text)); XCTAssertEqual(MarkdownCodec.parse(crlf).children[0].note, "line one\nline two")
        XCTAssertEqual(MarkdownCodec.serialize(MarkdownCodec.parse(crlf), frontMatter: FrontMatter.parse(crlf)), MarkdownCodec.serialize(MarkdownCodec.parse(text), frontMatter: FrontMatter.parse(text)))
    }

    func testOneTitle() {
        XCTAssertEqual(check("# A\n\n- x\n\n# B\n\n- y\n"), .unsupported(["more than one title"])); XCTAssertEqual(check("## A\n\n## B\n"), .unsupported(["more than one title"]))
        XCTAssertEqual(check("- x\n\n# A\n"), .unsupported(["a list above the title"])); XCTAssertNil(check("## A\n\n### B\n\n### C\n")); XCTAssertNil(check("- a\n- b\n"))
    }

    func testPrivateSpellings() {
        func isPrivate(_ line: String) -> Bool { FrontMatter.parse("---\ntype: mindmap\n\(line)\n---\n").isPrivate }
        for line in ["ai: false", "ai: false # keep out", "ai: \"no\"  # x", "\"ai\": false", "'AI' : Off", "ai: false\t# x"] { XCTAssertTrue(isPrivate(line), line) }
        for line in ["ai: true # not false", "# ai: false", "ai: # false", "aim: false"] { XCTAssertFalse(isPrivate(line), line) }
    }

    func testExamplesOpen() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files { XCTAssertNil(MapFileCheck.problem(in: try String(contentsOf: file, encoding: .utf8)), file.lastPathComponent) }
    }
}
