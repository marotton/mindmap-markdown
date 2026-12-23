import Foundation

/// Moves a branch into a map of its own and leaves a link behind, or topics into another map.
@MainActor enum BranchMover {
    enum Failure: LocalizedError {
        case exists(String), outside, gone(String)
        var errorDescription: String? {
            switch self {
            case .exists(let name): return "“\(name)” already exists. Choose another name."
            case .outside: return "Links from this map can’t reach that place. Choose a folder in the same vault, or this map’s folder."
            case .gone(let title): return "“\(title)” isn’t where it was in that map. Nothing was moved."
            }
        }
    }

    /// The new file is written first, and the map changes only once a link is known to reach it.
    static func move(_ id: UUID, in document: MindMapDocument, undo: UndoManager?, to file: URL, from here: URL, library: URL) throws {
        guard let branch = document.root.find(id), id != document.root.id else { return }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw Failure.exists(file.lastPathComponent) }
        // What kept AI apps away from the branch where it was has to come along.
        let root = document.root, path = root.indexPath(of: id) ?? []
        var top = FrontMatter()
        if document.frontMatter.isPrivate || path.indices.contains(where: { TopicFilter.has(root[path: Array(path.prefix($0))].tags, "private") }) { top.extraLines = ["ai: false"] }
        try MapOpener.write(branch.asMap(), to: file, frontMatter: top)
        let files = MapLibrary.markdownFiles(in: library, downloadedOnly: false)
        guard let target = MapLink.target(for: file, from: here, library: library, in: files) else {
            try? FileManager.default.removeItem(at: file)         // the one just written
            throw Failure.outside
        }
        document.apply("Move Branch to New Map", undo: undo) { $0.update(id) { $0 = $0.linking(to: target) } }
    }

    // MARK: To another map

    /// A topic in another map that others can be moved under.
    struct Place: Equatable {
        let file: URL
        let path: [Int]
        /// The topic's words, or the map's name for its center.
        let title: String
        let detail: String
        /// The map when the place was found, to notice when the topic isn't there anymore.
        let map: MindNode
        func find(in now: MindNode) -> [Int]? {
            guard !path.isEmpty else { return [] }
            guard let topic = map.node(at: path) else { return nil }
            return now.path(of: topic, from: map, at: path) { $0.shown == topic.shown }
        }
        var id: String { file.path + "|\(path)" }
    }

    /// The maps whose name has every word, then the topics that do. Without words, all the maps.
    static func places(in maps: [(file: URL, root: MindNode)], matching query: String, limit: Int = 60) -> [Place] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        func fits(_ text: String) -> Bool { let text = text.lowercased(); return words.allSatisfy { text.contains($0) } }
        var centers: [Place] = [], topics: [Place] = []
        for (file, root) in maps {
            let name = file.deletingPathExtension().lastPathComponent
            if fits(name + " " + root.shown) {
                centers.append(Place(file: file, path: [], title: name, detail: "Map in “\(file.deletingLastPathComponent().lastPathComponent)”", map: root))
            }
            guard !words.isEmpty else { continue }
            func visit(_ n: MindNode, _ path: [Int]) {
                for (i, child) in n.children.enumerated() where topics.count < limit {
                    // Loose thoughts aren't places yet.
                    if path.isEmpty, child.title == MindNode.inboxTitle { continue }
                    if !child.shown.isEmpty, fits(child.shown) { topics.append(Place(file: file, path: path + [i], title: child.shown, detail: name, map: root)) }
                    visit(child, path + [i])
                }
            }
            visit(root, [])
        }
        return Array((centers + topics).prefix(limit))
    }

    /// Adds the topics to the other map first, and removes them here only when that worked.
    static func move(_ ids: [UUID], in document: MindMapDocument, undo: UndoManager?, to place: Place) throws {
        let root = document.root, topics = ids.filter { $0 != root.id }.compactMap { root.find($0) }
        guard !topics.isEmpty else { return }
        func isHidden(_ path: [Int], in map: MindNode) -> Bool {
            path.indices.contains { TopicFilter.has(map[path: Array(path.prefix($0))].tags, "private") }
        }
        // Lines to topics that stay here can't come along.
        var group = MindNode(title: "x", children: topics)
        let inside = Set(group.blockIDs.keys)
        group.removeConnections { !inside.contains($0.target) }
        // What kept AI apps away from a topic here has to do so there too.
        for i in topics.indices where document.frontMatter.isPrivate || isHidden(root.indexPath(of: topics[i].id) ?? [], in: root) {
            if !TopicFilter.has(topics[i].tags, "private") { group.children[i].setLabel(topics[i].label + " #private") }
        }
        let moved = group.children, plain = topics.indices.map { i -> MindNode in var n = moved[i]; n.setLabel(topics[i].label); return n }

        func add(to map: inout MindNode, isPrivate: Bool) throws {
            guard let path = place.find(in: map) else { throw Failure.gone(place.title) }
            let isCovered = isPrivate || isHidden(path + [0], in: map)
            let new = map.copies(of: isCovered ? plain : moved)
            map[path: path].collapsed = false
            map[path: path].children += new
        }
        if let open = OpenMaps.find(place.file) {
            open.ui.commitNote?()
            var next = open.document.root
            try add(to: &next, isPrivate: open.document.frontMatter.isPrivate)
            open.document.apply(topics.count == 1 ? "Add Topic" : "Add Topics", undo: open.undo) { $0 = next }
        } else {
            let isPrivate = try MapStore.read(place.file).frontMatter.isPrivate
            try MapStore.update(place.file) { try add(to: &$0, isPrivate: isPrivate) }
        }
        document.apply("Move to Another Map", undo: undo) { map in topics.forEach { _ = map.remove($0.id) } }
    }
}

extension MindNode {
    /// Where a topic from an earlier look at this map is now. When several fit, or did then, it's only the one at
    /// the same place, and only if what's above and below it is the same too. Otherwise it's unclear which is meant.
    func path(of topic: MindNode, from earlier: MindNode, at place: [Int], where fits: (MindNode) -> Bool) -> [Int]? {
        let all = paths(where: fits)
        if all.count == 1, earlier.paths(where: fits).count == 1 { return all[0] }
        guard all.contains(place) else { return nil }
        func above(_ map: MindNode) -> [String] { place.indices.dropFirst().map { map.node(at: Array(place.prefix($0)))?.shown ?? "" } }
        func isSame(_ a: MindNode, _ b: MindNode) -> Bool {
            a.title == b.title && a.note == b.note && a.children.count == b.children.count && zip(a.children, b.children).allSatisfy(isSame)
        }
        return above(self) == above(earlier) && node(at: place).map { isSame($0, topic) } == true ? place : nil
    }

    func node(at path: [Int]) -> MindNode? {
        path.reduce(Optional(self)) { node, i in node.flatMap { $0.children.indices.contains(i) ? $0.children[i] : nil } }
    }

    func paths(where fits: (MindNode) -> Bool) -> [[Int]] {
        (fits(self) ? [[]] : []) + children.enumerated().flatMap { i, child in child.paths(where: fits).map { [i] + $0 } }
    }
}
