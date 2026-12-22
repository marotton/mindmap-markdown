import AppKit

/// The maps that have a window, so other parts of the app can change them safely.
@MainActor enum OpenMaps {
    private struct Entry { weak var document: MindMapDocument?; weak var window: NSWindow?; weak var ui: EditorUIState? }
    private static var entries: [Entry] = []

    struct Map { let file: URL; let document: MindMapDocument; let undo: UndoManager?; let ui: EditorUIState; let window: NSWindow
        var style: LayoutStyle { UserDefaults.standard.string(forKey: "layoutStyle").flatMap(LayoutStyle.init) ?? .balanced }
    }

    static func register(_ document: MindMapDocument, _ window: NSWindow, _ ui: EditorUIState) {
        entries.removeAll { $0.document == nil || $0.window == nil || $0.window === window }
        entries.append(Entry(document: document, window: window, ui: ui))
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static var all: [Map] {
        entries.compactMap { entry in
            guard let document = entry.document, let window = entry.window, let ui = entry.ui,
                  let holder = NSDocumentController.shared.document(for: window), let file = holder.fileURL else { return nil }
            return Map(file: file, document: document, undo: holder.undoManager, ui: ui, window: window)
        }
    }

    static var files: [URL] { all.map(\.file) }

    /// Sent when a map with a window changes, opens or closes.
    static let changed = Notification.Name("MindmapMarkdown.mapsChanged")
    nonisolated static func key(_ file: URL) -> URL { file.resolvingSymlinksInPath().standardizedFileURL }
    /// Open maps as they are now, saved or not.
    static var roots: [URL: MindNode] { Dictionary(all.map { (key($0.file), $0.document.root) }) { a, _ in a } }

    static func find(_ file: URL) -> Map? {
        let wanted = file.resolvingSymlinksInPath().standardizedFileURL
        return all.first { $0.file.resolvingSymlinksInPath().standardizedFileURL == wanted }
    }

    /// The map in the frontmost window, even while another app is in use.
    static var front: Map? {
        let open = all
        return NSApplication.shared.orderedWindows.lazy.compactMap { window in open.first { $0.window === window } }.first
    }

    /// Marks topics an AI app just changed, until the person selects something.
    static func mark(_ topics: [UUID], _ file: URL) {
        guard let map = find(file) else { return }
        map.ui.marked = Set(topics)
    }

    static func display(_ display: AITools.Display, _ file: URL) {
        guard let map = find(file) else { return }
        if let style = display.style { UserDefaults.standard.set(style.rawValue, forKey: "layoutStyle") }
        if let levels = display.levels { map.document.apply("Fold", undo: map.undo) { $0.fold(toLevel: levels == 0 ? nil : levels) } }
        if let topic = display.topic {
            var node: MindNode? = map.document.review.draft
            for i in topic { node = node.flatMap { $0.children.indices.contains(i) ? $0.children[i] : nil } }
            map.ui.revealRequest = node?.id
        }
        if let focus = display.focus { map.ui.focusMode = focus }
        if display.showsAll { map.ui.filter = nil }
        if let filter = display.filter { map.ui.filter = filter.filter }
        map.window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
