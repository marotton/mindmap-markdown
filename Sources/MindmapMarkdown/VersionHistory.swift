import SwiftUI

/// An earlier version of a map, kept by the Mac each time the file is saved.
struct MapVersion: Identifiable {
    let id: URL                // where the Mac keeps this version
    let date: Date

    /// Newest first.
    static func all(of file: URL) -> [MapVersion] {
        (NSFileVersion.otherVersionsOfItem(at: file) ?? [])
            .map { MapVersion(id: $0.url, date: $0.modificationDate ?? .distantPast) }
            .sorted { $0.date > $1.date }
    }

    func load(name: String) -> MindNode? {
        guard let text = try? String(contentsOf: id, encoding: .utf8) else { return nil }
        return MarkdownCodec.parse(text, fallbackTitle: name)
    }

    /// How many topics each side has that the other doesn't, going by their words and notes.
    static func difference(_ old: MindNode, _ now: MindNode) -> (onlyThen: Int, onlyNow: Int) {
        func count(_ n: MindNode, into counts: inout [String: Int]) {
            counts[n.title + "\n" + n.note, default: 0] += 1
            n.children.forEach { count($0, into: &counts) }
        }
        var a: [String: Int] = [:], b: [String: Int] = [:]
        count(old, into: &a); count(now, into: &b)
        return (a.reduce(0) { $0 + max(0, $1.value - (b[$1.key] ?? 0)) }, b.reduce(0) { $0 + max(0, $1.value - (a[$1.key] ?? 0)) })
    }

    static func summary(_ old: MindNode, _ now: MindNode) -> String {
        let d = difference(old, now)
        if d.onlyThen == 0 && d.onlyNow == 0 { return old.sameContent(as: now) ? "Same as now" : "Same topics, arranged differently" }
        func topics(_ n: Int) -> String { n == 1 ? "1 topic" : "\(n) topics" }
        return [d.onlyThen > 0 ? "\(topics(d.onlyThen)) not in the map now" : nil,
                d.onlyNow > 0 ? "\(topics(d.onlyNow)) added or changed since" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

extension MindNode {
    /// Compares words, notes and order. Folding and identity don't count.
    func sameContent(as other: MindNode) -> Bool {
        title == other.title && note == other.note && children.count == other.children.count
            && zip(children, other.children).allSatisfy { $0.sameContent(as: $1) }
    }
}

@MainActor final class HistoryState: ObservableObject {
    @Published var selected: URL?
    @Published private(set) var maps: [URL: MindNode] = [:]
    let versions: [MapVersion]
    private let name: String

    init(versions: [MapVersion], name: String) {
        self.versions = versions
        self.name = name
        select(versions.first)
    }

    func select(_ version: MapVersion?) {
        guard let version else { return }
        if maps[version.id] == nil { maps[version.id] = version.load(name: name) }
        selected = version.id
    }

    var map: MindNode? { selected.flatMap { maps[$0] } }
}

struct HistoryView: View {
    @StateObject private var state: HistoryState
    let current: MindNode
    let theme: Theme
    let style: LayoutStyle
    /// What AI apps changed in a version, if anything.
    let aiChanges: (MapVersion) -> String?
    let restore: (MindNode) -> Void
    let close: () -> Void

    init(versions: [MapVersion], name: String, current: MindNode, theme: Theme, style: LayoutStyle, aiChanges: @escaping (MapVersion) -> String? = { _ in nil },
         restore: @escaping (MindNode) -> Void, close: @escaping () -> Void) {
        _state = StateObject(wrappedValue: HistoryState(versions: versions, name: name))
        self.current = current; self.theme = theme; self.style = style; self.aiChanges = aiChanges; self.restore = restore; self.close = close
    }

    var body: some View {
        VStack(spacing: 0) {
            if state.versions.isEmpty {
                VStack(spacing: 8) {
                    Text("No earlier versions yet").font(.headline)
                    Text("Your Mac keeps one each time this map is saved here.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    List(state.versions, selection: Binding(get: { state.selected }, set: { id in
                        state.select(state.versions.first { $0.id == id })
                    })) { version in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(version.date.formatted(date: .abbreviated, time: .shortened))
                            if let changes = aiChanges(version) { Text(changes).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        .padding(.vertical, 3)
                    }
                    .frame(width: 220)
                    Divider()
                    preview
                }
            }
            Divider()
            HStack {
                if let map = state.map { Text(MapVersion.summary(map, current)).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Restore This Version") { if let map = state.map { restore(map) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.map.map { $0.sameContent(as: current) } ?? true)
            }
            .padding(14)
        }
        .frame(width: 900, height: 560)
    }

    @ViewBuilder private var preview: some View {
        if let map = state.map {
            GeometryReader { space in
                let layout = MindLayout(root: map, style: style, look: theme.look)
                let scale = min(1, space.size.width / layout.size.width, space.size.height / layout.size.height)
                MapCanvas(layout: layout, theme: theme)
                    .scaleEffect(scale)
                    .frame(width: space.size.width, height: space.size.height)
            }
            .background(LinearGradient(colors: theme.background, startPoint: .top, endPoint: .bottom))
            .clipped()
            .environment(\.colorScheme, theme.isDark ? .dark : .light)
        } else {
            Text("This version can’t be read.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
