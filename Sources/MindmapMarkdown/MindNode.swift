import Foundation

/// One topic in the map. The whole map is a value-type tree rooted at a single node,
/// which keeps undo/redo trivial: every edit replaces the tree, SwiftUI diffs it.
struct MindNode: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var children: [MindNode] = []
    var collapsed = false
    /// Longer text about the topic, as tidied by `NoteText`.
    var note = ""

    /// What File ▸ New opens: just the central idea, nothing else to delete.
    static var blank: MindNode { MindNode(title: "Central Idea") }

    // MARK: Index-path addressing ([] is the root)

    subscript(path path: [Int]) -> MindNode {
        get { path.isEmpty ? self : children[path[0]][path: Array(path.dropFirst())] }
        set {
            if path.isEmpty { self = newValue }
            else { children[path[0]][path: Array(path.dropFirst())] = newValue }
        }
    }

    func indexPath(of target: UUID) -> [Int]? {
        if id == target { return [] }
        for (i, child) in children.enumerated() {
            if let sub = child.indexPath(of: target) { return [i] + sub }
        }
        return nil
    }

    func find(_ target: UUID) -> MindNode? {
        indexPath(of: target).map { self[path: $0] }
    }

    func parentID(of target: UUID) -> UUID? {
        guard let p = indexPath(of: target), !p.isEmpty else { return nil }
        return self[path: Array(p.dropLast())].id
    }

    var descendantCount: Int { children.reduce(children.count) { $0 + $1.descendantCount } }

    // MARK: Edits (all return the id that should be selected afterwards)

    mutating func update(_ target: UUID, _ change: (inout MindNode) -> Void) {
        guard let p = indexPath(of: target) else { return }
        change(&self[path: p])
    }

    @discardableResult
    mutating func addChild(to parent: UUID, title: String = "") -> UUID? {
        guard let p = indexPath(of: parent) else { return nil }
        let node = MindNode(title: title)
        self[path: p].collapsed = false
        self[path: p].children.append(node)
        return node.id
    }

    @discardableResult
    mutating func addSibling(after target: UUID, title: String = "") -> UUID? {
        guard let p = indexPath(of: target), let last = p.last else {
            return addChild(to: target, title: title)   // root has no siblings
        }
        let node = MindNode(title: title)
        self[path: Array(p.dropLast())].children.insert(node, at: last + 1)
        return node.id
    }

    /// Removes a node and returns the best neighbour to select next.
    mutating func remove(_ target: UUID) -> UUID? {
        guard let p = indexPath(of: target), let last = p.last else { return nil }
        let parentPath = Array(p.dropLast())
        self[path: parentPath].children.remove(at: last)
        let siblings = self[path: parentPath].children
        if siblings.isEmpty { return self[path: parentPath].id }
        return siblings[min(last, siblings.count - 1)].id
    }

    mutating func move(_ target: UUID, by offset: Int) {
        guard let p = indexPath(of: target), let last = p.last else { return }
        let parentPath = Array(p.dropLast())
        let to = last + offset
        guard self[path: parentPath].children.indices.contains(to) else { return }
        self[path: parentPath].children.swapAt(last, to)
    }

    /// Shows `level` levels below the root and folds the rest. `nil` unfolds everything.
    mutating func fold(toLevel level: Int?, depth: Int = 0) {
        collapsed = level.map { depth >= $0 && !children.isEmpty } ?? false
        for i in children.indices { children[i].fold(toLevel: level, depth: depth + 1) }
    }

    /// Cuts a topic in two. The first part keeps the children and the note; the rest becomes
    /// the next topic, and is a task if the first part is. Returns the new topic.
    @discardableResult
    mutating func split(_ target: UUID, first: String, rest: String) -> UUID? {
        guard let p = indexPath(of: target), !p.isEmpty, !first.isEmpty, !rest.isEmpty else { return nil }
        self[path: p].setLabel(first)
        var second = MindNode(title: rest)
        if let done = self[path: p].isDone, second.isDone == nil { second.setDone(done) }
        self[path: Array(p.dropLast())].children.insert(second, at: p.last! + 1)
        return second.id
    }

    /// Joins a topic with the one after it: words, notes and children. The result is a done
    /// task only if every part that was a task is done.
    mutating func mergeWithNext(_ target: UUID) {
        guard let p = indexPath(of: target), let last = p.last else { return }
        let parent = Array(p.dropLast())
        guard self[path: parent].children.indices.contains(last + 1) else { return }
        var next = self[path: parent].children.remove(at: last + 1)
        var node = self[path: p]
        let states = [node.isDone, next.isDone].compactMap { $0 }
        var parts = TitleParts(node.title), other = TitleParts(next.title)
        // Lines to the second topic lead to the joined one from now on.
        if let id = other.blockID, let kept = parts.blockID {
            redirectConnections(from: id, to: kept)
            node = self[path: p]
            node.redirectConnections(from: id, to: kept)
            for i in next.children.indices { next.children[i].redirectConnections(from: id, to: kept) }
            parts = TitleParts(node.title)
        }
        parts.words = [parts.words, other.words].filter { !$0.isEmpty }.joined(separator: " ")
        parts.blockID = parts.blockID ?? other.blockID
        parts.due = [parts.due, other.due].compactMap { $0 }.min()
        other.connections.removeAll { c in c.target == parts.blockID || parts.connections.contains { $0.target == c.target } }
        parts.connections = parts.connections.filter { $0.target != parts.blockID && $0.target != other.blockID } + other.connections
        node.title = parts.title
        node.setDone(states.isEmpty ? nil : !states.contains(false))
        node.note = [node.note, next.note].filter { !$0.isEmpty }.joined(separator: "\n\n")
        node.children += next.children
        node.collapsed = node.collapsed && next.collapsed
        self[path: p] = node
    }

    /// Moves `target` to become the last child of `newParent`. Refuses cycles.
    mutating func reparent(_ target: UUID, under newParent: UUID) -> Bool {
        guard target != newParent,
              let node = find(target),
              node.find(newParent) == nil,                 // can't drop into own subtree
              parentID(of: target) != newParent,
              let p = indexPath(of: target), let last = p.last else { return false }
        self[path: Array(p.dropLast())].children.remove(at: last)
        guard let np = indexPath(of: newParent) else { return false }
        self[path: np].collapsed = false
        self[path: np].children.append(node)
        return true
    }
}
