import SwiftUI
import XCTest
@testable import MindmapMarkdown

/// Right-clicks topics in the real editor, in a window that is never shown.
@MainActor final class TopicMenuTests: XCTestCase {
    private func settle(_ s: TimeInterval = 0.4) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

    func testRightClick() throws {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A"), MindNode(title: "[ ] B"), MindNode(title: "C", note: "n")])), ui = EditorUIState()
        final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true } }
        let window = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui)); window.layoutIfNeeded(); settle(0.8)
        defer { window.contentView = nil }

        func menu(at p: CGPoint) -> NSMenu? {
            guard let view = window.contentView, let hit = view.hitTest(view.convert(p, from: nil)),
                  let event = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
            var v: NSView? = hit
            while let next = v { if let m = next.menu(for: event), !m.items.isEmpty { m.delegate?.menuNeedsUpdate?(m); return m }; v = next.superview }
            return nil
        }
        var menus: [[String]] = [], places: [[String]: CGPoint] = [:]
        for x in stride(from: 260, to: 1190, by: 24) { for y in stride(from: 200, to: 500, by: 18) {
            if let m = menu(at: CGPoint(x: x, y: y)) { let t = m.items.filter { !$0.isSeparatorItem }.map(\.title); if !menus.contains(t) { menus.append(t); places[t] = CGPoint(x: x, y: y) } }
        } }
        XCTAssertTrue(menus.contains(["Make Task", "Mark as Done", "Due Date", "Rename", "Add Note", "Move to…", "Delete"]), "\(menus)")
        XCTAssertTrue(menus.contains(["Remove Checkbox", "Mark as Done", "Due Date", "Rename", "Add Note", "Move to…", "Delete"]))
        XCTAssertTrue(menus.contains(["Make Task", "Mark as Done", "Due Date", "Rename", "Edit Note", "Move to…", "Delete"])); XCTAssertTrue(menus.contains(["Rename", "Add Note"]), "the center")

        func choose(_ title: String, _ kind: [String]) throws {
            let m = try XCTUnwrap(menu(at: try XCTUnwrap(places[kind]))); m.performActionForItem(at: try XCTUnwrap(m.items.firstIndex { $0.title == title })); settle()
        }
        let plain = ["Make Task", "Mark as Done", "Due Date", "Rename", "Add Note", "Move to…", "Delete"], task = ["Remove Checkbox", "Mark as Done", "Due Date", "Rename", "Add Note", "Move to…", "Delete"]
        func titles() -> [String] { doc.root.children.map(\.title) }
        // Topics move a little when a checkbox appears, so each choice is made from the start.
        let start = doc.root
        func reset() { doc.replace(with: start, actionName: "", undo: nil); ui.extra = []; ui.selection = start.id; settle() }
        try choose("Make Task", plain); XCTAssertEqual(titles(), ["[ ] A", "[ ] B", "C"]); XCTAssertEqual(ui.selection, start.children[0].id); reset()
        try choose("Mark as Done", plain); XCTAssertEqual(titles(), ["[x] A", "[ ] B", "C"], "in one step"); reset()
        try choose("Mark as Done", task); XCTAssertEqual(titles(), ["A", "[x] B", "C"]); reset()
        // A click on a selected topic is for all that are selected. A click elsewhere isn't.
        ui.selection = start.children[0].id; settle(); ui.extra = [start.children[2].id]; settle()
        try choose("Mark as Done", plain); XCTAssertEqual(titles(), ["[x] A", "[ ] B", "[x] C"]); reset()
        ui.selection = start.children[0].id; settle(); ui.extra = [start.children[2].id]; settle()
        try choose("Delete", task); XCTAssertEqual(titles(), ["A", "C"]); reset()
        // With a mix of tasks and others, it does what the clicked topic's menu says.
        ui.selection = start.children[0].id; settle(); ui.extra = [start.children[1].id]; settle()
        try choose("Remove Checkbox", task); XCTAssertEqual(titles(), ["A", "B", "C"]); reset()
        ui.selection = start.children[0].id; settle(); ui.extra = [start.children[1].id]; settle()
        try choose("Make Task", plain); XCTAssertEqual(titles(), ["[ ] A", "[ ] B", "C"]); reset()
        let dates = try XCTUnwrap(menu(at: try XCTUnwrap(places[plain]))?.items.first { $0.title == "Due Date" }?.submenu)
        dates.delegate?.menuNeedsUpdate?(dates); XCTAssertEqual(dates.items.map(\.title), ["Today", "Tomorrow", "Next Week", "Other Date…"])
        dates.performActionForItem(at: 1); settle()
        XCTAssertEqual(titles(), ["[ ] A 📅 " + DueDate.today.adding(.day, 1).iso, "[ ] B", "C"], "a date makes it a task"); reset()
        try choose("Move to…", plain); XCTAssertEqual(ui.moving, [start.children[0].id]); XCTAssertTrue(ui.showPalette); ui.showPalette = false; ui.moving = nil; settle()
        try choose("Rename", plain); XCTAssertEqual(ui.editing, start.children[0].id)
        XCTAssertFalse(window.isVisible)
    }
}
