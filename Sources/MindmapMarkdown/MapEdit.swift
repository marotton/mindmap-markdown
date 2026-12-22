import Foundation

/// One change to a map, written so it can wait: it names topics by identity, not by place, and
/// can be made later, or found to be impossible, after the map has moved on.
enum MapEdit: Equatable {
    enum Task: String { case done, not_done, none }

    /// `before` is the topic it goes in front of. Without it, or if that's gone, it goes last.
    case add(MindNode, parent: UUID, before: UUID?)
    case edit(UUID, title: String?, note: String?, task: Task?)
    case move(UUID, parent: UUID, before: UUID?)
    case delete(UUID)
    /// `newID` is used if the topic at the end has no block ID yet.
    case connect(UUID, to: UUID, label: String, newID: String)
    case disconnect(UUID, to: UUID)

    /// Returns false, and changes nothing, when a topic it needs isn't there.
    func apply(to map: inout MindNode) -> Bool {
        switch self {
        case .add(let node, let parent, let before):
            guard let path = map.indexPath(of: parent), map.indexPath(of: node.id) == nil else { return false }
            let at = before.flatMap { id in map[path: path].children.firstIndex { $0.id == id } } ?? map[path: path].children.count
            map[path: path].children.insert(node, at: at)
            map[path: path].collapsed = false
        case .edit(let id, let title, let note, let task):
            guard map.indexPath(of: id) != nil else { return false }
            map.update(id) { node in
                if let title { node.setLabel(title) }
                if let note { node.note = note }
                if let task { node.setDone(task == .none ? nil : task == .done) }
            }
        case .move(let id, let parent, let before):
            guard let from = map.indexPath(of: id), !from.isEmpty, let node = map.find(id), node.find(parent) == nil,
                  map.indexPath(of: parent) != nil else { return false }
            map[path: Array(from.dropLast())].children.remove(at: from.last!)
            let path = map.indexPath(of: parent)!
            let at = before.flatMap { id in map[path: path].children.firstIndex { $0.id == id } } ?? map[path: path].children.count
            map[path: path].children.insert(node, at: at)
        case .delete(let id):
            guard let path = map.indexPath(of: id), !path.isEmpty else { return false }
            _ = map.remove(id)
        case .connect(let from, let to, let label, let newID): return map.connect(from, to: to, label: label, newID: newID)
        case .disconnect(let from, let to):
            guard let start = map.find(from), let end = map.find(to)?.blockID, start.connections.contains(where: { $0.target == end }) else { return false }
            map.disconnect(from, end)
        }
        return true
    }

    /// Which kind of change it is, to tell whether several are the same.
    var kind: Int {
        switch self {
        case .add: return 0
        case .edit: return 1
        case .move: return 2
        case .delete: return 3
        case .connect: return 4
        case .disconnect: return 5
        }
    }

    /// Topics that come into being with this change.
    var creates: Set<UUID> {
        guard case .add(let node, _, _) = self else { return [] }
        return node.allIDs
    }

    /// Topics that must already be there.
    var needs: [UUID] {
        switch self {
        case .add(_, let parent, _): return [parent]
        case .edit(let id, _, _, _), .delete(let id): return [id]
        case .move(let id, let parent, _): return [id, parent]
        case .connect(let a, let b, _, _), .disconnect(let a, let b): return [a, b]
        }
    }

    /// The topic this change is about.
    var topic: UUID {
        switch self {
        case .add(let node, _, _): return node.id
        case .edit(let id, _, _, _), .move(let id, _, _), .delete(let id), .connect(let id, _, _, _), .disconnect(let id, _): return id
        }
    }

    static func parts(_ title: String?, _ note: String?, _ task: Task?) -> [String] {
        [title.map { "rename it “\($0)”" }, note.map { $0.isEmpty ? "remove its note" : "new note “\($0.prefix(300))”" },
         task.map { $0 == .none ? "make it an ordinary topic" : $0 == .done ? "mark it done" : "make it a task to do" }].compactMap { $0 }
    }

    /// What it would do, in words that follow "suggests:". `old` has the names from before.
    func summary(in map: MindNode, old: MindNode? = nil) -> String {
        func name(_ id: UUID) -> String {
            guard let node = map.find(id) else { return "“?”" }
            return node.title == MindNode.inboxTitle && map.parentID(of: id) == map.id ? "the brain dump" : "“\(node.shown)”"
        }
        func more(_ n: MindNode) -> String { n.descendantCount == 0 ? "" : ", with \(n.descendantCount) under it" }
        switch self {
        case .add(let node, let parent, _):
            if node.title == MindNode.inboxTitle, parent == map.id, !node.children.isEmpty {
                return "add \(node.children.map { "“\($0.shown)”" }.joined(separator: ", ")) to the brain dump"
            }
            return "add “\(node.shown)” \(name(parent) == "the brain dump" ? "to" : "under") \(name(parent))\(more(node))"
        case .edit(let id, let title, let note, let task):
            return "change “\((old?.find(id) ?? map.find(id))?.shown ?? "?")”: \(Self.parts(title, note, task).joined(separator: ", "))"
        case .move(let id, let parent, _): return "move \(name(id)) under \(name(parent))"
        case .delete(let id): return "delete \(name(id))\(map.find(id).map(more) ?? "")"
        case .connect(let a, let b, let label, _): return "draw a line from \(name(a)) to \(name(b))\(label.isEmpty ? "" : ", “\(label)”")"
        case .disconnect(let a, let b): return "remove the line from \(name(a)) to \(name(b))"
        }
    }
}

/// A change an AI app made that waits for the person to keep or discard it.
struct Suggestion: Identifiable, Equatable {
    let id = UUID()
    let client: String
    var edit: MapEdit
    /// Changes that were asked for together have the same one.
    var group = UUID()
    /// Why, in the AI app's words.
    var reason = ""
}

/// The suggestions for one map, and what the map looks like with them. The map itself, and its
/// file, change only when one is kept.
struct Review {
    enum Mark { case added, changed, removed }

    private(set) var suggestions: [Suggestion] = []
    /// The map as if everything were kept. AI apps go on from this.
    private(set) var draft: MindNode
    /// The map as shown: like the draft, but topics that would be deleted are still there.
    private(set) var display: MindNode
    private(set) var marks: [UUID: Mark] = [:]

    init(_ root: MindNode) { draft = root; display = root }

    /// Works everything out again after the map or the list changed. Suggestions that can't be
    /// made anymore, for example under a topic that's gone, are dropped.
    mutating func update(_ root: MindNode) {
        draft = root; display = root; marks = [:]
        guard !suggestions.isEmpty else { return }
        suggestions = suggestions.filter { suggestion in
            guard suggestion.edit.apply(to: &draft) else { return false }
            if case .delete(let id) = suggestion.edit {
                func mark(_ n: MindNode) { marks[n.id] = .removed; n.children.forEach(mark) }
                if let node = display.find(id) { mark(node) }
                return true
            }
            // The person can fold a branch that has new topics waiting in it.
            var folded: UUID?
            if case .add(_, let parent, _) = suggestion.edit, display.find(parent)?.collapsed == true { folded = parent }
            _ = suggestion.edit.apply(to: &display)
            if let folded { display.update(folded) { $0.collapsed = true } }
            let new = suggestion.edit.creates
            new.forEach { marks[$0] = .added }
            if new.isEmpty, marks[suggestion.edit.topic] == nil { marks[suggestion.edit.topic] = .changed }
            return true
        }
        draft.tidyInbox(previous: root)
        draft.tidyConnections(previous: root)
        display.tidyInbox(previous: root)
    }

    /// Adds a change to the list. One that only touches topics still waiting to be added becomes
    /// part of adding them, and a second change of the same kind replaces the first, so each
    /// suggestion can be kept or discarded alone.
    mutating func add(_ edit: MapEdit, client: String, group: UUID = UUID(), reason: String = "", to root: MindNode) {
        var goal = draft
        guard edit.apply(to: &goal) else { return }
        goal.tidyInbox(previous: root)
        goal.tidyConnections(previous: root)
        var next = self
        next.combine(Suggestion(client: client, edit: edit, group: group, reason: reason))
        next.update(root)
        if next.draft != goal {
            // Suggestions in between depend on the earlier one, so this one stays separate.
            next = self
            next.suggestions.append(Suggestion(client: client, edit: edit, group: group, reason: reason))
            next.update(root)
        }
        self = next
    }

    private mutating func combine(_ new: Suggestion) {
        var edit = new.edit
        /// The newest reason is the one that explains what's there now.
        func explain(_ list: inout [Suggestion], _ i: Int) { if !new.reason.isEmpty { list[i].reason = new.reason } }
        // Changes from different AI apps stay apart, so each hears about its own.
        for i in suggestions.indices.reversed() where suggestions[i].client == new.client {
            switch (suggestions[i].edit, edit) {
            case (.add(var node, let parent, let before), _) where edit.needs.allSatisfy({ node.find($0) != nil }):
                if edit == .delete(node.id) { suggestions.remove(at: i); return }
                if edit.apply(to: &node) { suggestions[i].edit = .add(node, parent: parent, before: before); explain(&suggestions, i); return }
            case (.edit(let id, let title, let note, let task), .edit(let same, let newTitle, let newNote, let newTask)) where same == id:
                suggestions[i].edit = .edit(id, title: newTitle ?? title, note: newNote ?? note, task: newTask ?? task)
                explain(&suggestions, i)
                return
            case (.move(let id, _, _), .move(let same, _, _)) where same == id: suggestions.remove(at: i)
            case (.connect(let a, let b, _, let id), .connect(let c, let d, let label, _)) where a == c && b == d:
                suggestions.remove(at: i)
                edit = .connect(c, to: d, label: label, newID: id)
            case (.connect(let a, let b, _, _), .disconnect(let c, let d)) where a == c && b == d: suggestions.remove(at: i); return
            default: break
            }
        }
        suggestions.append(Suggestion(client: new.client, edit: edit, group: new.group, reason: new.reason))
    }

    /// The changes to make to keep one suggestion: itself, after any it depends on. They leave
    /// the list.
    mutating func take(_ id: UUID, from root: MindNode) -> [MapEdit] {
        guard let i = suggestions.firstIndex(where: { $0.id == id }) else { return [] }
        var chosen = [i], needs = Set(suggestions[i].edit.needs), rescued: Set<UUID> = []
        // A topic that moves out of a branch before the branch is deleted must not go with it.
        if case .delete(let id) = suggestions[i].edit { rescued = root.find(id)?.allIDs ?? [] }
        for j in stride(from: i - 1, through: 0, by: -1) {
            let edit = suggestions[j].edit
            var isNeeded = !edit.creates.isDisjoint(with: needs)
            if case .move(let id, _, _) = edit, rescued.contains(id) { isNeeded = true }
            guard isNeeded else { continue }
            chosen.append(j)
            needs.formUnion(edit.needs)
        }
        chosen.sort()
        func works(_ list: [Int]) -> Bool {
            var trial = root
            return list.allSatisfy { suggestions[$0].edit.apply(to: &trial) }
        }
        // If it still can't be made, an earlier move has to come first. Leave out every
        // suggestion it can do without, so nothing else is kept unasked.
        if !works(chosen) {
            let known = Set(chosen)
            chosen = Array(0...i)
            for j in (0..<i).reversed() where !known.contains(j) {
                let fewer = chosen.filter { $0 != j }
                if works(fewer) { chosen = fewer }
            }
        }
        let edits = chosen.map { suggestions[$0].edit }
        for j in chosen.reversed() { suggestions.remove(at: j) }
        return edits
    }

    mutating func discard(_ id: UUID?) { suggestions.removeAll { id == nil || $0.id == id } }

    /// The suggestion a topic on screen belongs to.
    func about(_ topic: UUID) -> Suggestion? {
        suggestions.first { s in
            if s.edit.topic == topic || s.edit.creates.contains(topic) { return true }
            if case .delete(let id) = s.edit { return display.find(id)?.find(topic) != nil }
            return false
        }
    }
}

extension MindNode {
    /// This topic and everything under it.
    var allIDs: Set<UUID> { children.reduce(into: [id]) { $0.formUnion($1.allIDs) } }
}
