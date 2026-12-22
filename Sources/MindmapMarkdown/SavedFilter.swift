import SwiftUI

/// A named filter. It works in every map, and is kept in the app's settings rather than in a file.
struct SavedFilter: Codable, Identifiable, Equatable {
    /// Marks matching topics on every map, all the time.
    enum Tint: String, Codable, CaseIterable, Identifiable {
        case red, orange, yellow, green, blue, purple
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        /// Strong enough to see on a light or dark background, behind text or around a branch.
        func color(dark: Bool) -> Color {
            let hex: String
            switch self {
            case .red: hex = dark ? "#FF6B61" : "#D92D20"
            case .orange: hex = dark ? "#FF9F43" : "#D9650B"
            case .yellow: hex = dark ? "#FFD84D" : "#C99700"
            case .green: hex = dark ? "#4CD07D" : "#1E8E4A"
            case .blue: hex = dark ? "#5AA9FF" : "#1F6FD6"
            case .purple: hex = dark ? "#C08BFF" : "#7E3FC8"
            }
            return Color(hex: hex) ?? .gray
        }
    }

    var id = UUID()
    var name = ""
    var filter = TopicFilter()
    var tint: Tint?
}

extension TopicFilter {
    /// What it looks for, in words.
    var summary: String {
        [tasks == .any ? nil : tasks.label, tags.isEmpty ? nil : tags.map { "#" + $0 }.joined(separator: needsEveryTag ? " and " : " or "),
         words.isEmpty ? nil : "“\(words)”"].compactMap { $0 }.joined(separator: ", ")
    }

    static func tags(in text: String) -> [String] {
        var seen: Set<String> = []
        return text.split { $0.isWhitespace || $0 == "," }.map { $0.drop { $0 == "#" }.lowercased() }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

extension MindNode {
    /// Every topic a filter finds.
    func matches(_ filter: TopicFilter) -> [UUID] {
        guard !filter.isEmpty else { return [] }
        var ids: [UUID] = []
        func visit(_ n: MindNode) { if filter.matches(n) { ids.append(n.id) }; n.children.forEach(visit) }
        visit(self)
        return ids
    }

    /// Folded topics that hide any of these.
    func foldedAbove(_ topics: [UUID]) -> Set<UUID> {
        let wanted = Set(topics)
        var ids: Set<UUID> = []
        @discardableResult func visit(_ n: MindNode) -> Bool {
            let below = n.children.map(visit).contains(true)
            if below, n.collapsed { ids.insert(n.id) }
            return below || wanted.contains(n.id)
        }
        visit(self)
        return ids
    }

    /// The map with only these topics and what's above them.
    func keeping(_ topics: Set<UUID>) -> MindNode {
        let keep = withParents(topics)
        func prune(_ n: MindNode) -> MindNode {
            var out = n
            out.children = n.children.filter { keep.contains($0.id) }.map(prune)
            return out
        }
        return prune(self)
    }

    /// Colors from saved filters. The first one that matches a topic decides.
    func tints(_ filters: [SavedFilter]) -> [UUID: SavedFilter] {
        let colored = filters.filter { $0.tint != nil && !$0.filter.isEmpty }
        guard !colored.isEmpty else { return [:] }
        var out: [UUID: SavedFilter] = [:]
        func visit(_ n: MindNode) {
            out[n.id] = colored.first { $0.filter.matches(n) }
            n.children.forEach(visit)
        }
        visit(self)
        return out
    }
}

@MainActor final class FilterStore: ObservableObject {
    static let shared = FilterStore()
    static let key = "savedFilters"

    @Published private(set) var filters: [SavedFilter]
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        filters = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([SavedFilter].self, from: $0) } ?? []
    }

    /// Adds a filter, or replaces the one it's a new version of. Names stay different, because
    /// commands and AI apps go by them.
    func save(_ filter: SavedFilter) {
        var new = filter
        new.name = new.name.trimmingCharacters(in: .whitespaces)
        if new.name.isEmpty { new.name = new.filter.summary }
        let base = new.name
        var n = 2
        while filters.contains(where: { $0.id != new.id && $0.name.lowercased() == new.name.lowercased() }) { new.name = "\(base) \(n)"; n += 1 }
        if let i = filters.firstIndex(where: { $0.id == new.id }) { filters[i] = new } else { filters.append(new) }
        store()
    }

    func remove(_ id: UUID) {
        filters.removeAll { $0.id == id }
        store()
    }

    /// Earlier ones win when two would color the same topic.
    func move(_ id: UUID, by step: Int) {
        guard let i = filters.firstIndex(where: { $0.id == id }), filters.indices.contains(i + step) else { return }
        filters.swapAt(i, i + step)
        store()
    }

    func named(_ name: String) -> SavedFilter? { filters.first { $0.name.lowercased() == name.lowercased() } }

    private func store() {
        do { defaults.set(try JSONEncoder().encode(filters), forKey: Self.key) }
        catch { NSLog("Mindmap Markdown: couldn't save the filters: \(error.localizedDescription)") }
    }
}

/// Makes or changes one filter.
struct FilterEditor: View {
    @Binding var draft: SavedFilter
    @Binding var tagText: String
    let isNew: Bool
    let count: Int
    let save: () -> Void
    let delete: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Name", text: $draft.name, prompt: Text(draft.filter.isEmpty ? "Shopping" : draft.filter.summary))
                Section("Find topics with") {
                    Picker("Tasks", selection: $draft.filter.tasks) { ForEach(TopicFilter.Tasks.allCases) { Text($0.label).tag($0) } }
                    TextField("Tags", text: $tagText, prompt: Text("buy, urgent"))
                    if draft.filter.tags.count > 1 {
                        Picker("Match", selection: $draft.filter.needsEveryTag) { Text("Any tag").tag(false); Text("Every tag").tag(true) }
                    }
                    TextField("Words", text: $draft.filter.words, prompt: Text("In the topic or its note"))
                }
                Section {
                    Picker("Color", selection: $draft.tint) {
                        Text("None").tag(SavedFilter.Tint?.none)
                        ForEach(SavedFilter.Tint.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                } footer: {
                    Text("Colors matching topics in every map, all the time. The map’s file isn’t changed.")
                }
            }
            .formStyle(.grouped)
            HStack {
                if !isNew { Button("Delete Filter", role: .destructive, action: delete) }
                Text(draft.filter.isEmpty ? "Choose what to look for." : "Finds \(count) in this map").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(draft.filter.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 440, height: 480)
        .onChange(of: tagText) { _, text in draft.filter.tags = TopicFilter.tags(in: text) }
    }
}

/// Says what's being filtered while a filter is on.
struct FilterBar: View {
    let title: String
    let count: Int
    @Binding var hidesOthers: Bool
    let canSave: Bool
    let select: () -> Void
    let save: () -> Void
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(.secondary)
            Text(title).fontWeight(.semibold).lineLimit(1).frame(maxWidth: 220, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            Text(count == 1 ? "1 topic" : "\(count) topics").foregroundStyle(.secondary).monospacedDigit()
            Picker("Others", selection: $hidesOthers) { Text("Fade others").tag(false); Text("Hide others").tag(true) }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            Button("Select", action: select).disabled(count == 0).help("Select them all, to change them together")
            if canSave { Button("Save…", action: save) }
            Button(action: clear) { Image(systemName: "xmark") }.help("Show everything (Esc)").accessibilityLabel("Turn off the filter")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
    }
}

/// What the colors on the map mean. Clicking one filters by it.
struct FilterKey: View {
    let filters: [SavedFilter]
    let isDark: Bool
    let text: Color
    let pick: (SavedFilter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(filters) { f in
                Button { pick(f) } label: {
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 3).fill(f.tint?.color(dark: isDark) ?? .clear).frame(width: 12, height: 12)
                        Text(f.name).font(.callout).foregroundStyle(text).lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show only these")
            }
        }
        .padding(12)
    }
}
