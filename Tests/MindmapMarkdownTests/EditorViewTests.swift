import SwiftUI
import XCTest
@testable import MindmapMarkdown

/// Lays out the real editor in a window that is never shown.
@MainActor final class EditorViewTests: XCTestCase {
    private func settle(_ seconds: TimeInterval = 0.6) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView, (s.documentView?.frame.height ?? 0) > 100 { return s }
        return view.subviews.lazy.compactMap(self.scrollView).first
    }

    func testOpeningTheBrainDumpKeepsTheSelectionInView() throws {
        let doc = MindMapDocument(root: MindNode(title: "Center", children: (1...6).map {
            MindNode(title: "Main branch \($0)", children: [MindNode(title: "A topic that makes the map wide")])
        }))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(document: doc))
        window.layoutIfNeeded()
        settle(1)
        doc.apply("Add Thought", undo: nil) { $0.addToInbox(MindNode(title: "thought")) }   // makes sure the panel is open
        settle(1)
        let visible = try XCTUnwrap(scrollView(in: window.contentView!)).documentVisibleRect
        XCTAssertLessThan(visible.width, 300, "the panel should take space from the map")

        // The center starts out selected.
        let look = Theme(ThemeLibrary.named(UserDefaults.standard.string(forKey: "theme") ?? ThemeLibrary.defaultID), dark: false).look
        let center = MindLayout(root: doc.root.arranged, style: .balanced, look: look).nodes[0].frame
        XCTAssertGreaterThanOrEqual(center.minX, visible.minX - 1)
        XCTAssertLessThanOrEqual(center.maxX, visible.maxX + 1)
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
    }

    private func show(_ doc: MindMapDocument, _ ui: EditorUIState, width: CGFloat = 1200) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui))
        window.layoutIfNeeded()
        settle(0.8)
        return window
    }

    private func first<V: NSView>(_ type: V.Type, in view: NSView, where test: (V) -> Bool = { _ in true }) -> V? {
        if let v = view as? V, test(v) { return v }
        for sub in view.subviews { if let v = first(type, in: sub, where: test) { return v } }
        return nil
    }

    func testTypingANoteStoresItWithTheRightTopic() throws {
        let doc = MindMapDocument(root: MindNode(title: "Center", children: [MindNode(title: "A", note: "old"), MindNode(title: "B")]))
        let a = doc.root.children[0].id, b = doc.root.children[1].id
        let ui = EditorUIState(), window = show(doc, ui)
        ui.selection = a; settle(0.2)
        ui.side = .note; settle(0.6)
        let view = try XCTUnwrap(first(NSTextView.self, in: window.contentView!) { $0.accessibilityLabel() == "Note" })
        XCTAssertEqual(view.string, "old")

        view.insertText(" and new\n", replacementRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(doc.root.children[0].note, "old and new", "the first change is stored at once")
        settle(0.9)
        XCTAssertEqual(view.string, "old and new\n", "a line break being typed is not taken away")
        view.insertText("- more", replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText("!", replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        _ = try doc.snapshot(contentType: .markdownText)
        XCTAssertEqual(doc.root.children[0].note, "old and new\n- more!", "saving includes what was just typed")

        view.insertText("?", replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText("?", replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        ui.selection = b; settle(0.4)
        XCTAssertEqual(doc.root.children[0].note, "old and new\n- more!??", "switching topics stores the note")
        XCTAssertEqual(doc.root.children[1].note, "")
        XCTAssertEqual(view.string, "")

        doc.apply("Elsewhere", undo: nil) { $0.children[1].note = "changed" }
        settle(0.3)
        XCTAssertEqual(view.string, "changed", "other changes show up")
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
    }

    func testOptionReturnSplitsATopic() throws {
        let doc = MindMapDocument(root: MindNode(title: "Center", children: [MindNode(title: "[ ] buy paint")]))
        let ui = EditorUIState(), window = show(doc, ui)
        let id = doc.root.children[0].id
        ui.selection = id; ui.editText = "buy paint"; ui.editing = id
        settle(0.5)
        let field = try XCTUnwrap(first(NSTextField.self, in: window.contentView!) { $0.stringValue == "buy paint" })
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectedRange = NSRange(location: 3, length: 0)
        editor.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        settle(0.3)
        XCTAssertEqual(doc.root.children.map(\.title), ["[ ] buy", "[ ] paint"])
        XCTAssertEqual(ui.selection, doc.root.children[1].id)
        XCTAssertNil(ui.editing)
        window.contentView = nil
    }

    func testATopBarThatStaysDoesNotCoverTheMap() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let key = "autoHideToolbar", before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let ui = EditorUIState()
        window.contentView = NSHostingView(rootView: ContentView(document: MindMapDocument(root: MindNode(title: "Center")), ui: ui))
        window.layoutIfNeeded(); settle(0.8)
        func mapTop() throws -> CGFloat {
            let map = try XCTUnwrap(scrollView(in: window.contentView!)?.documentView)
            return map.convert(map.bounds, to: nil).maxY
        }
        let below = window.contentLayoutRect.maxY
        XCTAssertLessThan(below, 600)
        XCTAssertEqual(try mapTop(), 600, accuracy: 1, "runs under a bar that hides")
        XCTAssertTrue(ui.chrome.enabled)

        // The menu item, chosen while the map is open.
        let menu = NSHostingMenu(rootView: TopBarToggle())
        menu.update()
        let item = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(item.title, "Always Show Top Bar")
        XCTAssertEqual(item.state, .off)
        menu.performActionForItem(at: 0); settle(0.8)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key))
        XCTAssertFalse(ui.chrome.enabled)
        XCTAssertTrue(ui.chrome.visible)
        XCTAssertEqual(try mapTop(), below, accuracy: 1, "starts below a bar that stays")
        XCTAssertEqual(ui.viewport.height, below, accuracy: 1, "zoom to fit uses only the room below it")
        settle(ChromeAutoHider.hideDelay + 0.5)
        XCTAssertTrue(ui.chrome.visible, "still there after the time it would hide")
        menu.update()
        XCTAssertEqual(menu.items.first?.state, .on)

        menu.performActionForItem(at: 0); settle(0.8)
        XCTAssertTrue(ui.chrome.enabled)
        XCTAssertEqual(try mapTop(), 600, accuracy: 1)
        XCTAssertFalse(window.isVisible)
        window.contentView = nil
    }

    /// The tab bar makes the top bar taller. An accessory below the title does the same.
    func testBrainDumpFieldClearsATallTopBar() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        for barHeight in [0, 40, 90] as [CGFloat] {
            let bar = NSTitlebarAccessoryViewController()
            bar.layoutAttribute = .bottom
            bar.view = NSView(frame: CGRect(x: 0, y: 0, width: 900, height: barHeight))
            if barHeight > 0 { window.addTitlebarAccessoryViewController(bar) }
            let doc = MindMapDocument(root: MindNode(title: "Center", children: [MindNode(title: "Inbox", children: [MindNode(title: "x")])]))
            window.contentView = NSHostingView(rootView: ContentView(document: doc))
            window.layoutIfNeeded()
            settle(0.8)
            func find(_ v: NSView) -> NSTextField? {
                if let f = v as? NSTextField, f.accessibilityLabel() == "Add a thought" { return f }
                return v.subviews.lazy.compactMap(find).first
            }
            let field = try XCTUnwrap(find(window.contentView!))
            let top = field.convert(field.bounds, to: nil).maxY
            XCTAssertLessThan(top, window.contentLayoutRect.maxY - 8, "hidden behind a top bar with \(barHeight) extra points")
            XCTAssertGreaterThan(top, window.contentLayoutRect.maxY - 60, "too far down with \(barHeight) extra points")
            window.contentView = nil
            if barHeight > 0 { bar.removeFromParent() }
        }
        XCTAssertFalse(window.isVisible)
    }
}
