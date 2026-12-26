import SwiftUI

/// One thing you can do to a map. The menu bar, the keyboard and the command palette all
/// read the same list, so a command can't be in one and missing from another.
struct MapCommand: Identifiable {
    enum Group: Int, CaseIterable { case review, edit, clipboard, find, present, branch, connect, link, view, fold, filter, history, export, print }

    let title: String
    let group: Group
    var key: KeyboardShortcut? = nil
    var enabled = true
    let run: () -> Void
    var id: String { title }

    var shortcutText: String {
        guard let key else { return "" }
        let mods = key.modifiers
        return (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "")
            + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.command) ? "⌘" : "")
            + (key.key == .return ? "↩" : key.key == .delete ? "⌫" : String(key.key.character).uppercased())
    }

    /// Titles that contain every typed word, best match first.
    static func rank(_ query: String, _ titles: [String]) -> [Int] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return Array(titles.indices) }
        return titles.indices.compactMap { i -> (Int, Int)? in
            let title = titles[i].lowercased()
            guard words.allSatisfy({ title.contains($0) }) else { return nil }
            return (i, title.hasPrefix(words[0]) ? 0 : title.contains(" " + words[0]) ? 1 : 2)
        }
        .sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
    }
}

/// What the menu bar needs from the front window.
struct MapCommands {
    let list: [MapCommand]
    let print: () -> Void
    let openPalette: () -> Void
}

private struct MapCommandsKey: FocusedValueKey { typealias Value = MapCommands }
extension FocusedValues {
    var mapCommands: MapCommands? {
        get { self[MapCommandsKey.self] }
        set { self[MapCommandsKey.self] = newValue }
    }
}

struct MapMenu: Commands {
    @FocusedValue(\.mapCommands) private var commands

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Import OPML or FreeMind…") { MapOpener.importFile() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("View Mermaid Charts…") { MermaidViewer.chooseFile() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
        }
        CommandGroup(before: .newItem) {
            Button("Capture a Thought…") { CapturePanel.shared.toggle() }
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { commands?.print() }.keyboardShortcut("p").disabled(commands == nil)
        }
        CommandGroup(after: .toolbar) { TopBarToggle() }     // in the View menu
        CommandMenu("Map") {
            Button("Commands…") { commands?.openPalette() }
                .keyboardShortcut("k").disabled(commands == nil)
            ForEach(MapCommand.Group.allCases.filter { $0 != .filter && $0 != .print }, id: \.self) { group in
                Divider()
                ForEach(commands?.list.filter { $0.group == group } ?? []) { c in
                    Button(c.title, action: c.run).keyboardShortcut(c.key).disabled(!c.enabled)
                }
            }
        }
    }
}

struct CommandPalette: View {
    struct Entry: Identifiable { let id: String; let title: String; let detail: String; let run: () -> Void }

    let entries: [Entry]
    /// Matches from other maps, already searched, shown last.
    var found: [Entry] = []
    var placeholder = "Find a command, or a topic in any map"
    @Binding var query: String
    @Binding var highlighted: Int
    let close: () -> Void

    var body: some View {
        let hits = MapCommand.rank(query, entries.map(\.title)).prefix(60).map { entries[$0] } + found
        let row = min(max(highlighted, 0), max(hits.count - 1, 0))
        VStack(spacing: 0) {
            CommandField(text: $query, placeholder: placeholder, onSubmit: {
                guard hits.indices.contains(row) else { return }
                close()
                hits[row].run()
            }, onCancel: close, onMove: { step in highlighted = min(max(row + step, 0), max(hits.count - 1, 0)) })
                .frame(height: 22).padding(14)
            Divider()
            if hits.isEmpty {
                Text("Nothing matches “\(query)”.").foregroundStyle(.secondary).padding(18)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(Array(hits.enumerated()), id: \.element.id) { i, entry in
                            Button { close(); entry.run() } label: {
                                HStack {
                                    Text(entry.title).lineLimit(1)
                                    Spacer()
                                    Text(entry.detail).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 6).fill(i == row ? Color.primary.opacity(0.12) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(i == row ? .isSelected : [])
                        }
                    }
                    .padding(6)
                }
                .onChange(of: row) { _, r in if hits.indices.contains(r) { proxy.scrollTo(hits[r].id) } }
            }
            .frame(maxHeight: hits.isEmpty ? 0 : 330)
        }
        .frame(width: 480)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.3), radius: 24, y: 10)
        .onChange(of: query) { _, _ in highlighted = 0 }
    }
}
