import SwiftUI
import XCTest
@testable import MindmapMarkdown

final class ThemeTests: XCTestCase {
    func testEveryThemeFileLoads() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: ThemeLibrary.folder.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(ThemeLibrary.all.count, files.count)
        XCTAssertEqual(ThemeLibrary.all.map(\.id), ["signal", "hairline", "console", "classic", "minimal", "aurora", "midnight", "paper", "ocean", "blossom"])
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

    func testClassicUnderlinesEveryTopicAndMinimalNone() {
        let map = MindNode(title: "M", children: [MindNode(title: "A", children: [MindNode(title: "B", children: [MindNode(title: "C")])])])
        func nodes(_ id: String, _ style: LayoutStyle) -> [LaidOutNode] { MindLayout(root: map, style: style, look: NodeStyle(ThemeLibrary.named(id))).nodes }
        XCTAssertEqual(nodes("classic", .balanced).map(\.underlined), [true, true, true, true])
        // Lists and the board have no underlines, in any theme.
        XCTAssertFalse(nodes("classic", .outline).contains(where: \.underlined))
        XCTAssertFalse(nodes("minimal", .balanced).contains(where: \.underlined))
        XCTAssertTrue(nodes("signal", .balanced)[0].frame.width >= 120)
        XCTAssertLessThan(nodes("minimal", .balanced)[0].frame.width, 60)
    }

    /// Text drawn in the space that was measured for it must not need more, or its last line is cut off.
    @MainActor func testMeasuredTextFitsWhenDrawn() {
        let words = "Book Ghibli Museum #early and then find somewhere for lunch nearby"
        for file in ThemeLibrary.all {
            let look = NodeStyle(file)
            for depth in 0...2 {
                for width in stride(from: CGFloat(100), through: 500, by: 23) {
                    let font = look.font(depth), room = TextMeasure.size(words, font: font, maxWidth: width)
                    let drawn = NSHostingController(rootView: Text(words).font(Font(font as CTFont))).sizeThatFits(in: CGSize(width: room.width, height: 10_000))
                    XCTAssertLessThanOrEqual(drawn.height, room.height, "\(file.id) depth \(depth) at \(width)")
                }
            }
        }
    }

    func testLinesTakeTheirColorFromTheTheme() {
        let classic = Theme(ThemeLibrary.named("classic"), dark: false), minimal = Theme(ThemeLibrary.named("minimal"), dark: false)
        XCTAssertEqual(classic.lineColor(1), classic.branch(1))
        XCTAssertNotEqual(classic.lineColor(0), classic.lineColor(1))
        XCTAssertEqual(minimal.lineColor(0), minimal.line)
        XCTAssertEqual(minimal.trunk, minimal.line)
        XCTAssertEqual(classic.trunk, classic.muted)
    }

    /// Set OUT to a folder to save pictures of every theme that follows the Mac's appearance.
    @MainActor func testPlainThemesDraw() throws {
        func n(_ t: String, _ k: [MindNode] = []) -> MindNode { MindNode(title: t, children: k) }
        let map = n("Trip to Japan", [
            n("Before you go", [n("[x] Renew passport"), n("[x] Book flights"), n("[ ] Rail pass #buy"), n("[ ] Pocket Wi-Fi #buy")]),
            n("Tokyo", [n("Shibuya crossing"), n("Senso-ji temple", [n("Go early"), n("Nakamise street")]), n("[ ] Book Ghibli Museum #early")]),
            n("Kyoto", [n("Fushimi Inari at dawn"), n("Arashiyama bamboo"), n("[ ] Tea ceremony #early")]),
            n("Food to try", [n("Ramen 🍜"), n("Okonomiyaki"), n("Convenience store onigiri")])])
        for id in ["classic", "minimal"] {
            for dark in [false, true] {
                let theme = Theme(ThemeLibrary.named(id), dark: dark)
                for style in LayoutStyle.allCases {
                    let layout = MindLayout(root: map, style: style, look: theme.look)
                    let picture = try XCTUnwrap(Exporter.picture(layout, theme: theme, longest: 2400))
                    if let out = ProcessInfo.processInfo.environment["OUT"] {
                        try picture.data.write(to: URL(fileURLWithPath: out + "/theme-\(id)-\(dark ? "dark" : "light")-\(style.rawValue).png"))
                    }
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
