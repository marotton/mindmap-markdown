import SwiftUI

/// The tasks to do in many maps: those with a date by day, then the others by map.
enum OpenTasks {
    struct Item: Identifiable, Equatable {
        let file: URL
        let map: String
        let path: [Int]
        let topic: MindNode
        /// The whole map, as it was when the list was made.
        let root: MindNode
        /// The topics it's under, without the center.
        let above: [String]
        /// How many tasks before it say the same in the same place.
        var twin = 0
        var id: String { file.path + "|" + path.map(String.init).joined(separator: ".") }
        /// Stays the same when the map changes around it.
        var key: String { ([file.path] + above + [topic.shown] + (twin == 0 ? [] : [String(twin)])).joined(separator: "\n") }
    }
    struct Group: Identifiable, Equatable {
        let id: String
        let name: String
        let items: [Item]
        var isLate = false
        /// The heading names the map, or else each task does.
        var isMap = true
    }

    /// Tasks that have every typed word in their title, in the topics above, in the map's name or in the date.
    /// `kept` are ones just marked done, which stay in the list for a while.
    static func groups(in maps: [(file: URL, root: MindNode)], matching query: String = "", today: DueDate = .today, keeping kept: Set<String> = []) -> [Group] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        func baseName(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }
        let twins = Dictionary(grouping: maps) { baseName($0.file).lowercased() }.filter { $0.value.count > 1 }
        var dated: [(item: Item, due: DueDate)] = []
        let byMap = maps.map { map in
            let base = baseName(map.file)
            // Maps in different folders can share a name.
            let name = twins[base.lowercased()] == nil ? base : "\(base) (\(map.file.deletingLastPathComponent().lastPathComponent))"
            let inbox = map.root.children.first { $0.title == MindNode.inboxTitle && !$0.children.isEmpty }?.id
            var items: [Item] = [], seen: [String: Int] = [:]
            func visit(_ n: MindNode, _ path: [Int], _ above: [String]) {
                if let done = n.isDone {
                    var item = Item(file: map.file, map: name, path: path, topic: n, root: map.root, above: above)
                    let due = n.due, key = item.key
                    item.twin = seen[key, default: 0]
                    seen[key] = item.twin + 1
                    let text = ([n.shown, name] + above + (due.map { [$0.iso, $0.label(today: today)] } ?? [])).joined(separator: " ").lowercased()
                    if !done || kept.contains(item.key), words.allSatisfy({ text.contains($0) }) {
                        if let due { dated.append((item, due)) } else { items.append(item) }
                    }
                }
                let below = path.isEmpty ? [] : above + [n.id == inbox ? "Brain Dump" : n.shown]
                for (i, child) in n.children.enumerated() { visit(child, path + [i], below) }
            }
            visit(map.root, [], [])
            return Group(id: map.file.path, name: name, items: items)
        }
        .filter { !$0.items.isEmpty }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        // In order of the day, and otherwise of the map.
        let sorted = dated.enumerated().sorted { a, b in
            if a.element.due != b.element.due { return a.element.due < b.element.due }
            let order = a.element.item.map.localizedStandardCompare(b.element.item.map)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
        let week = today.adding(.day, 7)
        let days: [(String, (DueDate) -> Bool)] = [("Overdue", { $0 < today }), ("Today", { $0 == today }), ("Next 7 Days", { $0 > today && $0 <= week }), ("Later", { $0 > week })]
        return days.map { name, fits in Group(id: name, name: name, items: sorted.filter { fits($0.due) }.map(\.item), isLate: name == "Overdue", isMap: false) }
            .filter { !$0.items.isEmpty } + byMap
    }

    enum Change: Equatable, Sendable {
        case done(Bool), due(DueDate?)
        var name: String {
            switch self {
            case .done(let done): return done ? "Complete Task" : "Reopen Task"
            case .due(let due): return due == nil ? "Remove Due Date" : "Set Due Date"
            }
        }
        func apply(to topic: inout MindNode) {
            switch self {
            case .done(let done): topic.setDone(done)
            case .due(let due): topic.setDue(due)
            }
        }
    }

    struct Gone: LocalizedError {
        let title: String
        var errorDescription: String? { "“\(title)” has changed in its map, so it was left as it is." }
    }

    /// Where the task is now. The map may have changed since the list was made, and changing another
    /// task by mistake would be worse than changing none.
    static func place(of item: Item, in map: MindNode, searching: Bool = true) -> [Int]? {
        func fits(_ n: MindNode) -> Bool { n.shown == item.topic.shown && n.isDone == item.topic.isDone && n.due == item.topic.due }
        let path = map.path(of: item.topic, from: item.root, at: item.path, where: fits)
        return searching || path == item.path ? path : nil
    }

    static func change(_ item: Item, _ change: Change, in map: inout MindNode) throws {
        guard let path = place(of: item, in: map) else { throw Gone(title: item.topic.shown) }
        change.apply(to: &map[path: path])
    }
}

/// Keeps the list up to date. Open maps count as they are on screen, saved or not.
@MainActor final class OpenTasksModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { highlighted = 0; update() } } }
    @Published var highlighted = 0
    @Published var focusRequest = 1
    @Published private(set) var groups: [OpenTasks.Group] = []
    @Published private(set) var isReading = true
    /// Why the last change couldn't be made.
    @Published private(set) var problem: String?
    private(set) var home: URL?
    private let index = MapIndex()
    private var known: Set<URL> = [], waiting: DispatchWorkItem?, reading: Task<Void, Never>?
    private var kept: Set<String> = []
    private var saving: Task<Void, Never>?, changes = 0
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

    /// Lets go of what was marked done, when the person comes back to the list.
    func startOver() {
        kept = []
        problem = nil
        refresh()
    }

    func finish() async { await saving?.value; await reading?.value }

    func update() {
        let open = live()
        let new = OpenTasks.groups(in: index.maps.map { ($0.file, open[OpenMaps.key($0.file)] ?? $0.root) }, matching: query, keeping: kept)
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

    // MARK: Changing tasks

    func toggle(_ item: OpenTasks.Item) { change(item) { .done($0.topic.isDone == false) } }

    /// Changes the task in its map. They take turns, so each starts from what the last one left.
    func change(_ item: OpenTasks.Item, _ change: OpenTasks.Change) { self.change(item) { _ in change } }

    private func change(_ item: OpenTasks.Item, _ choose: @escaping (OpenTasks.Item) -> OpenTasks.Change) {
        problem = nil
        changes += 1
        let number = changes, before = saving
        saving = Task {
            await before?.value
            // A second click can come before the first is saved. It's about what the first one left.
            let item = items.first { $0.id == item.id && $0.key == item.key } ?? item
            let change = choose(item)
            do {
                if case .done(true) = change { kept.insert(item.key) }
                if let open = OpenMaps.find(item.file) { try Self.change(item, change, in: open) }
                else {
                    let file = item.file
                    let map = try await Task.detached(priority: .userInitiated) { try MapStore.update(file) { try OpenTasks.change(item, change, in: &$0) } }.value
                    index.put(map, for: file)
                    follow(item, change, number)
                }
            } catch {
                kept.remove(item.key)
                NSLog("Mindmap Markdown: couldn't change a task in \(item.file.lastPathComponent): \(error.localizedDescription)")
                problem = error.localizedDescription
                refresh()
            }
            update()
        }
    }

    private static func change(_ item: OpenTasks.Item, _ change: OpenTasks.Change, in open: OpenMaps.Map) throws {
        guard let path = OpenTasks.place(of: item, in: open.document.root) else { throw OpenTasks.Gone(title: item.topic.shown) }
        let id = open.document.root[path: path].id
        open.document.apply(change.name, undo: open.undo) { $0.update(id) { change.apply(to: &$0) } }
    }

    /// The map may have been opened from the old file while the new one was being written. Look now,
    /// and once more after a window that was still opening has had time to appear.
    private func follow(_ item: OpenTasks.Item, _ change: OpenTasks.Change, _ number: Int) {
        Task {
            for wait in [0, 1.5] {
                try? await Task.sleep(for: .seconds(wait))
                // Only in the same place, or this could change another task with the same words.
                guard number == changes, let open = OpenMaps.find(item.file),
                      OpenTasks.place(of: item, in: open.document.root, searching: false) != nil else { continue }
                try? Self.change(item, change, in: open)
            }
        }
    }
}

struct OpenTasksView: View {
    @ObservedObject var model: OpenTasksModel
    let open: (OpenTasks.Item) -> Void
    let close: () -> Void
    @AppStorage("theme") private var themeID = ThemeLibrary.defaultID
    @Environment(\.colorScheme) private var colorScheme

    private var chosen: OpenTasks.Item? { model.items.indices.contains(model.highlighted) ? model.items[model.highlighted] : nil }

    var body: some View {
        let theme = Theme(ThemeLibrary.named(themeID), dark: colorScheme == .dark), chosen = chosen?.id
        VStack(alignment: .leading, spacing: 0) {
            CommandField(text: $model.query, placeholder: "Find a task, #tag or map", focusRequest: model.focusRequest, onSubmit: {
                if let item = self.chosen { open(item) }
            }, onCancel: { if model.query.isEmpty { close() } else { model.query = "" } }, onMove: model.move)
                .frame(height: 20)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: 1.5))
                .padding(.horizontal, 16).padding(.top, 14)
                .background {
                    // The same key as on the map.
                    Button("Mark as Done") { if let item = self.chosen { model.toggle(item) } }
                        .keyboardShortcut(.return, modifiers: .command).opacity(0).accessibilityHidden(true)
                }
            Text(summary).font(.callout).foregroundStyle(theme.muted)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.groups) { group in
                            HStack(alignment: .firstTextBaseline) {
                                if group.isLate {
                                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(SavedFilter.Tint.red.color(dark: theme.isDark)).accessibilityHidden(true)
                                }
                                Text(group.name).font(.headline).lineLimit(1)
                                Spacer()
                                Text("\(group.items.filter { $0.topic.isDone == false }.count)").monospacedDigit().foregroundStyle(theme.muted)
                            }
                            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { row($0, in: group, isChosen: $0.id == chosen, theme) }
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
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in model.update() }
    }

    private var summary: String {
        let todo = model.items.filter { $0.topic.isDone == false }, count = todo.count
        if model.isReading && count == 0 { return "Reading your maps…" }
        if count == 0 { return model.query.isEmpty ? "No tasks to do in the maps in “\(model.folderName)”." : "No task to do matches “\(model.query)”." }
        let maps = Set(todo.map(\.file)).count
        return "\(count) \(count == 1 ? "task" : "tasks") to do in \(maps) \(maps == 1 ? "map" : "maps")"
    }

    private func row(_ item: OpenTasks.Item, in group: OpenTasks.Group, isChosen: Bool, _ theme: Theme) -> some View {
        let isDone = item.topic.isDone == true, where_ = (group.isMap ? [] : [item.map]) + item.above
        return HStack(alignment: .top, spacing: 0) {
            Button { model.toggle(item) } label: {
                Image(systemName: isDone ? "checkmark.square.fill" : "square").font(.system(size: 15))
                    .foregroundStyle(isDone ? theme.muted : theme.text)
                    .padding(.leading, 8).padding(.trailing, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isDone ? "Mark as not done" : "Mark as done (⌘↩)")
            .accessibilityLabel((isDone ? "Mark as not done: " : "Mark as done: ") + item.topic.shown)
            Button { open(item) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.topic.shown.isEmpty ? "Untitled" : item.topic.shown).font(.system(size: 14)).multilineTextAlignment(.leading)
                            .strikethrough(isDone).foregroundStyle(isDone ? theme.muted : theme.text)
                        if !where_.isEmpty {
                            Text(where_.joined(separator: " › ")).font(.callout).foregroundStyle(theme.muted).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                    if let due = item.topic.due, group.name != "Today" {
                        Text(due.label()).font(.callout).monospacedDigit().foregroundStyle(theme.muted).fixedSize().help(due.spelledOut)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show in the map")
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(isChosen ? theme.accent.opacity(0.14) : .clear))
        .id(item.id)
        .contextMenu {
            Button(isDone ? "Mark as Not Done" : "Mark as Done") { model.toggle(item) }
            Menu("Due Date") {
                Button("Today") { model.change(item, .due(.today)) }
                Button("Tomorrow") { model.change(item, .due(DueDate.today.adding(.day, 1))) }
                Button("Next Week") { model.change(item, .due(DueDate.today.nextWeek)) }
                if item.topic.due != nil { Divider(); Button("No Date") { model.change(item, .due(nil)) } }
            }
            Button("Show in Map") { open(item) }
        }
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
    func windowDidBecomeKey(_ notification: Notification) { model?.startOver() }

    func windowWillClose(_ notification: Notification) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil; window = nil; model = nil
    }
}
