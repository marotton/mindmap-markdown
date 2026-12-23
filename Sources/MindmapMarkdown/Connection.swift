import Foundation

/// A line from one topic to another in the same map. It's saved as an Obsidian block link at the
/// end of the topic it starts from, `[[#^k3f9ab]]` or `[[#^k3f9ab|because]]`, and the topic it
/// points to ends in the matching `^k3f9ab`.
struct Connection: Equatable {
    let target: String
    var label = ""

    var text: String { label.isEmpty ? "[[#^\(target)]]" : "[[#^\(target)|\(label)]]" }

    /// Whether an ID looks like one made for a line. Others were written by hand, and notes
    /// elsewhere may use them.
    static func isMade(_ id: String) -> Bool { id.count == 6 && id.allSatisfy { "abcdefghijkmnpqrstuvwxyz23456789".contains($0) } }

    static func newID() -> String { String((0..<6).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! }) }

    /// Words for a line, without what would end the link early.
    static func clean(_ label: String) -> String {
        String(label.map { "[]|\n".contains($0) ? " " : $0 }).split(separator: " ").joined(separator: " ")
    }
}

/// The parts of a topic's title: task box, words, connections, due date and block ID. Only the words are
/// shown and edited.
struct TitleParts {
    var done: Bool?
    var words: String
    var connections: [Connection] = []
    var due: DueDate?
    var blockID: String?

    // Four characters or more, so "x ^2" stays text. There must be words in front, so a topic
    // that's only a link doesn't look empty.
    private static let ending = try! NSRegularExpression(
        pattern: #"(?<=\S)((?:\s*\[\[#\^[A-Za-z0-9-]{4,}(?:\|[^\[\]|\n]*)?\]\])*)(\s+\^([A-Za-z0-9-]{4,}))?$"#)
    private static let link = try! NSRegularExpression(pattern: #"\[\[#\^([A-Za-z0-9-]{4,})(?:\|([^\[\]|\n]*))?\]\]"#)

    init(_ title: String) {
        var rest = Substring(title)
        if title.hasPrefix("[ ] ") { done = false; rest = rest.dropFirst(4) }
        else if title.hasPrefix("[x] ") || title.hasPrefix("[X] ") { done = true; rest = rest.dropFirst(4) }
        words = String(rest)
        if let (others, date) = DueDate.split(words) { words = others; due = date }
        guard words.contains("^") else { return }
        let all = NSRange(words.startIndex..., in: words)
        guard let m = Self.ending.matches(in: words, range: all).first(where: { $0.range.length > 0 }),
              let end = Range(m.range, in: words) else { return }
        blockID = Range(m.range(at: 3), in: words).map { String(words[$0]) }
        connections = Self.link.matches(in: words, range: m.range).compactMap { l in
            Range(l.range(at: 1), in: words).map { id in
                Connection(target: String(words[id]), label: Range(l.range(at: 2), in: words).map { String(words[$0]) } ?? "")
            }
        }
        words = String(words[..<end.lowerBound])
    }

    /// Without words there's nothing for a line or ID to belong to, so they're left out.
    var title: String {
        if words.isEmpty { return done.map { $0 ? "[x] " : "[ ] " } ?? "" }
        return (done.map { $0 ? "[x] " : "[ ] " } ?? "")
            + ([words] + connections.map(\.text) + (due.map { [$0.text] } ?? []) + (blockID.map { ["^" + $0] } ?? [])).joined(separator: " ")
    }
}

extension MindNode {
    var connections: [Connection] { TitleParts(title).connections }
    var blockID: String? { TitleParts(title).blockID }

    /// Topics by block ID. If a file has the same ID twice, the first one counts.
    var blockIDs: [String: UUID] {
        var ids: [String: UUID] = [:]
        func visit(_ n: MindNode) { if let id = n.blockID, ids[id] == nil { ids[id] = n.id }; n.children.forEach(visit) }
        visit(self)
        return ids
    }

    /// Draws a line between two topics, or renames the one that's there. Returns false when it
    /// can't: the same topic, one without words, or one that isn't in the map.
    @discardableResult
    mutating func connect(_ from: UUID, to: UUID, label: String = "", newID: String? = nil) -> Bool {
        guard from != to, let a = indexPath(of: from), let b = indexPath(of: to),
              !self[path: a].label.isEmpty, !self[path: b].label.isEmpty else { return false }
        let known = blockIDs
        var end = TitleParts(self[path: b].title)
        // A copied topic can carry an ID that already belongs to another one.
        if end.blockID == nil || known[end.blockID!] != to {
            var id = newID ?? Connection.newID()
            while known[id] != nil { id = Connection.newID() }
            end.blockID = id
            self[path: b].title = end.title
        }
        var start = TitleParts(self[path: a].title)
        start.connections.removeAll { $0.target == end.blockID! }
        start.connections.append(Connection(target: end.blockID!, label: Connection.clean(label)))
        self[path: a].title = start.title
        return true
    }

    /// Removes the line. An ID nothing points to anymore goes too.
    mutating func disconnect(_ from: UUID, _ target: String) {
        update(from) { node in
            var parts = TitleParts(node.title)
            parts.connections.removeAll { $0.target == target }
            node.title = parts.title
        }
        func isUsed(_ n: MindNode) -> Bool { n.connections.contains { $0.target == target } || n.children.contains(where: isUsed) }
        if Connection.isMade(target), !isUsed(self), let id = blockIDs[target] { update(id) { $0.dropBlockID() } }
    }

    private mutating func dropBlockID() {
        var parts = TitleParts(title)
        parts.blockID = nil
        title = parts.title
    }

    /// Removes lines whose topic went away since `previous`. Links that already led nowhere are
    /// left as the person wrote them.
    mutating func tidyConnections(previous: MindNode) {
        let lost = Set(previous.blockIDs.keys).subtracting(blockIDs.keys)
        guard !lost.isEmpty else { return }
        removeConnections { lost.contains($0.target) }
    }

    mutating func removeConnections(where drop: (Connection) -> Bool) {
        var parts = TitleParts(title)
        if parts.connections.contains(where: drop) {
            parts.connections.removeAll(where: drop)
            title = parts.title
        }
        for i in children.indices { children[i].removeConnections(where: drop) }
    }

    /// Points every line that led to one ID at another.
    mutating func redirectConnections(from old: String, to new: String) {
        var parts = TitleParts(title)
        if parts.connections.contains(where: { $0.target == old }) {
            var seen: Set<String> = []
            parts.connections = parts.connections.map { $0.target == old ? Connection(target: new, label: $0.label) : $0 }
                .filter { $0.target != parts.blockID && seen.insert($0.target).inserted }
            title = parts.title
        }
        for i in children.indices { children[i].redirectConnections(from: old, to: new) }
    }

    // MARK: A branch as its own map

    /// The branch as a map of its own. Lines to topics outside it can't come along.
    func asMap() -> MindNode {
        var map = self
        var parts = TitleParts(title)
        parts.done = nil
        parts.due = nil         // stays on the topic left behind, which is still the task
        map.title = parts.title
        map.collapsed = false
        let inside = Set(map.blockIDs.keys)
        map.removeConnections { !inside.contains($0.target) }
        return map
    }

    /// The topic left behind: the same words, now a link. Task box, tags and lines stay on it.
    func linking(to target: String) -> MindNode {
        var node = self
        var parts = TitleParts(title)
        let tags = Self.tagRanges(in: parts.words).map { String(parts.words[$0]) }
        let words = Self.fileName(for: parts.words)
        let link = words == target ? "[[\(target)]]" : "[[\(target)|\(words)]]"
        parts.words = ([link] + tags).joined(separator: " ")
        node.title = parts.title
        node.children = []
        node.note = ""
        return node
    }

    /// A name for a branch's file: its words without tags, or anything links and files can't have.
    static func fileName(for words: String) -> String {
        var text = MapLink.display(words)
        for range in tagRanges(in: text).reversed() { text.removeSubrange(range) }
        let plain = String(text.map { "[]|#^/:\\".contains($0) ? " " : $0 }).split(separator: " ").joined(separator: " ")
        let name = FileNameSync.sanitized(plain)
        return name.isEmpty ? "Branch" : name
    }
}
