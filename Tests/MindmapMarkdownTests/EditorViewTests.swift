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
