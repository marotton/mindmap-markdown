import Foundation

/// What a topic's title says beyond its words: a task box at the start, and `#tags`.
/// Both stay in the title exactly as written, so the file keeps plain Markdown.
extension MindNode {
    static let inboxTitle = "Inbox"

    /// `nil` when the topic isn't a task.
    var isDone: Bool? { TitleParts(title).done }

    /// The words of the title, without task box, connections or block ID.
    var label: String { TitleParts(title).words }

    /// Changes the words and keeps the rest, unless the new text brings its own.
    mutating func setLabel(_ text: String) {
        let old = TitleParts(title)
        var new = TitleParts(text)
        new.done = new.done ?? old.done
        new.connections = old.connections + new.connections.filter { c in !old.connections.contains { $0.target == c.target } }
        new.blockID = old.blockID ?? new.blockID
        title = new.title
    }

    mutating func setDone(_ done: Bool?) {
        var parts = TitleParts(title)
        parts.done = done
        title = parts.title
    }

    /// Finished and total tasks below this topic.
    var progress: (done: Int, total: Int) {
        children.reduce(into: (0, 0)) { sum, child in
            let below = child.progress
            sum.0 += below.done + (child.isDone == true ? 1 : 0)
            sum.1 += below.total + (child.isDone != nil ? 1 : 0)
        }
    }

    // MARK: Tags

    private static let tagPattern = try! NSRegularExpression(pattern: #"(?<![^\s])#([\p{L}\p{N}_/-]*[\p{L}_/-][\p{L}\p{N}_/-]*)"#)

    /// Ranges of `#tag` in some text. Like Obsidian, a tag needs at least one non-digit,
    /// so "#5" and "C#" are not tags.
    static func tagRanges(in text: String) -> [Range<String.Index>] {
        tagPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text) }
    }

    var tags: [String] { Self.tagRanges(in: title).map { title[$0].dropFirst().lowercased() } }

    /// Every tag in the tree with the number of topics that use it, in alphabetical order.
    var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        func visit(_ n: MindNode) {
            for tag in Set(n.tags) { counts[tag, default: 0] += 1 }
            n.children.forEach(visit)
        }
        visit(self)
        return counts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    // MARK: Which topics stay bright

    /// The topic, everything above it and everything below it.
    func focusSet(on id: UUID) -> Set<UUID> {
        guard let path = indexPath(of: id) else { return [] }
        var ids = Set((0..<path.count).map { self[path: Array(path.prefix($0))].id })
        func add(_ n: MindNode) { ids.insert(n.id); n.children.forEach(add) }
        add(self[path: path])
        return ids
    }

    /// These topics, and everything above them.
    func withParents(_ topics: Set<UUID>) -> Set<UUID> {
        var ids: Set<UUID> = []
        @discardableResult func visit(_ n: MindNode) -> Bool {
            let below = n.children.map(visit).contains(true)
            guard below || topics.contains(n.id) else { return false }
            ids.insert(n.id)
            return true
        }
        visit(self)
        return ids
    }

    /// Topics with the tag, and everything above them.
    func topics(tagged tag: String) -> Set<UUID> {
        var ids: Set<UUID> = []
        @discardableResult func visit(_ n: MindNode) -> Bool {
            let below = n.children.map(visit).contains(true)
            guard below || n.tags.contains(tag) else { return false }
            ids.insert(n.id)
            return true
        }
        visit(self)
        return ids
    }

    // MARK: Inbox

    /// Thoughts that haven't been arranged live in a main branch called "Inbox". An empty
    /// branch with that name is an ordinary topic, so it can't disappear from the map.
    private var inboxIndex: Int? { children.firstIndex { $0.title == Self.inboxTitle && !$0.children.isEmpty } }
    var inbox: [MindNode] { inboxIndex.map { children[$0].children } ?? [] }

    /// The tree as drawn on the map, where the inbox has its own panel.
    var arranged: MindNode {
        guard let i = inboxIndex else { return self }
        var copy = self
        copy.children.remove(at: i)
        return copy
    }

    mutating func addToInbox(_ node: MindNode) {
        // An empty topic called Inbox is put to use rather than joined by a second one.
        if let i = inboxIndex ?? children.firstIndex(where: { $0.title == Self.inboxTitle }) { children[i].children.append(node) }
        else { children.append(MindNode(title: Self.inboxTitle, children: [node])) }
    }

    /// Keeps the inbox last, and removes it if the change since `previous` emptied it. Other
    /// topics called Inbox are left alone.
    mutating func tidyInbox(previous: MindNode) {
        if let old = previous.inboxIndex.map({ previous.children[$0].id }),
           let i = children.firstIndex(where: { $0.id == old && $0.title == Self.inboxTitle && $0.children.isEmpty }) {
            children.remove(at: i)
        }
        if let i = inboxIndex { children.append(children.remove(at: i)) }
    }
}
