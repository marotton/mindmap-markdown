import SwiftUI

/// Finds and replaces words in topics and notes.
struct TextFinder: Equatable {
    var query = ""
    var matchCase = false
    var wholeWords = false

    struct Match: Equatable {
        let topic: UUID
        let isInNote: Bool
        let range: NSRange
        /// Changing the words in a `[[link]]` would make it lead somewhere else.
        let isInLink: Bool
    }

    private static let link = try! NSRegularExpression(pattern: #"\[\[[^\[\]\n]*\]\]"#)

    private var pattern: NSRegularExpression? {
        guard !query.isEmpty else { return nil }
        let words = NSRegularExpression.escapedPattern(for: query)
        return try? NSRegularExpression(pattern: wholeWords ? #"(?<![\p{L}\p{N}_])"# + words + #"(?![\p{L}\p{N}_])"# : words,
                                        options: matchCase ? [] : .caseInsensitive)
    }

    private func ranges(in text: String, _ pattern: NSRegularExpression) -> [(range: NSRange, isInLink: Bool)] {
        let all = NSRange(text.startIndex..., in: text)
        let found = pattern.matches(in: text, range: all).map(\.range)
        guard !found.isEmpty else { return [] }
        let links = Self.link.matches(in: text, range: all).map(\.range)
        return found.map { r in (r, links.contains { NSIntersectionRange($0, r).length > 0 }) }
    }

    func matches(in map: MindNode) -> [Match] {
        guard let pattern else { return [] }
        var out: [Match] = []
        func visit(_ n: MindNode) {
            out += ranges(in: n.label, pattern).map { Match(topic: n.id, isInNote: false, range: $0.range, isInLink: $0.isInLink) }
            out += ranges(in: n.note, pattern).map { Match(topic: n.id, isInNote: true, range: $0.range, isInLink: $0.isInLink) }
            n.children.forEach(visit)
        }
        visit(map)
        return out
    }

    /// Replaces matches and says how many. Leaves out links, and topics that would end up empty.
    @discardableResult
    func replace(_ matches: [Match], with words: String, in map: inout MindNode) -> Int {
        var count = 0
        for (topic, some) in Dictionary(grouping: matches.filter { !$0.isInLink }, by: \.topic) {
            map.update(topic) { node in
                for inNote in [false, true] {
                    let here = some.filter { $0.isInNote == inNote }.sorted { $0.range.location > $1.range.location }
                    guard !here.isEmpty else { continue }
                    let text = here.reduce(inNote ? node.note : node.label) { ($0 as NSString).replacingCharacters(in: $1.range, with: words) }
                    if inNote { node.note = NoteText.tidy(text) } else {
                        let title = text.split(separator: " ", omittingEmptySubsequences: false).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { continue }
                        node.setLabel(title)
                    }
                    count += here.count
                }
            }
        }
        return count
    }
}

/// What the find bar shows.
struct FindState: Equatable {
    var finder = TextFinder()
    var replacement = ""
    var showsReplace = false
    var place = 0
    /// Whether the match at `place` has been shown on the map.
    var isShown = false
    /// Says what the last Replace All did.
    var result: String?

    /// The first step shows the first match, or the last one when going back. After that it moves on.
    mutating func move(_ step: Int, of count: Int) {
        result = nil
        guard count > 0 else { return }
        if isShown { place = (min(place, count - 1) + step + count) % count } else if step < 0 { place = count - 1 }
        isShown = true
    }
}

struct FindBar: View {
    @Binding var state: FindState
    let matches: [TextFinder.Match]
    let focusRequest: Int
    let step: (Int) -> Void
    let replace: () -> Void
    let replaceAll: () -> Void
    let close: () -> Void

    private var current: TextFinder.Match? { matches.indices.contains(state.place) ? matches[state.place] : nil }

    private var status: String {
        if let result = state.result { return result }
        if state.finder.query.isEmpty { return "" }
        guard let current else { return "Not found" }
        return "\(state.place + 1) of \(matches.count)" + (current.isInNote ? ", in a note" : current.isInLink ? ", in a link" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                field($state.finder.query, "Find", focusRequest) { step(1) }
                Button { step(-1) } label: { Image(systemName: "chevron.up") }.help("Previous (⇧⌘G)").accessibilityLabel("Previous match")
                Button { step(1) } label: { Image(systemName: "chevron.down") }.help("Next (⌘G)").accessibilityLabel("Next match")
                Toggle("Aa", isOn: $state.finder.matchCase).toggleStyle(.button).help("Match capital letters")
                Toggle("Word", isOn: $state.finder.wholeWords).toggleStyle(.button).help("Whole words only")
                Button("Done", action: close)
            }
            HStack(spacing: 8) {
                if state.showsReplace {
                    field($state.replacement, "Replace with", 0, replace)
                    Button("Replace", action: replace).disabled(current?.isInLink ?? true)
                    Button("Replace All", action: replaceAll).disabled(!matches.contains { !$0.isInLink })
                } else {
                    Button("Replace…") { state.showsReplace = true }.buttonStyle(.link)
                }
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(12)
        .fixedSize()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .onChange(of: state.finder) { _, _ in state.place = 0; state.isShown = false; state.result = nil }
        .accessibilityElement(children: .contain)
    }

    private func field(_ text: Binding<String>, _ name: String, _ focus: Int, _ submit: @escaping () -> Void) -> some View {
        CommandField(text: text, placeholder: name, focusRequest: focus, onSubmit: submit, onCancel: close, onMove: step)
            .frame(width: 220, height: 20)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
    }
}
