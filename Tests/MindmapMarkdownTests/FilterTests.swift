import SwiftUI
import XCTest
@testable import MindmapMarkdown

@MainActor final class FilterTests: XCTestCase {
    private func n(_ t: String, _ k: [MindNode] = [], note: String = "") -> MindNode { MindNode(title: t, children: k, note: note) }
    private func outline(_ n: MindNode) -> String { n.title + (n.children.isEmpty ? "" : "(" + n.children.map(outline).joined(separator: ",") + ")") }
    private lazy var map = n("M", [n("A #x", [n("[ ] milk #buy"), n("[x] eggs #buy #x"), n("bread", note: "Whole Grain")]), n("B", [n("[ ] call"), n("#buyer")])])
    private func found(_ f: TopicFilter) -> [String] { map.matches(f).map { map.find($0)!.label } }
    private func store() -> FilterStore { FilterStore(UserDefaults(suiteName: "filters-\(UUID().uuidString)")!) }

    func testMatching() {
        XCTAssertEqual(found(TopicFilter(tags: ["buy"])), ["milk #buy", "eggs #buy #x"])
        XCTAssertEqual(found(TopicFilter(tags: ["BUY"], tasks: .open)), ["milk #buy"])
        XCTAssertEqual(found(TopicFilter(tags: ["buy", "x"])).count, 3); XCTAssertEqual(found(TopicFilter(tags: ["buy", "x"], needsEveryTag: true)), ["eggs #buy #x"])
        XCTAssertEqual(found(TopicFilter(words: "whole BREAD")), ["bread"]); XCTAssertEqual(found(TopicFilter(tasks: .all)).count, 3)
        XCTAssertEqual(found(TopicFilter()), [], "an empty filter finds nothing"); XCTAssertEqual(found(TopicFilter(words: "  ")), [])
        XCTAssertEqual(outline(map.keeping(Set(map.matches(TopicFilter(tasks: .open))))), "M(A #x([ ] milk #buy),B([ ] call))")
        XCTAssertEqual(TopicFilter.tags(in: "#Buy, urgent  buy,,#"), ["buy", "urgent"])
        XCTAssertEqual(TopicFilter(words: "a", tags: ["b", "c"], tasks: .open).summary, "Tasks to do, #b or #c, “a”")
        XCTAssertEqual(TopicFilter(tags: ["b"]).onlyTag, "b"); XCTAssertNil(TopicFilter(tags: ["b"], tasks: .open).onlyTag)
    }

    func testCountsIncludeWhatIsHidden() {
        let look = Theme(ThemeLibrary.named("signal"), dark: false).look, some = map.keeping(Set(map.matches(TopicFilter(tasks: .open))))
        XCTAssertEqual(MindLayout(root: some, style: .balanced, look: look, counting: map)[map.children[0].id]?.progress, "1/2")
        XCTAssertEqual(MindLayout(root: some, style: .balanced, look: look)[map.children[0].id]?.progress, "0/1")
    }

    func testWhatHidesAMatchUnfolds() {
        var m = n("M", [n("a #x", [n("b #x", [n("c")])]), n("d", [n("e")])])
        m.fold(toLevel: 1); m.children[0].children[0].collapsed = true
        XCTAssertEqual(m.foldedAbove(m.matches(TopicFilter(tags: ["x"]))), [m.children[0].id], "a match that hides another match, but not one that hides nothing wanted")
    }

    func testSaving() {
        let suite = "filters-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!, s = FilterStore(defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        var a = SavedFilter(name: " Shop ", filter: TopicFilter(tags: ["buy"]), tint: .green)
        s.save(a); s.save(SavedFilter(name: "shop", filter: TopicFilter(tasks: .open))); s.save(SavedFilter(filter: TopicFilter(tags: ["x"]), tint: .red))
        XCTAssertEqual(s.filters.map(\.name), ["Shop", "shop 2", "#x"])
        a.name = "Shopping"; s.save(a); XCTAssertEqual(s.filters.map(\.name), ["Shopping", "shop 2", "#x"])
        XCTAssertEqual(FilterStore(defaults).filters, s.filters); XCTAssertEqual(s.named("SHOPPING")?.id, a.id)
        let eggs = map.children[0].children[1].id
        XCTAssertEqual(map.tints(s.filters)[eggs]?.tint, .green, "the first one decides"); XCTAssertEqual(map.tints(s.filters).count, 3)
        s.move(s.filters[2].id, by: -1); s.move(s.filters[1].id, by: -1); XCTAssertEqual(map.tints(s.filters)[eggs]?.tint, .red); s.move(s.filters[0].id, by: -1)
        s.remove(a.id); XCTAssertEqual(FilterStore(defaults).filters.count, 2); XCTAssertTrue(map.tints([]).isEmpty)
        defaults.set(Data("junk".utf8), forKey: FilterStore.key); XCTAssertTrue(FilterStore(defaults).filters.isEmpty)
    }

    func testAIAppsCanUseSavedFilters() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("f-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        try MarkdownCodec.serialize(map).write(to: folder.appendingPathComponent("M.md"), atomically: true, encoding: .utf8)
        let tools = AITools(); tools.access = { AIAccess(isEnabled: true, abilities: [.read, .show], folder: folder) }; tools.openFiles = { [] }; tools.openMap = { _ in }
        tools.savedFilters = { [SavedFilter(name: "Shopping", filter: TopicFilter(tags: ["buy"]))] }
        func call(_ name: String, _ a: JSON) async throws -> JSON { try await tools.call(AITools.all.first { $0.name == name }!, a, client: "T") }
        var r = try await call("search_maps", ["filter": "shopping"]); XCTAssertEqual(r["total"] as? Int, 2)
        r = try await call("search_maps", ["filter": "Shopping", "task": "open"]); XCTAssertEqual(r["total"] as? Int, 1)
        _ = try await call("open_map", ["map": "M", "filter": "Shopping"])
        do { _ = try await call("open_map", ["map": "M", "filter": "x"]); XCTFail() } catch { XCTAssertTrue((error as! AITools.Problem).message.contains("There are: Shopping")) }
    }

    func testInTheEditor() throws {
        let s = store(), doc = MindMapDocument(root: map), ui = EditorUIState()
        s.save(SavedFilter(name: "Shopping", filter: TopicFilter(tags: ["buy"]), tint: .green)); s.save(SavedFilter(name: "Area X", filter: TopicFilter(tags: ["x"]), tint: .purple))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: ContentView(document: doc, ui: ui, filters: s)); window.layoutIfNeeded()
        defer { window.contentView = nil }
        func settle(_ t: TimeInterval = 0.5) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }
        func shoot(_ name: String) throws {
            guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
            let view = window.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png"))
        }
        settle(0.8); try shoot("colors")
        ui.filter = TopicFilter(tasks: .open); settle(); try shoot("filtered")
        ui.hidesOthers = true; settle(); try shoot("hidden")
        ui.filter = TopicFilter(tags: ["buy"]); settle()
        doc.apply("Untag", undo: nil) { m in m.children[0].children[0].title = "milk"; m.children[0].children[1].title = "eggs"; m.children[1].children[1].title = "b" }; settle()
        XCTAssertNil(ui.filter, "nothing has that tag anymore"); XCTAssertFalse(window.isVisible)
        if let out = ProcessInfo.processInfo.environment["OUT"] {
            var draft = s.filters[0]; draft.filter.tags = ["buy", "urgent"]
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 480), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: FilterEditor(draft: .constant(draft), tagText: .constant("buy, urgent"), isNew: false, count: 2, save: {}, delete: {}, cancel: {})); w.layoutIfNeeded(); settle()
            let v = w.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/filtereditor.png")); w.contentView = nil
        }
    }
}
