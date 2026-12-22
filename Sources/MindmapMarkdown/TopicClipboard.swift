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
}

extension MindNode {
    /// The chosen topics in the order of the map, leaving out any that are under another one.
    func tops(of ids: Set<UUID>) -> [MindNode] {
        ids.contains(id) ? [self] : children.flatMap { $0.tops(of: ids) }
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
