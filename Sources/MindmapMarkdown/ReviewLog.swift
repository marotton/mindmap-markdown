import Foundation

/// What became of each change AI apps suggested for one map, so they can be told. It lives as
/// long as the app runs, also after the map is closed.
final class ReviewLog {
    enum Outcome: String {
        case waiting, kept, discarded
        /// The topic it was about went away before anyone decided.
        case impossible = "no_longer_possible"
    }

    struct Entry {
        let id: UUID
        let client: String
        var topic: UUID
        var summary: String
        var outcome = Outcome.waiting
        var reason = ""
    }

    private(set) var entries: [Entry] = []

    func decide(_ ids: Set<UUID>, _ outcome: Outcome, reason: String = "") {
        for i in entries.indices where ids.contains(entries[i].id) && entries[i].outcome == .waiting {
            entries[i].outcome = outcome
            entries[i].reason = reason
        }
    }

    func forget(_ ids: Set<UUID>) { entries.removeAll { ids.contains($0.id) } }

    /// Brings the list up to date with the suggestions on the map. One that's gone without a
    /// decision was either replaced by a newer one or can't be made anymore.
    func update(_ suggestions: [Suggestion], replaced: Bool, summary: (Suggestion) -> String) {
        let now = Set(suggestions.map(\.id))
        if replaced { entries.removeAll { $0.outcome == .waiting && !now.contains($0.id) } }
        else { decide(Set(entries.map(\.id)).subtracting(now), .impossible) }
        for s in suggestions {
            if let i = entries.firstIndex(where: { $0.id == s.id }) {
                if replaced { entries[i].summary = summary(s) }
            } else {
                entries.append(Entry(id: s.id, client: s.client, topic: s.edit.topic, summary: summary(s)))
            }
        }
        if entries.count > 500 { entries.removeFirst(entries.count - 500) }
    }
}

/// Remembers when AI changes became part of a map, so Version History can say so.
final class AIChangeLog {
    struct Change: Codable, Equatable { let file: String; let client: String; let count: Int; let date: Date }

    static let shared = AIChangeLog(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Mindmap Markdown/ai-changes.json"))

    private let store: URL
    private var changes: [Change]

    init(_ store: URL) {
        self.store = store
        changes = (try? JSONDecoder().decode([Change].self, from: Data(contentsOf: store))) ?? []
    }

    static func key(_ file: URL) -> String { file.resolvingSymlinksInPath().standardizedFileURL.path }

    func record(_ file: URL, client: String, count: Int, date: Date = Date()) {
        changes.append(Change(file: Self.key(file), client: client, count: count, date: date))
        if changes.count > 1000 { changes.removeFirst(changes.count - 1000) }
        save()
    }

    /// A map's file has another name now. `old` is its key from before.
    func move(_ old: String, to file: URL) {
        guard changes.contains(where: { $0.file == old }) else { return }
        changes = changes.map { $0.file == old ? Change(file: Self.key(file), client: $0.client, count: $0.count, date: $0.date) : $0 }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(changes).write(to: store, options: .atomic)
        } catch { NSLog("Mindmap Markdown: couldn't remember an AI change: \(error.localizedDescription)") }
    }

    /// "Claude: 3 changes", for what was made after one moment, up to and including another.
    func summary(_ file: URL, after start: Date, through end: Date) -> String? {
        let some = changes.filter { $0.file == Self.key(file) && $0.date > start && $0.date <= end }
        guard !some.isEmpty else { return nil }
        return Dictionary(grouping: some, by: \.client).sorted { $0.key < $1.key }.map { client, list in
            let n = list.reduce(0) { $0 + $1.count }
            return "\(client): \(n) change\(n == 1 ? "" : "s")"
        }.joined(separator: ", ")
    }
}
