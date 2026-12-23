import SwiftUI
import XCTest
@testable import MindmapMarkdown

@MainActor final class OpenTasksTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = []) -> MindNode { MindNode(title: t, children: k) }
    private func url(_ p: String) -> URL { URL(fileURLWithPath: "/maps/" + p) }
    private func text(_ groups: [OpenTasks.Group]) -> [String] {
        groups.map { g in g.name + ": " + g.items.map { ($0.above + [$0.topic.shown]).joined(separator: ">") + "@" + $0.path.map(String.init).joined(separator: ".") }.joined(separator: ", ") }
    }

    func testWhatIsListed() {
        let trip = n("Trip", [n("Book", [n("[ ] Hotel #soon", [n("[x] compare"), n("[ ] pay")]), n("[x] Flight", [n("[ ] seats")])]), n("Idea"), n("Inbox", [n("[ ] visa"), n("maybe")])])
        let maps = [(file: url("Trip.md"), root: trip), (url("Home 10.md"), n("H", [n("[ ] paint")])), (url("Home 2.md"), n("H", [n("[ ] fix")])), (url("Done.md"), n("D", [n("[x] all")]))]
        XCTAssertEqual(text(OpenTasks.groups(in: maps)), ["Home 2: fix@0", "Home 10: paint@0",
            "Trip: Book>Hotel #soon@0.0, Book>Hotel #soon>pay@0.0.1, Book>Flight>seats@0.1.0, Brain Dump>visa@2.0"])
        XCTAssertEqual(text(OpenTasks.groups(in: maps, matching: "#SOON pay")), ["Trip: Book>Hotel #soon>pay@0.0.1"])
        XCTAssertEqual(text(OpenTasks.groups(in: maps, matching: "home")), ["Home 2: fix@0", "Home 10: paint@0"], "a map's name finds all of its tasks")
        XCTAssertEqual(OpenTasks.groups(in: maps, matching: "flight zzz"), [])
        let twins = [(file: url("a/Plan.md"), root: n("P", [n("[ ] x")])), (url("b/plan.md"), n("P", [n("[ ] y")]))]
        XCTAssertEqual(text(OpenTasks.groups(in: twins)), ["Plan (a): x@0", "plan (b): y@0"])
    }

    func testStaysUpToDate() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ body: String, map: Bool = true) throws -> URL {
            let file = folder.appendingPathComponent(name)
            try ((map ? "---\ntype: mindmap\n---\n" : "") + body).write(to: file, atomically: true, encoding: .utf8); return file
        }
        let a = try write("A.md", "# A\n\n- [ ] one\n"), b = try write("sub/B.md", "# B\n\n- [ ] two\n")
        _ = try write("Note.md", "# Note\n\n- [ ] not a map\n", map: false)
        var open: [URL: MindNode] = [:]
        let model = OpenTasksModel(); model.live = { open }
        model.refresh(near: a); await model.finish()
        XCTAssertEqual(text(model.groups), ["A: one@0", "B: two@0"]); XCTAssertFalse(model.isReading)

        // What's on screen counts, even before it's saved.
        open[OpenMaps.key(b)] = n("B", [n("[x] two"), n("[ ] three")]); model.mapsChanged()
        try await Task.sleep(for: .seconds(0.7)); await model.finish()
        XCTAssertEqual(text(model.groups), ["A: one@0", "B: three@1"])
        open[OpenMaps.key(b)]!.children[1].title = "[ ] four"; model.mapsChanged()
        try await Task.sleep(for: .seconds(0.7)); XCTAssertEqual(text(model.groups), ["A: one@0", "B: four@1"])
        // After it closes, the file does.
        open = [:]; model.mapsChanged(); try await Task.sleep(for: .seconds(0.7)); await model.finish()
        XCTAssertEqual(text(model.groups), ["A: one@0", "B: two@0"])

        model.move(5); XCTAssertEqual(model.highlighted, 1); model.query = "one"; XCTAssertEqual(model.highlighted, 0); XCTAssertEqual(model.items.map(\.topic.shown), ["one"])
        // A task that moved since the list was made is still found.
        let item = model.items[0], link = TopicLink(file: item.file, topic: item.topic, at: item.path)
        XCTAssertEqual(n("A", [n("new"), n("[ ] one")]).place(id: link.id, title: link.title, at: link.at), [1])
    }

    func testTheWindow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        for (name, body) in [("Garden", "## Beds\n\n- [ ] Order seeds #buy 📅 \(DueDate.today.adding(.day, -2).iso)\n- [ ] Water the pots 📅 \(DueDate.today.iso)\n- [x] Dig\n- [ ] Build the frame for the second raised bed next to the shed\n"), ("Trip", "## Before\n\n- Papers\n  - [ ] Renew passport 📅 \(DueDate.today.adding(.day, 4).iso)\n")] {
            try "---\ntype: mindmap\n---\n# \(name)\n\n\(body)".write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
        }
        let model = OpenTasksModel(); model.live = { [:] }; model.refresh(near: folder.appendingPathComponent("Trip.md")); await model.finish()
        var opened: [String] = []
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 460), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: OpenTasksView(model: model, open: { opened.append($0.topic.shown) }, close: {})); w.layoutIfNeeded(); try await Task.sleep(for: .seconds(0.5))
        func field(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap(field).first }
        let f = try XCTUnwrap(field(w.contentView!)), editor = try XCTUnwrap(f.currentEditor() as? NSTextView, "the field has the keyboard")
        for key in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:))] { editor.doCommand(by: key) }
        XCTAssertEqual(opened, ["Renew passport"])
        // ⌘Return marks the chosen task done, and it stays in the list.
        let press = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(w.performKeyEquivalent(with: press)); await model.finish()
        XCTAssertEqual(model.items.map { $0.topic.isDone! }, [false, false, true, false]); XCTAssertNil(model.problem)
        try await Task.sleep(for: .seconds(0.2))
        if let out = ProcessInfo.processInfo.environment["OUT"] {
            let v = w.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/tasks.png"))
        }
        XCTAssertFalse(w.isVisible); w.contentView = nil
    }
}
