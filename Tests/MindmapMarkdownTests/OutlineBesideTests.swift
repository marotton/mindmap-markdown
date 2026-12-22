import SwiftUI
import XCTest
@testable import MindmapMarkdown

/// The outline next to the map, in the real editor, in a window that is never shown.
@MainActor final class OutlineBesideTests: XCTestCase {
    private func settle(_ s: TimeInterval = 0.4) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }
    private func views<V: NSView>(_ type: V.Type, in v: NSView) -> [V] { (v as? V).map { [$0] } ?? [] + v.subviews.flatMap { views(type, in: $0) } }
    final class ActiveWindow: NSWindow { override var isKeyWindow: Bool { true } }

    private func show(_ doc: MindMapDocument, _ ui: EditorUIState, beside: Bool = true) -> NSWindow {
        UserDefaults.standard.register(defaults: ["outlineBeside": beside, "layoutStyle": "balanced"])
        let w = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui)); w.layoutIfNeeded(); settle(0.8)
        return w
    }
    override func tearDown() async throws { UserDefaults.standard.register(defaults: ["outlineBeside": false, "layoutStyle": "balanced"]) }

    private func key(_ code: UInt16, _ chars: String, _ w: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            w.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
        }
        settle(0.2)
    }

    private func shoot(_ w: NSWindow, _ name: String) throws {
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
        let v = w.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    }

    private var map: MindNode {
        MindNode(title: "Trip", children: (1...7).map { i in MindNode(title: "Part \(i)", children: (1...5).map { MindNode(title: ($0 == 1 ? "[ ] " : "") + "Topic \(i).\($0) with some words") }) })
    }

    func testBothSidesShowTheSelection() throws {
        let doc = MindMapDocument(root: map), ui = EditorUIState(), w = show(doc, ui); defer { w.contentView = nil }
        XCTAssertEqual(ui.viewports[.outline]?.width, 360); XCTAssertGreaterThan(ui.viewports[.map]!.width, 300)
        XCTAssertEqual(ui.selection, doc.root.id, "opening the outline keeps the selection")
        let scrollers = views(NSScrollView.self, in: w.contentView!).filter { ($0.documentView?.frame.height ?? 0) > 400 }
        XCTAssertEqual(scrollers.count, 2)
        let side = try XCTUnwrap(scrollers.max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
        let start = side.documentVisibleRect.minY, origin = try XCTUnwrap(ui.origins[.outline]).y
        let main = try XCTUnwrap(scrollers.first { $0 !== side }), topic = doc.root.children[6].children[4]
        ui.selection = topic.id; settle(0.8)
        let look = Theme(ThemeLibrary.named(UserDefaults.standard.string(forKey: "theme") ?? ThemeLibrary.defaultID), dark: false).look
        for (view, layout) in [(main, MindLayout(root: doc.root, style: .balanced, look: look)), (side, MindLayout(root: doc.root, style: .outline, look: look, beside: 360))] {
            let frame = layout[topic.id]!.frame
            XCTAssertTrue(view.documentVisibleRect.insetBy(dx: -2, dy: -2).contains(frame), "\(layout.style): \(frame) in \(view.documentVisibleRect)")
        }
        XCTAssertGreaterThan(side.documentVisibleRect.minY, start + 200, "the outline moves to it")
        XCTAssertLessThan(try XCTUnwrap(ui.origins[.outline]).y, origin - 200, "and where it is stays known, for dragging")
        try shoot(w, "beside"); XCTAssertFalse(w.isVisible)
    }

    func testKeysAndRenamingAreForTheSideInUse() throws {
        let doc = MindMapDocument(root: map), ui = EditorUIState(), w = show(doc, ui); defer { w.contentView = nil }
        w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!); settle(0.3)
        let first = doc.root.children[0], down = "\u{F701}"
        ui.pane = .outline; ui.selection = doc.root.id; settle(0.3)
        key(125, down, w); XCTAssertEqual(ui.selection, first.id); key(125, down, w); XCTAssertEqual(ui.selection, first.children[0].id, "down goes through the outline line by line")
        ui.pane = .map; ui.selection = first.id; settle(0.2)
        key(125, down, w); XCTAssertEqual(ui.selection, doc.root.children[1].id, "and from branch to branch on the map")

        // Return, with the outline in use: the new topic is typed there.
        ui.pane = .outline; settle(0.2); key(36, "\r", w); settle(0.4)
        XCTAssertEqual(ui.editingPane, .outline); XCTAssertNotNil(ui.editing)
        let fields = views(NSTextField.self, in: w.contentView!).filter { $0.placeholderString == "New idea" }
        XCTAssertEqual(fields.count, 1); let field = try XCTUnwrap(fields.first)
        XCTAssertGreaterThan(field.convert(field.bounds, to: nil).minX, w.contentView!.bounds.width - 361)
        ui.editText = "New part"; settle(0.2); try shoot(w, "beside-edit")
        (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:))); settle(0.3)
        XCTAssertNil(ui.editing); XCTAssertEqual(doc.root.children[2].title, "New part"); XCTAssertEqual(doc.root.children.count, 8)

        ui.zoom = 2; XCTAssertEqual(ui.zooms, [.outline: 2], "zooming is for one side")
        XCTAssertFalse(w.isVisible)
    }

    func testRightClickAndTurningItOff() throws {
        let doc = MindMapDocument(root: map), ui = EditorUIState(), w = show(doc, ui); defer { w.contentView = nil }
        let look = Theme(ThemeLibrary.named(UserDefaults.standard.string(forKey: "theme") ?? ThemeLibrary.defaultID), dark: false).look, topic = doc.root.children[1].id
        let frame = MindLayout(root: doc.root, style: .outline, look: look, beside: 360)[topic]!.frame, at = ui.origins[.outline]!, view = w.contentView!
        let p = CGPoint(x: view.bounds.width - 360 + at.x + frame.midX, y: view.bounds.height - at.y - frame.midY)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        var hit = view.hitTest(view.convert(p, from: nil)), menu: NSMenu?
        while let v = hit, menu == nil { if let m = v.menu(for: event), !m.items.isEmpty { menu = m }; hit = v.superview }
        let found = try XCTUnwrap(menu); found.delegate?.menuNeedsUpdate?(found)
        found.performActionForItem(at: try XCTUnwrap(found.items.firstIndex { $0.title == "Rename" })); settle(0.5)
        XCTAssertEqual(ui.pane, .outline); XCTAssertEqual(ui.editing, topic); XCTAssertEqual(ui.editingPane, .outline)

        // Without the outline there's one side, whatever was used last.
        let alone = EditorUIState(), other = show(MindMapDocument(root: map), alone, beside: false); defer { other.contentView = nil }
        XCTAssertNil(alone.viewports[.outline]); XCTAssertEqual(alone.viewports[.map]?.width, 964)
        XCTAssertFalse(w.isVisible)
    }

    // MARK: Suggestions

    func testCancellingANewTopicKeepsTheSuggestionItWasAddedTo() throws {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A")])), ui = EditorUIState(), w = show(doc, ui, beside: false); defer { w.contentView = nil }
        key(53, "\u{1b}", w)
        for (code, chars) in [(UInt16(48), "\t"), (36, "\r")] {
            let new = MindNode(title: "From AI"), count = doc.root.children.count
            doc.suggest([.add(new, parent: doc.root.id, before: nil)], client: "Claude"); settle(0.3)
            ui.selection = new.id; settle(0.2); key(code, chars, w); settle(0.3)
            let field = try XCTUnwrap(views(NSTextField.self, in: w.contentView!).first { $0.placeholderString == "New idea" })
            (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:))); settle(0.3)
            XCTAssertNil(ui.editing); XCTAssertEqual(doc.root.children.count, count + 1); XCTAssertEqual(doc.root.children.last?.title, "From AI"); XCTAssertEqual(doc.root.children.last?.children, [])
        }
    }

    func testASuggestedThoughtIsShownInItsPanel() throws {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A")])), ui = EditorUIState(), w = show(doc, ui, beside: false); defer { w.contentView = nil }
        ui.showInbox = false; ui.selection = doc.root.id; settle(0.2)
        doc.suggest([.add(MindNode(title: MindNode.inboxTitle, children: [MindNode(title: "thought")]), parent: doc.root.id, before: nil)], client: "Claude"); settle(0.5)
        XCTAssertEqual(ui.selection, doc.root.id); XCTAssertTrue(ui.showInbox); XCTAssertEqual(ui.foundThought, doc.review.display.inbox.first?.id); XCTAssertNotNil(ui.foundThought)
        ui.revealRequest = doc.review.display.inbox[0].id; settle(0.3); XCTAssertEqual(ui.selection, doc.root.id)
    }

    func testLayoutFitsTheSide() {
        let long = MindNode(title: "M", children: [MindNode(title: String(repeating: "many words ", count: 20))]), look = NodeStyle(ThemeLibrary.named("signal"))
        let l = MindLayout(root: long, style: .outline, look: look, beside: 360)
        XCTAssertLessThanOrEqual(l.nodes[1].frame.maxX, 360); XCTAssertEqual(l.nodes[0].frame.minX, 28)
        XCTAssertEqual(MindLayout(root: long, style: .outline, look: look).nodes[0].frame.minX, MindLayout.padding, "the outline view itself is as before")
    }
}
