import SwiftUI
import XCTest
@testable import MindmapMarkdown

final class DueDateTests: XCTestCase {
    private let today = DueDate(iso: "2026-12-23")!          // a Wednesday
    private func n(_ t: String, _ k: [MindNode] = []) -> MindNode { MindNode(title: t, children: k) }

    func testReadingWhatSomeoneTypes() {
        func read(_ s: String, monthFirst: Bool = true) -> String? { DueDate(typed: s, today: today, monthFirst: monthFirst)?.iso }
        for (text, day) in ["today": "2026-12-23", "Tomorrow": "2026-12-24", "friday": "2026-12-25", "Wed": "2026-12-30", "tues": "2026-12-29", "next week": "2026-12-28",
                            "next friday": "2026-12-25", "next month": "2027-01-23", "in 3 days": "2026-12-26", "in 2 weeks": "2027-01-06", "in a month": "2027-01-23",
                            "dec 31": "2026-12-31", "31 December": "2026-12-31", "Dec 23": "2026-12-23", "dec 22": "2027-12-22", "Jan 5, 2028": "2028-01-05", "sept 3rd": "2027-09-03",
                            "12/31": "2026-12-31", "1/2": "2027-01-02", "1/2/28": "2028-01-02", "2027-02-28": "2027-02-28", "feb 29": "2028-02-29"] {
            XCTAssertEqual(read(text), day, text)
        }
        XCTAssertEqual(read("1/2", monthFirst: false), "2027-02-01")
        for text in ["", "home", "bob", "3", "feb 30", "2026-13-01", "13/45", "in 3", "in x days", "may", "dec", "friday night", "1/2/3/4", "2026-1-1"] { XCTAssertNil(read(text), text) }
        XCTAssertEqual(DueDate(iso: "2027-01-31")!.adding(.day, 1).iso, "2027-02-01")
        XCTAssertEqual([today, today.adding(.day, 1), today.adding(.day, -1)].map { $0.label(today: today) }, ["Today", "Tomorrow", "Yesterday"])
        XCTAssertNotEqual(DueDate(iso: "2026-12-31")!.label(today: today), DueDate(iso: "2027-12-31")!.label(today: today), "another year is named")
    }

    func testInATitle() {
        var t = n("[ ] Pay rent #home 📅 2026-12-31 ^link-ab12cd")
        XCTAssertEqual(t.due?.iso, "2026-12-31"); XCTAssertEqual(t.label, "Pay rent #home"); XCTAssertEqual(t.blockID, "link-ab12cd"); XCTAssertEqual(t.tags, ["home"])
        t.setLabel("Pay the rent"); XCTAssertEqual(t.title, "[ ] Pay the rent 📅 2026-12-31 ^link-ab12cd", "renaming keeps the date")
        t.setDone(true); XCTAssertEqual(t.title, "[x] Pay the rent 📅 2026-12-31 ^link-ab12cd")
        t.setDue(nil); XCTAssertEqual(t.title, "[x] Pay the rent ^link-ab12cd")
        t.setDue(today); XCTAssertEqual(t.title, "[x] Pay the rent 📅 2026-12-23 ^link-ab12cd", "it stays done")
        t.setDone(nil); XCTAssertEqual(t.title, "Pay the rent ^link-ab12cd", "only tasks are due")
        // With lines to other topics, and other fields of the Tasks plugin.
        XCTAssertEqual(TitleParts("A [[#^k3f9ab|why]] 📅 2026-12-31").connections, [Connection(target: "k3f9ab", label: "why")])
        XCTAssertEqual(n("[ ] A 📆 2026-12-31 🔁 every week").due?.iso, "2026-12-31"); XCTAssertEqual(n("[ ] A 📅2026-12-31 ✅ 2026-12-30").label, "A ✅ 2026-12-30")
        // Not dates: these stay as they're written.
        for text in ["A 📅 2026-02-30", "📅 2026-12-31", "A 📅 soon", "[[Plan 📅 2026-12-31]]"] { XCTAssertNil(n(text).due, text); XCTAssertEqual(n(text).label, text) }
        var plain = n("Idea"); plain.setDue(today); XCTAssertEqual(plain.title, "[ ] Idea 📅 2026-12-23")
        var empty = n(""); empty.setDue(today); XCTAssertEqual(empty.title, "")
    }

    func testTypedAtTheEndOfATopic() {
        func typed(_ s: String) -> String { MindNode(typed: s, today: today).title }
        XCTAssertEqual(typed("Pay rent @friday #home"), "[ ] Pay rent #home 📅 2026-12-25"); XCTAssertEqual(typed("[x] Paid @dec 31"), "[x] Paid 📅 2026-12-31")
        XCTAssertEqual(typed("Call @in 2 weeks"), "[ ] Call 📅 2027-01-06")
        for text in ["mail bob@friday", "Lunch @home", "@friday", "Ask @tom", "@friday call", "a @ b"] { XCTAssertEqual(typed(text), text) }
        var t = n("[x] Old 📅 2026-01-01"); t.setTyped("New @today", today: today); XCTAssertEqual(t.title, "[x] New 📅 2026-12-23")
    }

    func testSurvivesEverywhere() {
        let map = n("M", [n("[ ] A 📅 2026-12-31", [n("[ ] a 📅 2027-01-01")]), n("[ ] B 📅 2026-12-30")])
        XCTAssertEqual(MarkdownCodec.parse(MarkdownCodec.serialize(map)).children.map(\.title), map.children.map(\.title))
        XCTAssertTrue(MarkdownCodec.list(map.children).contains("- [ ] A 📅 2026-12-31")); XCTAssertTrue(Exporter.opml(map).contains("text=\"A 📅 2026-12-31\" _status=\"unchecked\""))
        var merged = map; merged.mergeWithNext(map.children[0].id); XCTAssertEqual(merged.children[0].title, "[ ] A B 📅 2026-12-30", "the earlier day")
        XCTAssertEqual(map.children[0].asMap().title, "A"); XCTAssertEqual(map.children[0].linking(to: "A").title, "[ ] [[A]] 📅 2026-12-31")
    }

    @MainActor func testOnTheMap() throws {
        let day = DueDate.today, map = n("M 📅 2026-12-31", [n("Bills", [n("[ ] Rent #home 📅 " + day.adding(.day, -3).iso), n("[ ] Power 📅 " + day.iso), n("[x] Water 📅 " + day.adding(.day, -9).iso), n("[ ] Phone 📅 " + day.adding(.day, 1).iso)]),
                                                         n("[ ] Taxes 📅 " + day.adding(.day, 20).iso, [n("[ ] Find receipts for the whole year and sort them by month 📅 " + day.adding(.day, 5).iso)])])
        for file in ThemeLibrary.all {
            for style in LayoutStyle.allCases {
                let look = NodeStyle(file), l = MindLayout(root: map, style: style, look: look)
                XCTAssertNil(l.nodes[0].due)
                XCTAssertEqual(l.nodes.filter(\.isOverdue).map(\.label), ["Rent #home"])
                for node in l.nodes where node.due != nil {
                    let used = node.textSize.width + NodeStyle.checkbox * 2 + NodeStyle.gap * 2 + NodeStyle.dueGap + TextMeasure.size(node.due!, font: look.progressFont).width
                        + (node.progress.map { TextMeasure.size($0, font: look.progressFont).width + NodeStyle.gap } ?? 0) + look.padding(node.depth).width * 2
                    XCTAssertLessThanOrEqual(used, node.frame.width, "\(file.name) \(style) \(node.label)")
                }
            }
        }
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
        for (id, dark, style) in [("signal", false, LayoutStyle.balanced), ("signal", true, .board), ("classic", false, .right), ("aurora", false, .balanced)] {
            let theme = Theme(ThemeLibrary.named(id), dark: dark)
            try XCTUnwrap(Exporter.picture(MindLayout(root: map, style: style, look: theme.look), theme: theme, longest: 1500)).data.write(to: URL(fileURLWithPath: out + "/due-\(id)-\(style.rawValue).png"))
        }
    }
}
