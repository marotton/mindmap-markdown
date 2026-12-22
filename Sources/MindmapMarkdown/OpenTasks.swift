import SwiftUI

/// The tasks to do in many maps, grouped by map.
enum OpenTasks {
    struct Item: Identifiable, Equatable {
        let file: URL
        let path: [Int]
        let topic: MindNode
        /// The topics it's under, without the center.
        let above: [String]
        var id: String { file.path + "|" + path.map(String.init).joined(separator: ".") }
    }
    struct Group: Identifiable, Equatable {
        let file: URL
        let name: String
        let items: [Item]
        var id: String { file.path }
    }

    /// Tasks that have every typed word in their title, in the topics above or in the map's name.
    static func groups(in maps: [(file: URL, root: MindNode)], matching query: String = "") -> [Group] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        func baseName(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }
        let twins = Dictionary(grouping: maps) { baseName($0.file).lowercased() }.filter { $0.value.count > 1 }
        return maps.map { map in
            let base = baseName(map.file)
            // Maps in different folders can share a name.
            let name = twins[base.lowercased()] == nil ? base : "\(base) (\(map.file.deletingLastPathComponent().lastPathComponent))"
            let inbox = map.root.children.first { $0.title == MindNode.inboxTitle && !$0.children.isEmpty }?.id
            var items: [Item] = []
            func visit(_ n: MindNode, _ path: [Int], _ above: [String]) {
                if n.isDone == false {
                    let text = ([n.shown, name] + above).joined(separator: " ").lowercased()
                    if words.allSatisfy({ text.contains($0) }) { items.append(Item(file: map.file, path: path, topic: n, above: above)) }
                }
                let below = path.isEmpty ? [] : above + [n.id == inbox ? "Brain Dump" : n.shown]
                for (i, child) in n.children.enumerated() { visit(child, path + [i], below) }
            }
            visit(map.root, [], [])
            return Group(file: map.file, name: name, items: items)
        }
        .filter { !$0.items.isEmpty }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Keeps the list up to date. Open maps count as they are on screen, saved or not.
@MainActor final class OpenTasksModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { highlighted = 0; update() } } }
    @Published var highlighted = 0
    @Published var focusRequest = 1
    @Published private(set) var groups: [OpenTasks.Group] = []
    @Published private(set) var isReading = true
    private(set) var home: URL?
    private let index = MapIndex()
    private var known: Set<URL> = [], waiting: DispatchWorkItem?, reading: Task<Void, Never>?
    /// The maps that have a window. Tests bring their own.
    var live: () -> [URL: MindNode] = { OpenMaps.roots }

    var items: [OpenTasks.Item] { groups.flatMap(\.items) }
    var folderName: String { home.map { MapLibrary.folder(for: $0).lastPathComponent } ?? "" }

    /// Reads the maps in the same vault or folder as `file`.
    func refresh(near file: URL? = nil) {
        if let file {
            if home.map(MapLibrary.folder) != MapLibrary.folder(for: file) { groups = []; isReading = true }
            home = file
        }
        known = Set(live().keys)
        index.refresh(for: home)
        reading?.cancel()
        reading = Task {
            await index.finish()
            guard !Task.isCancelled else { return }
            isReading = false
            update()
        }
    }

    func finish() async { await reading?.value }

    func update() {
        let open = live()
        let new = OpenTasks.groups(in: index.maps.map { ($0.file, open[OpenMaps.key($0.file)] ?? $0.root) }, matching: query)
        if new != groups { groups = new }
        highlighted = min(highlighted, max(items.count - 1, 0))
    }

    /// A map on screen changed, opened or closed.
    func mapsChanged() {
        waiting?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // What a map that just closed looks like is in its file now.
            if Set(self.live().keys) != self.known { self.refresh() } else { self.update() }
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func move(_ step: Int) { highlighted = min(max(highlighted + step, 0), max(items.count - 1, 0)) }
}

struct OpenTasksView: View {
    @ObservedObject var model: OpenTasksModel
    let open: (OpenTasks.Item) -> Void
    let close: () -> Void
    @AppStorage("theme") private var themeID = ThemeLibrary.defaultID
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = Theme(ThemeLibrary.named(themeID), dark: colorScheme == .dark), items = model.items
        let chosen = items.indices.contains(model.highlighted) ? items[model.highlighted].id : nil
        VStack(alignment: .leading, spacing: 0) {
            CommandField(text: $model.query, placeholder: "Find a task, #tag or map", focusRequest: model.focusRequest, onSubmit: {
                if model.items.indices.contains(model.highlighted) { open(model.items[model.highlighted]) }
            }, onCancel: { if model.query.isEmpty { close() } else { model.query = "" } }, onMove: model.move)
                .frame(height: 20)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1.5))
                .padding(.horizontal, 16).padding(.top, 14)
            Text(summary(items.count)).font(.callout).foregroundStyle(theme.muted)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.groups) { group in
                            HStack(alignment: .firstTextBaseline) {
                                Text(group.name).font(.headline).lineLimit(1)
                                Spacer()
                                Text("\(group.items.count)").monospacedDigit().foregroundStyle(theme.muted)
                            }
                            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { row($0, isChosen: $0.id == chosen, theme) }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 14)
                }
                .onChange(of: chosen) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.text)
        .background(LinearGradient(colors: theme.background, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    private func summary(_ count: Int) -> String {
        if model.isReading && count == 0 { return "Reading your maps…" }
        if count == 0 { return model.query.isEmpty ? "No tasks to do in the maps in “\(model.folderName)”." : "No task to do matches “\(model.query)”." }
        let maps = model.groups.count
        return "\(count) \(count == 1 ? "task" : "tasks") to do in \(maps) \(maps == 1 ? "map" : "maps")"
    }

    private func row(_ item: OpenTasks.Item, isChosen: Bool, _ theme: Theme) -> some View {
        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.topic.shown.isEmpty ? "Untitled" : item.topic.shown).font(.system(size: 14)).multilineTextAlignment(.leading)
                if !item.above.isEmpty {
                    Text(item.above.joined(separator: " › ")).font(.callout).foregroundStyle(theme.muted).lineLimit(1).truncationMode(.head)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(isChosen ? theme.accent.opacity(0.14) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(item.id)
        .help("Show in the map")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The window with the list. It stays open while you go from map to map.
@MainActor final class OpenTasksWindow: NSObject, NSWindowDelegate {
    static let shared = OpenTasksWindow()
    private var window: NSWindow?, model: OpenTasksModel?, watch: NSObjectProtocol?

    func show(near file: URL) {
        let model = self.model ?? OpenTasksModel()
        model.refresh(near: file)
        if let window { model.focusRequest += 1; window.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Tasks in All Maps"
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 280, height: 240)
        window.contentView = NSHostingView(rootView: OpenTasksView(model: model, open: { item in
            // The map may have changed since, so the topic is looked for by its words too.
            MapOpener.open(TopicLink(file: item.file, topic: item.topic, at: item.path))
        }, close: { [weak window] in window?.performClose(nil) }))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Tasks in All Maps")
        watch = NotificationCenter.default.addObserver(forName: OpenMaps.changed, object: nil, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.mapsChanged() }
        }
        self.window = window
        self.model = model
        window.makeKeyAndOrderFront(nil)
    }

    /// Files can have changed while another window or app was in front.
    func windowDidBecomeKey(_ notification: Notification) { model?.refresh() }

    func windowWillClose(_ notification: Notification) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil; window = nil; model = nil
    }
}
