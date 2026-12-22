import AppKit

/// Topics on the clipboard: as a list for other apps, and complete for this one.
enum TopicClipboard {
    static let type = NSPasteboard.PasteboardType("com.binhphuong-ab.mindmapmarkdown.topics")
    /// Tests use their own, so they never touch the person's clipboard.
    nonisolated(unsafe) static var board = NSPasteboard.general

    static func write(_ topics: [MindNode]) {
        guard !topics.isEmpty else { return }
        board.clearContents()
        board.setString(MarkdownCodec.serialize(MindNode(title: "Topics", children: topics)), forType: type)
        board.setString(MarkdownCodec.list(topics), forType: .string)
    }

    static func write(text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    static func read() -> [MindNode] {
        if let own = board.string(forType: type) { return MarkdownCodec.parse(own).children }
        return board.string(forType: .string).map(OutlineText.topics) ?? []
    }

    /// The text on the clipboard with each thing it lists as a topic.
    static func readList() -> [MindNode] { board.string(forType: .string).map(OutlineText.list) ?? [] }
}

extension MindNode {
    /// The chosen topics in the order of the map, leaving out any that are under another one.
    func tops(of ids: Set<UUID>) -> [MindNode] {
        ids.contains(id) ? [self] : children.flatMap { $0.tops(of: ids) }
    }

    /// Puts a copy right after each topic. They're copied together, so lines among them are too.
    mutating func duplicate(_ ids: [UUID]) -> [MindNode] {
        let originals = ids.compactMap { find($0) }.filter { $0.id != id }, new = copies(of: originals)
        for (old, copy) in zip(originals, new) {
            guard let path = indexPath(of: old.id) else { continue }
            self[path: Array(path.dropLast())].children.insert(copy, at: path.last! + 1)
        }
        return new
    }

    /// Whether all of these can go under a topic: it isn't one of them or inside one, and at
    /// least one of them isn't there already.
    func canMove(_ ids: [UUID], under parent: UUID) -> Bool {
        ids.allSatisfy { find($0)?.find(parent) == nil } && ids.contains { parentID(of: $0) != parent }
    }

    /// Moves topics, in this order, in front of another one or to the end.
    mutating func move(_ ids: [UUID], under parent: UUID, before: UUID?) {
        // Something that moves can't be what the rest goes in front of.
        let siblings = find(parent)?.children.map(\.id) ?? []
        let at = before.flatMap { siblings.firstIndex(of: $0) }
        let next = at.flatMap { siblings[$0...].first { !ids.contains($0) } }
        for id in ids { _ = MapEdit.move(id, parent: parent, before: next).apply(to: &self) }
        update(parent) { $0.collapsed = false }         // or they would seem to vanish
    }

    /// Copies of topics that can live next to the originals: new identities, and block IDs that
    /// aren't taken. Lines among the copies stay among them.
    func copies(of topics: [MindNode]) -> [MindNode] {
        var forest = MindNode(title: "x", children: topics)
        func renew(_ n: inout MindNode) { n.id = UUID(); for i in n.children.indices { renew(&n.children[i]) } }
        renew(&forest)
        let taken = Set(blockIDs.keys)
        for (id, topic) in forest.blockIDs where taken.contains(id) {
            var new = Connection.newID()
            while taken.contains(new) || forest.blockIDs[new] != nil { new = Connection.newID() }
            forest.redirectConnections(from: id, to: new)
            forest.update(topic) { node in
                var parts = TitleParts(node.title)
                parts.blockID = new
                node.title = parts.title
            }
        }
        let known = taken.union(forest.blockIDs.keys)
        forest.removeConnections { !known.contains($0.target) }
        return forest.children
    }
}
