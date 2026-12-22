import AppKit
import CryptoKit

/// The things an AI app can ask for. Every call is checked against Settings, limited to maps
/// the person shared, and changes a map only if it's still the one the AI app read.
@MainActor final class AITools {
    struct Problem: Error { let message: String }

    /// What the person is asked before a change, when Settings says to ask.
    struct Question { let client: String; let summary: String; let details: [String] }

    struct Display { var style: LayoutStyle?; var focus: Bool?; var levels: Int?; var topic: [Int]? }

    /// Replaced in tests, so nothing opens a window there.
    var access: () -> AIAccess = { .current() }
    var ask: (Question) async -> Bool = { await ApprovalPanel.shared.ask($0) }
    var openMap: (URL) async throws -> Void = { try await AITools.openInApp($0) }
    var openFiles: () -> [URL] = { OpenMaps.files }
    var document: (URL) -> (map: MindMapDocument, undo: UndoManager?)? = { OpenMaps.find($0).map { ($0.document, $0.undo) } }

    var available: [Tool] { Self.all.filter { access().allows($0.ability) } }

    func call(_ tool: Tool, _ arguments: JSON, client: String) async throws -> JSON {
        guard access().allows(tool.ability) else {
            throw Problem(message: "“\(tool.ability.label)” is turned off in Mindmap Markdown's settings.")
        }
        let input = Input(arguments, tool)
        try input.checkNames()
        NSLog("Mindmap Markdown: AI tool \(tool.name)")
        switch tool.name {
        case "list_maps": return try listMaps(input)
        case "read_map": return try readMap(input)
        case "search_maps": return try searchMaps(input)
        case "get_view": return try view()
        case "open_map": return try await show(input)
        case "create_map": return try await createMap(input, client)
        case "add_topics": return try await addTopics(input, client)
        case "edit_topic": return try await editTopic(input, client)
        case "move_topic": return try await moveTopic(input, client)
        case "connect_topics": return try await connectTopics(input, client)
        case "delete_topics": return try await deleteTopics(input, client)
        case "trash_map": return try await trashMap(input, client)
        default: throw Problem(message: "Unknown tool.")
        }
    }

    // MARK: Which maps

    /// The shared folder, with symbolic links followed, so paths can be compared.
    private var folder: URL? { access().folder?.resolvingSymlinksInPath().standardizedFileURL }

    /// Open maps, and the maps in the shared folder. Nothing else can be named, not even an
    /// ordinary note that's open because the person turned off that protection.
    private func maps() -> [URL] {
        let open = openFiles().map { $0.resolvingSymlinksInPath().standardizedFileURL }
        let shared = folder.map { MapLibrary.markdownFiles(in: $0).map(\.standardizedFileURL).filter(MapLibrary.isMap) } ?? []
        var seen: Set<URL> = []
        return (open.filter(MapLibrary.isMap) + shared).filter { seen.insert($0).inserted }
    }

    private func name(_ file: URL) -> String {
        if let folder, file.path.hasPrefix(folder.path + "/") { return String(file.path.dropFirst(folder.path.count + 1)) }
        return file.lastPathComponent
    }

    private func find(_ input: Input) throws -> URL {
        let all = maps()
        guard let wanted = try input.text("map", required: false) else {
            guard let front = OpenMaps.front?.file.resolvingSymlinksInPath().standardizedFileURL ?? (all.count == 1 ? all[0] : nil), all.contains(front)
            else { throw Problem(message: "No map is open. Say which one with \"map\"; list_maps shows them.") }
            return front
        }
        let low = wanted.lowercased(), withEnding = low.hasSuffix(".md") ? low : low + ".md"
        if let exact = all.first(where: { name($0).lowercased() == withEnding || $0.path.lowercased() == withEnding }) { return exact }
        let same = all.filter { $0.lastPathComponent.lowercased() == withEnding }
        if same.count == 1 { return same[0] }
        if same.count > 1 { throw Problem(message: "Several maps are called that: \(same.map(name).joined(separator: ", ")).") }
        throw Problem(message: "There's no map called “\(wanted)” that you can use. The person can open it, or share its folder in Settings.")
    }

    // MARK: Reading

    private func load(_ file: URL) throws -> MindNode {
        if let open = document(file)?.map { open.commitPendingEdits?(); return open.review.draft }
        return try MapStore.read(file).root
    }

    private func frontMatter(_ file: URL) throws -> FrontMatter {
        try document(file)?.map.frontMatter ?? MapStore.read(file).frontMatter
    }

    /// Changes whenever a map's words, notes, tasks or order do. Folding doesn't count.
    static func revision(_ root: MindNode) -> String {
        var hash = SHA256()
        func add(_ s: String) { let d = Data(s.utf8); withUnsafeBytes(of: d.count) { hash.update(bufferPointer: $0) }; hash.update(data: d) }
        func visit(_ n: MindNode) { add(n.title); add(n.note); add("\(n.children.count)"); n.children.forEach(visit) }
        visit(root)
        return hash.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// "0" is the center, "2" its second branch, and "2.1" that branch's first topic.
    static func id(_ path: [Int]) -> String { path.isEmpty ? "0" : path.map { String($0 + 1) }.joined(separator: ".") }

    static func path(_ id: String, in root: MindNode) -> [Int]? {
        if id == "0" { return [] }
        var node = root, path: [Int] = []
        for part in id.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(part), n > 0, node.children.indices.contains(n - 1) else { return nil }
            path.append(n - 1)
            node = node.children[n - 1]
        }
        return path
    }

    /// `ends` holds the ids of topics that lines lead to, by block ID.
    private func describe(_ n: MindNode, _ path: [Int], depth: Int, _ ends: [String: String] = [:]) -> JSON {
        var out: JSON = ["id": Self.id(path), "title": n.label]
        if !n.note.isEmpty { out["note"] = n.note }
        if let done = n.isDone { out["done"] = done }
        let lines = n.connections.compactMap { c in ends[c.target].map { c.label.isEmpty ? ["to": $0] : ["to": $0, "label": c.label] } }
        if !lines.isEmpty { out["lines"] = lines }
        if !n.children.isEmpty {
            if depth > 0 { out["topics"] = n.children.enumerated().map { describe($1, path + [$0], depth: depth - 1, ends) } }
            else { out["topics_below"] = n.descendantCount }
        }
        return out
    }

    private static func ends(_ root: MindNode) -> [String: String] {
        root.blockIDs.compactMapValues { root.indexPath(of: $0).map(id) }
    }

    /// Tells the AI app that what it reads includes changes the person hasn't decided on.
    private func waiting(_ file: URL, _ out: JSON) -> JSON {
        guard let count = document(file)?.map.review.suggestions.count, count > 0 else { return out }
        return out.merging(["waiting_for_review": count]) { $1 }
    }

    private func listMaps(_ input: Input) throws -> JSON {
        let open = Set(openFiles().map { $0.resolvingSymlinksInPath().standardizedFileURL })
        let list = maps().prefix(500).compactMap { file -> JSON? in
            guard let root = try? load(file) else { return nil }
            return ["map": name(file), "title": root.shown, "topics": root.descendantCount, "open": open.contains(file)]
        }
        return ["maps": list, "folder_shared": folder != nil]
    }

    private func readMap(_ input: Input) throws -> JSON {
        let file = try find(input), root = try load(file)
        if try input.choice("format", ["topics", "markdown"]) == "markdown" {
            return waiting(file, ["map": name(file), "revision": Self.revision(root), "markdown": MarkdownCodec.serialize(root, frontMatter: try frontMatter(file))])
        }
        let path = try topic(input, "topic", in: root, required: false) ?? []
        return waiting(file, ["map": name(file), "revision": Self.revision(root),
                              "topic": describe(root[path: path], path, depth: try input.number("depth", 1...100) ?? 100, Self.ends(root))])
    }

    private func searchMaps(_ input: Input) throws -> JSON {
        let query = try input.text("query")!
        let loaded = maps().compactMap { file in (try? load(file)).map { (file: file, root: $0) } }
        return ["matches": MapLibrary.search(query, in: loaded, limit: 60).map {
            ["map": name($0.file), "id": Self.id($0.path), "title": $0.title] as JSON
        }]
    }

    private func view() throws -> JSON {
        guard let front = OpenMaps.front, MapLibrary.isMap(front.file) else { throw Problem(message: "No map is open.") }
        let root = front.document.review.draft
        var out: JSON = ["map": name(front.file.resolvingSymlinksInPath().standardizedFileURL), "revision": Self.revision(root),
                         "view": Self.viewNames.first { $0.value == front.style }?.key ?? "", "focus": front.ui.focusMode]
        if let id = front.ui.selection, let path = root.indexPath(of: id) { out["selected"] = describe(root[path: path], path, depth: 0) }
        return waiting(front.file, out)
    }

    // MARK: Showing

    static let viewNames: KeyValuePairs<String, LayoutStyle> = ["two-sided": .balanced, "right": .right, "top-down": .topDown, "outline": .outline]

    private func show(_ input: Input) async throws -> JSON {
        let file = try find(input), root = try load(file)
        var display = Display(focus: try input.flag("focus"), levels: try input.number("levels", 0...100))
        if let view = try input.choice("view", Self.viewNames.map(\.key)) { display.style = Self.viewNames.first { $0.key == view }?.value }
        display.topic = try topic(input, "topic", in: root, required: false)
        try await openMap(file)
        OpenMaps.display(display, file)
        return ["map": name(file), "revision": Self.revision(root), "opened": true]
    }

    private static func openInApp(_ file: URL) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { _, _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        // The window needs a moment before it can take changes.
        for _ in 0..<50 where OpenMaps.find(file) == nil { try await Task.sleep(for: .milliseconds(100)) }
    }

    // MARK: Changing

    /// Checks the revision and that the change can be made. Then, depending on Settings, it's
    /// made, asked about first, or put on the map for the person to keep or discard.
    private func change(_ input: Input, _ tool: String, _ client: String, _ ability: AIAccess.Ability,
                        _ edits: (MindNode) throws -> [MapEdit]) async throws -> JSON {
        let file = try find(input), revision = try input.text("revision")!
        /// The changes, for the map as it is now, and the map after them.
        func work(_ root: MindNode) throws -> (edits: [MapEdit], after: MindNode) {
            guard Self.revision(root) == revision else {
                throw Problem(message: "The map has changed since you read it. Call read_map again and use its new ids and revision.")
            }
            let list = try edits(root)
            var after = root
            for edit in list where !edit.apply(to: &after) { throw Problem(message: "That change can't be made.") }
            return (list, after)
        }
        // Try it first, so nobody is asked about a change that can't be made.
        let before = try load(file), plan = try work(before)
        if access().mustAsk(ability) {
            let question = Question(client: client, summary: Self.summary(plan.edits, before), details: Self.details(plan.edits, before))
            guard await ask(question) else { throw Problem(message: "The person didn't allow this change.") }
        }
        // Settings may have changed while a question was open, or a map was opening.
        func isStillAllowed() throws {
            try Task.checkCancellation()
            guard access().allows(ability) else { throw Problem(message: "This was turned off in Settings.") }
            guard maps().contains(file) else { throw Problem(message: "This map isn't shared anymore.") }
            // A change can only be reviewed where the person can see it.
            if document(file) == nil, access().reviews, !access().allows(.show) {
                throw Problem(message: "The person reviews changes on the map, but this map is closed and opening maps is turned off in Settings. Ask them to open it.")
            }
        }
        try isStillAllowed()
        if document(file) == nil, access().reviews || access().opensChangedMaps {
            try await openMap(file)
            try isStillAllowed()
        }

        var after: MindNode, done: [MapEdit], out: JSON = ["map": name(file)]
        if let open = document(file) {
            open.map.commitPendingEdits?()
            done = try work(open.map.review.draft).edits
            if access().reviews {
                open.map.suggest(done, client: client)
                out["status"] = "Shown to the person, who will keep or discard it. It isn't in the file yet."
            } else {
                var trial = open.map.root
                guard done.allSatisfy({ $0.apply(to: &trial) }) else {
                    throw Problem(message: "This builds on changes the person hasn't kept or discarded yet.")
                }
                open.map.apply("AI: \(tool)", undo: open.undo) { $0 = trial }
                OpenMaps.mark(done.map(\.topic), file)
            }
            after = open.map.review.draft
        } else if access().reviews {
            throw Problem(message: "The map couldn't be opened for the person to review the change.")
        } else {
            var list: [MapEdit] = []
            after = try MapStore.update(file) { root in
                let result = try work(root)
                list = result.edits
                root = result.after
            }
            done = list
        }
        let ends = Self.ends(after)
        out["revision"] = Self.revision(after)
        out["changed"] = done.compactMap { edit in after.indexPath(of: edit.topic).map { describe(after[path: $0], $0, depth: 0, ends) } }
        return waiting(file, out)
    }

    private static func summary(_ edits: [MapEdit], _ root: MindNode) -> String {
        let place = " in “\(root.shown)”"
        switch edits.first {
        case .edit(let id, _, _, _): return "change “\(root.find(id)?.shown ?? "")”" + place
        case .add(_, let parent, _):
            return "add \(count(edits.reduce(0) { $0 + $1.creates.count })) under “\(root.find(parent)?.shown ?? "")”" + place
        case .delete: return "delete \(count(edits.reduce(0) { $0 + 1 + (root.find($1.topic)?.descendantCount ?? 0) }))" + place
        default: return (edits.first?.summary(in: root) ?? "change topics") + place
        }
    }

    private static func under(_ n: MindNode) -> String { n.descendantCount == 0 ? "" : ", and \(count(n.descendantCount)) under it" }

    private static func details(_ edits: [MapEdit], _ root: MindNode) -> [String] {
        edits.flatMap { edit -> [String] in
            switch edit {
            case .add(let node, _, _): return [node.shown + under(node)]
            case .delete(let id): return [root.find(id).map { $0.shown + under($0) } ?? ""]
            case .edit(_, let title, let note, let task): return MapEdit.parts(title, note, task)
            default: return []
            }
        }
    }

    private func addTopics(_ input: Input, _ client: String) async throws -> JSON {
        let topics = try input.topics("topics"), position = try input.number("position", 1...100_000)
        return try await change(input, "Add Topics", client, .add) { root in
            let parent = root[path: try topic(input, "parent", in: root)!]
            let before = position.flatMap { parent.children.indices.contains($0 - 1) ? parent.children[$0 - 1].id : nil }
            return topics.map { .add($0, parent: parent.id, before: before) }
        }
    }

    private func editTopic(_ input: Input, _ client: String) async throws -> JSON {
        let title = try input.line("title"), note = try input.note("note"), task = try input.choice("task", ["done", "not_done", "none"])
        guard title != nil || note != nil || task != nil else { throw Problem(message: "Give a new title, note or task.") }
        return try await change(input, "Edit Topic", client, .edit) { root in
            let path = try topic(input, "topic", in: root)!
            if path.isEmpty, task != nil { throw Problem(message: "The center can't be a task.") }
            return [.edit(root[path: path].id, title: title, note: note, task: task.flatMap(MapEdit.Task.init))]
        }
    }

    private func moveTopic(_ input: Input, _ client: String) async throws -> JSON {
        let position = try input.number("position", 1...100_000)
        return try await change(input, "Move Topic", client, .edit) { root in
            let from = try topic(input, "topic", in: root)!, to = try topic(input, "parent", in: root)!
            guard !from.isEmpty else { throw Problem(message: "The center can't be moved.") }
            guard !to.starts(with: from) else { throw Problem(message: "A topic can't be moved into itself.") }
            let id = root[path: from].id, siblings = root[path: to].children.filter { $0.id != id }
            let before = position.flatMap { siblings.indices.contains($0 - 1) ? siblings[$0 - 1].id : nil }
            return [.move(id, parent: root[path: to].id, before: before)]
        }
    }

    private func connectTopics(_ input: Input, _ client: String) async throws -> JSON {
        let label = try input.text("label", required: false) ?? "", remove = try input.flag("remove") ?? false, newID = Connection.newID()
        return try await change(input, remove ? "Remove Line" : "Connect Topics", client, .edit) { root in
            let from = root[path: try topic(input, "from", in: root)!].id, to = root[path: try topic(input, "to", in: root)!].id
            guard from != to else { throw Problem(message: "A line needs two different topics.") }
            return [remove ? .disconnect(from, to: to) : .connect(from, to: to, label: label, newID: newID)]
        }
    }

    private func deleteTopics(_ input: Input, _ client: String) async throws -> JSON {
        let ids = try input.list("topics")
        return try await change(input, "Delete Topics", client, .delete) { root in
            let paths = try ids.map { id in
                guard let path = Self.path(id, in: root) else { throw Problem(message: "There's no topic “\(id)”.") }
                guard !path.isEmpty else { throw Problem(message: "The center can't be deleted.") }
                return path
            }
            // Deleting a topic already takes what's under it.
            var seen: Set<[Int]> = []
            return paths.filter { p in seen.insert(p).inserted && !paths.contains { $0 != p && p.starts(with: $0) } }.map { .delete(root[path: $0].id) }
        }
    }

    // MARK: Files

    private func createMap(_ input: Input, _ client: String) async throws -> JSON {
        guard let folder else { throw Problem(message: "Creating maps needs a shared folder. The person can choose one in Settings.") }
        let title = try input.line("name")!, topics = try input.topics("topics", required: false)
        let note = try input.note("note") ?? "", opens = try input.flag("open")
        let parts = (try input.text("folder", required: false) ?? "").split(separator: "/").map(String.init) + [title]
        guard parts.allSatisfy({ FileNameSync.sanitized($0) == $0 }) else {
            throw Problem(message: "That name can't be used for a file. Leave out / and :, and don't start with a period.")
        }
        let file = parts.reduce(folder) { $0.appendingPathComponent($1) }.appendingPathExtension("md")
        // A link inside the shared folder must not lead a new file out of it.
        var parent = file.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: parent.path) { parent = parent.deletingLastPathComponent() }
        let real = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard real == folder.path || real.hasPrefix(folder.path + "/") else { throw Problem(message: "That folder isn't shared.") }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw Problem(message: "“\(name(file))” already exists.") }
        if access().mustAsk(.create) {
            guard await ask(Question(client: client, summary: "create the map “\(name(file))”", details: topics.map(\.shown))) else {
                throw Problem(message: "The person didn't allow this change.")
            }
        }
        try Task.checkCancellation()
        guard access().allows(.create) else { throw Problem(message: "This was turned off in Settings.") }
        guard self.folder == folder else { throw Problem(message: "The shared folder has changed. Try again.") }
        let map = MindNode(title: title, children: topics, note: note)
        try MapOpener.write(map, to: file)
        // Showing it is a separate ability from creating it.
        if access().allows(.show), opens ?? access().opensChangedMaps { try await openMap(file) }
        return ["map": name(file), "revision": Self.revision(map), "topic": describe(map, [], depth: 100)]
    }

    private func trashMap(_ input: Input, _ client: String) async throws -> JSON {
        guard try input.text("map", required: false) != nil else { throw Problem(message: "Say which map with \"map\".") }
        let file = try find(input)
        guard OpenMaps.find(file) == nil, !openFiles().contains(where: { $0.resolvingSymlinksInPath().standardizedFileURL == file }) else {
            throw Problem(message: "“\(name(file))” is open. The person has to close it first.")
        }
        let root = try load(file)
        if access().mustAsk(.trash) {
            guard await ask(Question(client: client, summary: "move the map “\(name(file))” to the Trash",
                                     details: ["It has \(Self.count(root.descendantCount))."])) else {
                throw Problem(message: "The person didn't allow this change.")
            }
        }
        try Task.checkCancellation()
        guard access().allows(.trash), OpenMaps.find(file) == nil, maps().contains(file) else { throw Problem(message: "The map can't be moved to the Trash now.") }
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        return ["map": name(file), "in_trash": true]
    }

    // MARK: Input

    private func topic(_ input: Input, _ key: String, in root: MindNode, required: Bool = true) throws -> [Int]? {
        guard let id = try input.text(key, required: required) else { return nil }
        guard let path = Self.path(id, in: root) else { throw Problem(message: "There's no topic “\(id)”. Call read_map for the current ids.") }
        return path
    }

    private static func count(_ n: Int) -> String { n == 1 ? "1 topic" : "\(n) topics" }

    /// Reads arguments and says plainly what's wrong with them.
    struct Input {
        let values: JSON
        let tool: Tool
        init(_ values: JSON, _ tool: Tool) { self.values = values.filter { !($0.value is NSNull) }; self.tool = tool }

        /// A misspelled argument would otherwise be ignored without anyone noticing.
        func checkNames() throws {
            for key in values.keys.sorted() where tool.properties[key] == nil {
                throw Problem(message: "\(tool.name) has no “\(key)”. It takes: \(tool.properties.keys.sorted().joined(separator: ", ")).")
            }
        }

        func text(_ key: String, required: Bool = true) throws -> String? {
            guard let value = values[key] else {
                if required { throw Problem(message: "“\(key)” is missing.") }
                return nil
            }
            // Some models send ids such as 2 or 2.1 as numbers, where 2.10 would turn into 2.1.
            guard let text = value as? String else { throw Problem(message: "“\(key)” must be text in quotes.") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty, required { throw Problem(message: "“\(key)” is empty.") }
            return trimmed.isEmpty ? nil : trimmed
        }

        /// One line, as titles are.
        func line(_ key: String) throws -> String? {
            guard values[key] != nil else {
                if tool.required.contains(key) { throw Problem(message: "“\(key)” is missing.") }
                return nil
            }
            return try Self.title(values[key], key)
        }

        func note(_ key: String) throws -> String? {
            guard let value = values[key] else { return nil }
            return try Self.note(value, key)
        }

        func flag(_ key: String) throws -> Bool? {
            guard let value = values[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw Problem(message: "“\(key)” must be true or false.")
            }
            return number.boolValue
        }

        func number(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let value = values[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue == number.doubleValue.rounded(), range.contains(number.intValue) else {
                throw Problem(message: "“\(key)” must be a whole number from \(range.lowerBound) to \(range.upperBound).")
            }
            return number.intValue
        }

        func choice(_ key: String, _ options: [String]) throws -> String? {
            guard let value = try text(key, required: false) else { return nil }
            guard options.contains(value) else { throw Problem(message: "“\(key)” must be one of: \(options.joined(separator: ", ")).") }
            return value
        }

        func list(_ key: String) throws -> [String] {
            guard let list = values[key] as? [String], !list.isEmpty, list.count <= 500 else {
                throw Problem(message: "“\(key)” must be a list of 1 to 500 topic ids, each in quotes.")
            }
            return list
        }

        func topics(_ key: String, required: Bool = true) throws -> [MindNode] {
            guard let value = values[key] else {
                if required { throw Problem(message: "“\(key)” is missing.") }
                return []
            }
            guard let list = value as? [Any], !(required && list.isEmpty) else { throw Problem(message: "“\(key)” must be a list of topics.") }
            var total = 0
            func read(_ item: Any, _ depth: Int) throws -> MindNode {
                total += 1
                guard total <= 1000 else { throw Problem(message: "Add at most 1,000 topics at a time.") }
                guard depth < 50 else { throw Problem(message: "The topics go too many levels deep.") }
                if item is String { return MindNode(title: try Self.title(item, "title")) }
                guard let object = (item as? JSON)?.filter({ !($0.value is NSNull) }) else {
                    throw Problem(message: "Each topic must be text, or an object with a title.")
                }
                if let extra = object.keys.first(where: { !["title", "note", "done", "topics"].contains($0) }) {
                    throw Problem(message: "A topic has no “\(extra)”. It takes title, note, done and topics.")
                }
                var node = MindNode(title: try Self.title(object["title"], "title"))
                if let note = object["note"] { node.note = try Self.note(note, "note") }
                if let done = object["done"] {
                    guard let flag = done as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw Problem(message: "“done” must be true or false.") }
                    node.setDone(flag.boolValue)
                }
                if let below = object["topics"] {
                    guard let below = below as? [Any] else { throw Problem(message: "“topics” must be a list.") }
                    node.children = try below.map { try read($0, depth + 1) }
                }
                return node
            }
            return try list.map { try read($0, 0) }
        }

        private static func title(_ value: Any?, _ key: String) throws -> String {
            guard let text = value as? String else { throw Problem(message: "“\(key)” must be text.") }
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { throw Problem(message: "“\(key)” is empty.") }
            guard line.count <= 2000 else { throw Problem(message: "“\(key)” is too long. Put longer text in a note.") }
            return line
        }

        private static func note(_ value: Any, _ key: String) throws -> String {
            guard let text = value as? String else { throw Problem(message: "“\(key)” must be text.") }
            guard text.count <= 100_000 else { throw Problem(message: "“\(key)” is too long.") }
            return NoteText.tidy(text)
        }
    }

    // MARK: The list of tools

    struct Tool {
        let name, title: String
        let ability: AIAccess.Ability
        let description: String
        let properties: [String: JSON]
        var required: [String] = []
        var idempotent = false

        var definition: JSON {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as JSON,
             "annotations": ["title": title, "readOnlyHint": ability == .read, "destructiveHint": ability.removes || ability == .edit,
                             "idempotentHint": idempotent || ability == .read, "openWorldHint": false] as JSON]
        }
    }

    private static func text(_ description: String, _ options: [String]? = nil) -> JSON {
        var out: JSON = ["type": "string", "description": description]
        out["enum"] = options
        return out
    }
    private static func whole(_ description: String, _ minimum: Int = 1) -> JSON { ["type": "integer", "minimum": minimum, "description": description] }
    private static func yes(_ description: String) -> JSON { ["type": "boolean", "description": description] }
    private static let map = text("Name or path from list_maps. Leave out for the map in front.")
    private static let revision = text("The revision from your last read_map or change of this map.")
    private static let position = whole("Place among its siblings, starting at 1. Leave out to put it last.")
    private static let topicList: JSON = [
        "type": "array", "description": "Topics in order. Each is text, or an object: title, and optionally note, done (true or false makes it a task) and topics (the same again, for topics under it).",
        "items": ["anyOf": [["type": "string"], ["type": "object", "properties": [
            "title": ["type": "string"], "note": ["type": "string"], "done": ["type": "boolean"], "topics": ["type": "array"],
        ], "required": ["title"]]]],
    ]

    static let all: [Tool] = [
        Tool(name: "list_maps", title: "List maps", ability: .read, description: "Lists the mind maps you can use: open ones, and those in the shared folder.",
             properties: [:]),
        Tool(name: "read_map", title: "Read a map", ability: .read,
             description: "Returns a map's topics with their ids, notes and tasks, and the revision needed to change it. Unsorted thoughts are under a branch called Inbox.",
             properties: ["map": map, "topic": text("Read only this topic id and what's under it."), "depth": whole("How many levels to include."),
                          "format": text("topics (default) for ids, or markdown for the file's text.", ["topics", "markdown"])]),
        Tool(name: "search_maps", title: "Search maps", ability: .read, description: "Finds topics whose title or note has every word, in all the maps you can use.",
             properties: ["query": text("Words to look for.")], required: ["query"]),
        Tool(name: "get_view", title: "See what's on screen", ability: .read,
             description: "Says which map is in front and which topic is selected. Use it when the person says \"this\" or \"here\".", properties: [:]),
        Tool(name: "open_map", title: "Open a map", ability: .show, description: "Opens a map in the app and shows it to the person. Can also select a topic and change the view.",
             properties: ["map": map, "topic": text("Topic id to select."), "view": text("How to draw the map.", viewNames.map(\.key)),
                          "focus": yes("Fade everything outside the selected topic's branch."), "levels": whole("Fold to this many levels. 0 shows everything.", 0)],
             idempotent: true),
        Tool(name: "create_map", title: "Create a map", ability: .create, description: "Makes a new map file in the shared folder. Never replaces a file.",
             properties: ["name": text("The map's name, which is also its center and file name."), "folder": text("Folder inside the shared one."),
                          "note": text("Note for the center."), "topics": topicList, "open": yes("Show it when done.")], required: ["name"]),
        Tool(name: "add_topics", title: "Add topics", ability: .add, description: "Adds topics under a topic. Use parent \"0\" for new main branches.",
             properties: ["map": map, "revision": revision, "parent": text("Topic id to add under."), "topics": topicList, "position": position],
             required: ["revision", "parent", "topics"]),
        Tool(name: "edit_topic", title: "Edit a topic", ability: .edit, description: "Changes a topic's title, note or task state. What you leave out stays as it is.",
             properties: ["map": map, "revision": revision, "topic": text("Topic id."), "title": text("New title."),
                          "note": text("New note, replacing the old one. Empty removes it."),
                          "task": text("done, not_done, or none to make it an ordinary topic.", ["done", "not_done", "none"])],
             required: ["revision", "topic"], idempotent: true),
        Tool(name: "move_topic", title: "Move a topic", ability: .edit, description: "Moves a topic, with everything under it, to another parent or place.",
             properties: ["map": map, "revision": revision, "topic": text("Topic id to move."), "parent": text("Topic id to move it under."), "position": position],
             required: ["revision", "topic", "parent"]),
        Tool(name: "connect_topics", title: "Connect topics", ability: .edit, description: "Draws a line from one topic to another, or removes it. For ideas that belong together but sit on different branches.",
             properties: ["map": map, "revision": revision, "from": text("Topic id where the line starts."), "to": text("Topic id it leads to."),
                          "label": text("A few words on the line."), "remove": yes("Remove the line instead.")],
             required: ["revision", "from", "to"], idempotent: true),
        Tool(name: "delete_topics", title: "Delete topics", ability: .delete, description: "Deletes topics and everything under them.",
             properties: ["map": map, "revision": revision, "topics": ["type": "array", "items": ["type": "string"], "description": "Topic ids."]],
             required: ["revision", "topics"]),
        Tool(name: "trash_map", title: "Move a map to the Trash", ability: .trash, description: "Moves a whole map file to the Trash. The map must not be open.",
             properties: ["map": text("Name or path from list_maps.")], required: ["map"]),
    ]
}
