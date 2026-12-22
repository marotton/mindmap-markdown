import XCTest
@testable import MindmapMarkdown

final class ThemeTests: XCTestCase {
    func testEveryThemeFileLoads() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: ThemeLibrary.folder.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(ThemeLibrary.all.count, files.count)
        XCTAssertEqual(ThemeLibrary.all.map(\.id), ["signal", "hairline", "console", "aurora", "midnight", "paper", "ocean", "blossom"])
        XCTAssertEqual(ThemeLibrary.named("no such theme").id, "signal")
    }

    func testThemesFollowTheSystemOnlyWithBothPalettes() {
        XCTAssertFalse(Theme(ThemeLibrary.named("signal"), dark: false).isDark)
        XCTAssertTrue(Theme(ThemeLibrary.named("signal"), dark: true).isDark)
        XCTAssertFalse(Theme(ThemeLibrary.named("aurora"), dark: true).isDark)
        XCTAssertTrue(Theme(ThemeLibrary.named("midnight"), dark: false).isDark)
    }

    func testBadThemesAreSkipped() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = ThemeLibrary.named("signal")
        var future = good; future.formatVersion = 99
        var noPalette = good; noPalette.light = nil; noPalette.dark = nil
        var badColor = good; badColor.light?.text = "red"
        for (name, theme) in ["good": good, "future": future, "none": noPalette, "color": badColor] {
            try JSONEncoder().encode(theme).write(to: dir.appendingPathComponent("\(name).json"))
        }
        try Data("not json".utf8).write(to: dir.appendingPathComponent("junk.json"))
        XCTAssertEqual(ThemeLibrary.load(from: dir), [good])
    }

    func testNamedFontsAreInstalled() {
        for file in ThemeLibrary.all {
            let look = NodeStyle(file)
            for (depth, face) in [file.type.root, file.type.branch, file.type.topic].enumerated()
            where !["system", "monospaced"].contains(face.family) {
                XCTAssertEqual(look.font(depth).familyName, face.family)
                XCTAssertEqual(look.font(depth).pointSize, face.size)
            }
        }
    }

    func testNewThemesHaveReadableContrast() {
        for file in ThemeLibrary.all where file.order < 10 {
            for p in [file.light, file.dark].compactMap({ $0 }) {
                var pairs = [(p.text, p.background[0]), (p.muted, p.background[0]), (p.rootText, p.root[0])]
                for b in p.branches { pairs += [(b, p.background[0]), (p.branchText, b)] }
                for (a, b) in pairs { XCTAssertGreaterThanOrEqual(contrast(a, b), 4.5, "\(file.id): \(a) on \(b)") }
            }
        }
    }

    func testTopicsNeverOverlapInAnyTheme() {
        let leaves = (1...6).map { MindNode(title: "A fairly long topic title number \($0) that has to wrap onto another line") }
        let root = MindNode(title: "Center", children: (1...5).map { MindNode(title: "Branch \($0)", children: leaves.map { MindNode(title: $0.title) }) })
        for file in ThemeLibrary.all {
            for style in LayoutStyle.allCases {
                let nodes = MindLayout(root: root, style: style, look: NodeStyle(file)).nodes
                for (i, a) in nodes.enumerated() {
                    for b in nodes[(i + 1)...] { XCTAssertFalse(a.frame.intersects(b.frame), "\(file.id) \(style)") }
                }
            }
        }
    }

    private func contrast(_ a: String, _ b: String) -> Double {
        func luminance(_ hex: String) -> Double {
            let v = UInt32(hex.dropFirst(), radix: 16)!
            let c = [16, 8, 0].map { Double((v >> $0) & 0xFF) / 255 }
                .map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let l = [luminance(a), luminance(b)].sorted()
        return (l[1] + 0.05) / (l[0] + 0.05)
    }
}
