import AppKit
import CryptoKit

/// The things an AI app can ask for. Every call is checked against Settings, limited to maps
/// the person shared, and changes a map only if it's still the one the AI app read.
@MainActor final class AITools {
    struct Problem: Error { let message: String }

    /// What the person is asked before a change, when Settings says to ask.
    struct Question { let client: String; let summary: String; let details: [String] }

    struct Display { var style: LayoutStyle?; var focus: Bool?; var levels: Int?; var topic: [Int]?; var filter: SavedFilter?; var showsAll = false }

    /// Replaced in tests, so nothing opens a window there.
    var access: () -> AIAccess = { .current() }
    var ask: (Question) async -> Bool = { await ApprovalPanel.shared.ask($0) }
    var openMap: (URL) async throws -> Void = { try await AITools.openInApp($0) }
    var openFiles: () -> [URL] = { OpenMaps.files }
    var document: (URL) -> (map: MindMapDocument, undo: UndoManager?)? = { OpenMaps.find($0).map { ($0.document, $0.undo) } }
    /// Notes for Version History which AI app changed a map.
    var record: (URL, String, Int) -> Void = { AIChangeLog.shared.record($0, client: $1, count: $2) }

    var savedFilters: () -> [SavedFilter] = { FilterStore.shared.filters }

    /// What became of suggestions, also for maps that were closed since.
    private var logs: [URL: ReviewLog] = [:]
    /// Read once per request, because it's asked about every topic.
    private var hidesPrivate = true

    var available: [Tool] { Self.all.filter { $0.isAllowed(access()) } }

    func call(_ tool: Tool, _ arguments: JSON, client: String) async throws -> JSON {
        guard tool.isAllowed(access()) else {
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
        case "capture": return try await capture(input, client)
        case "change_map": return try await changeMap(input, client)
        case "get_decisions": return try await decisions(input, client)
        case "withdraw_changes": return try withdraw(input, client)
        case "get_image": return try image(input)
        case "get_link": return try link(input)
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
            if let front = OpenMaps.front?.file.resolvingSymlinksInPath().standardizedFileURL, all.contains(front) {
                guard !isConcealed(front) else { throw Problem(message: "The map in front is private.") }
                return front
            }
            let some = all.filter { !isConcealed($0) }
            guard OpenMaps.front == nil, some.count == 1 else { throw Problem(message: "No map is open. Say which one with \"map\"; list_maps shows them.") }
            return some[0]
        }
        let low = wanted.lowercased(), hasEnding = MapLibrary.endings.contains { low.hasSuffix("." + $0) }
        let names = hasEnding ? [low] : MapLibrary.endings.map { low + "." + $0 }
        func isExact(_ file: URL) -> Bool { names.contains(name(file).lowercased()) || names.contains(file.path.lowercased()) }
        // Private maps are left out first, so an answer can't give away that they're there.
        let found = all.filter { isExact($0) || names.contains($0.lastPathComponent.lowercased()) }.filter { !isConcealed($0) }
        let exact = found.filter(isExact)
        if let first = exact.first(where: { MapLibrary.endings.first == $0.pathExtension.lowercased() }) ?? exact.first { return first }
        let same = found
        if same.count == 1 { return same[0] }
        if same.count > 1 { throw Problem(message: "Several maps are called that: \(same.map(name).joined(separator: ", ")).") }
        throw Self.missing(wanted)
    }

    private static func missing(_ name: String) -> Problem {
        Problem(message: "There's no map called “\(name)” that you can use. The person can open it, or share its folder in Settings.")
    }

    // MARK: Private topics

    private func isPrivate(_ n: MindNode) -> Bool { hidesPrivate && TopicFilter.has(n.tags, "private") }

    /// Whether a topic, or one it's under, is private.
    private func isHidden(_ path: [Int], in root: MindNode) -> Bool {
        hidesPrivate && (0...path.count).contains { isPrivate(root[path: Array(path.prefix($0))]) }
    }

    /// A topic without what's private under it. Only for showing: its places don't match the map's.
    /// Lines that lead to something private go too, because the words on them can tell what it is.
    private func visible(_ n: MindNode, in root: MindNode) -> MindNode {
        guard hidesPrivate else { return n }
        var out = pruned(n)
        let known = Set(ends(root).keys)
        out.removeConnections { !known.contains($0.target) }
        return out
    }

    private func pruned(_ n: MindNode) -> MindNode {
        var out = n
        out.children = n.children.filter { !isPrivate($0) }.map(pruned)
        return out
    }

    // MARK: Reading

    /// A private map looks to an AI app as if it weren't there.
    private func load(_ file: URL) throws -> MindNode {
        let map = try contents(file)
        if isPrivate(map.root) || (hidesPrivate && map.top.isPrivate) { throw Self.missing(name(file)) }
        return map.root
    }

    private func contents(_ file: URL) throws -> (root: MindNode, top: FrontMatter) {
        hidesPrivate = access().hidesPrivate
        if let open = document(file)?.map { open.commitPendingEdits?(); return (open.review.draft, open.frontMatter) }
        let map = try MapStore.read(file)
        return (map.root, map.frontMatter)
    }

    /// Whether the person keeps a whole map from AI apps. One that can't be read isn't private.
    private func isConcealed(_ file: URL) -> Bool {
        guard let map = try? contents(file) else { return false }
        return isPrivate(map.root) || (hidesPrivate && map.top.isPrivate)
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

    nonisolated static func path(_ id: String, in root: MindNode) -> [Int]? {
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
        if let due = n.due { out["due"] = due.iso }
        let lines = n.connections.compactMap { c in ends[c.target].map { c.label.isEmpty ? ["to": $0] : ["to": $0, "label": c.label] } }
        if !lines.isEmpty { out["lines"] = lines }
        // Private topics are left out. The others keep their numbers, so the ids still fit the map.
        let shown = n.children.enumerated().filter { !isPrivate($0.element) }
        if !shown.isEmpty {
            if depth > 0 { out["topics"] = shown.map { describe($0.element, path + [$0.offset], depth: depth - 1, ends) } }
            else { out["topics_below"] = pruned(n).descendantCount }
        }
        return out
    }

    private func ends(_ root: MindNode) -> [String: String] {
        root.blockIDs.compactMapValues { root.indexPath(of: $0).flatMap { isHidden($0, in: root) ? nil : Self.id($0) } }
    }

    /// Tells the AI app that what it reads includes changes the person hasn't decided on.
    private func waiting(_ file: URL, _ out: JSON) -> JSON {
        guard let count = document(file)?.map.review.suggestions.count, count > 0 else { return out }
        return out.merging(["waiting_for_review": count]) { $1 }
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        return f
    }()

    private func changed(_ file: URL) -> Date {
        (try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private func listMaps(_ input: Input) throws -> JSON {
        let limit = try input.number("limit", 1...500) ?? 200
        var since: Date?
        if let text = try input.text("changed_since", required: false) {
            guard text.count == 10, let day = Self.day.date(from: text) else { throw Problem(message: "“changed_since” must be a date such as 2026-12-22.") }
            since = day
        }
        let open = Set(openFiles().map { $0.resolvingSymlinksInPath().standardizedFileURL })
        var found = maps().map { (file: $0, date: changed($0)) }
        if let since { found = found.filter { $0.date >= since } }
        if try since != nil || input.choice("sort", ["name", "recent"]) == "recent" { found.sort { $0.date > $1.date } }
        var list: [JSON] = [], total = 0
        for (file, date) in found {
            guard let root = try? load(file) else { continue }
            total += 1
            guard list.count < limit else { continue }
            let map = visible(root, in: root), tasks = map.progress
            var item: JSON = ["map": name(file), "title": map.shown, "topics": map.descendantCount, "open": open.contains(file), "changed": Self.day.string(from: date)]
            if tasks.total > 0 { item["tasks_to_do"] = tasks.total - tasks.done }
            if !map.inbox.isEmpty { item["unsorted"] = map.inbox.count }
            let tags = map.tagCounts
            if !tags.isEmpty { item["tags"] = Dictionary(uniqueKeysWithValues: tags.map { ($0.tag, $0.count) }) }
            list.append(item)
        }
        var out: JSON = ["maps": list, "folder_shared": folder != nil, "total": total]
        if total > list.count { out["more"] = "Only the first \(list.count) of \(total) are listed. Use a higher limit or changed_since." }
        return out
    }

    private func readMap(_ input: Input) throws -> JSON {
        let file = try find(input), root = try load(file), path = try topic(input, "topic", in: root, required: false) ?? []
        let base: JSON = ["map": name(file), "revision": Self.revision(root)], part = visible(root[path: path], in: root)
        switch try input.choice("format", ["topics", "markdown", "list", "mermaid", "opml"]) ?? "topics" {
        case "markdown":
            let text = path.isEmpty ? MarkdownCodec.serialize(part, frontMatter: try frontMatter(file)) : MarkdownCodec.serialize(part.asMap())
            return waiting(file, base.merging(["markdown": text]) { $1 })
        case "list": return waiting(file, base.merging(["text": MarkdownCodec.list([part])]) { $1 })
        case "mermaid": return waiting(file, base.merging(["text": MermaidMap.write(part)]) { $1 })
        case "opml": return waiting(file, base.merging(["text": Exporter.opml(part)]) { $1 })
        default:
            return waiting(file, base.merging(["topic": describe(root[path: path], path, depth: try input.number("depth", 1...100) ?? 100, ends(root))]) { $1 })
        }
    }

    private func searchMaps(_ input: Input) throws -> JSON {
        // A saved filter comes on top of whatever else is asked for.
        let saved = try savedFilter(input)
        var filter = TopicFilter(words: try input.text("query", required: false) ?? "")
        filter.tags = (try input.strings("tags", max: 20) ?? []).map { String($0.drop { $0 == "#" }).lowercased() }.filter { !$0.isEmpty }
        filter.needsEveryTag = try input.flag("every_tag") ?? false
        filter.tasks = try input.choice("task", ["open", "done", "all"]).flatMap(TopicFilter.Tasks.init) ?? .any
        guard !filter.isEmpty || saved != nil else { throw Problem(message: "Give words to look for in “query”, or “tags”, “task” or “filter”.") }
        let limit = try input.number("limit", 1...500) ?? 60
        let files = try input.text("map", required: false) == nil ? maps() : [try find(input)]
        let first = filter.words.lowercased().split(whereSeparator: \.isWhitespace).first.map(String.init)
        var list: [JSON] = [], total = 0
        for file in files {
            guard let root = try? load(file) else { continue }
            func visit(_ n: MindNode, _ path: [Int], _ above: [String]) {
                guard !isPrivate(n) else { return }
                if filter.matches(n), saved?.filter.matches(n) ?? true {
                    total += 1
                    if list.count < limit {
                        var hit: JSON = ["map": name(file), "id": Self.id(path), "title": n.shown]
                        if !above.isEmpty { hit["under"] = above.joined(separator: " > ") }
                        if let done = n.isDone { hit["done"] = done }
                        if let due = n.due { hit["due"] = due.iso }
                        if !n.note.isEmpty { hit["note"] = Self.excerpt(n.note, around: first) }
                        list.append(hit)
                    }
                }
                for (i, child) in n.children.enumerated() { visit(child, path + [i], above + [n.shown]) }
            }
            visit(root, [], [])
        }
        var out: JSON = ["matches": list, "total": total]
        if total > list.count { out["more"] = "Only the first \(list.count) of \(total) are shown. Search for something narrower, or use a higher limit." }
        return out
    }

    private func savedFilter(_ input: Input) throws -> SavedFilter? {
        guard let name = try input.text("filter", required: false) else { return nil }
        let all = savedFilters()
        guard let found = all.first(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw Problem(message: all.isEmpty ? "The person has no saved filters." : "There's no filter called “\(name)”. There are: \(all.map(\.name).joined(separator: ", ")).")
        }
        return found
    }

    /// The part of a note where a word is, on one line.
    static func excerpt(_ note: String, around word: String?, length: Int = 160) -> String {
        let text = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.count > length else { return text }
        let at = word.flatMap { text.range(of: $0, options: .caseInsensitive) }.map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0
        let start = min(max(0, at - length / 3), text.count - length)
        return (start > 0 ? "…" : "") + text.dropFirst(start).prefix(length) + (start + length < text.count ? "…" : "")
    }

    /// The key a picture travels under until the session sends it as one.
    static let pictureKey = "_image"

    private func image(_ input: Input) throws -> JSON {
        let file = try find(input), root = try load(file), path = try topic(input, "topic", in: root, required: false) ?? []
        var part = visible(root[path: path], in: root)
        part.collapsed = false          // and the brain dump stays, because read_map has it too
        part.fold(toLevel: try input.number("levels", 1...100))
        let style = try input.choice("view", Self.viewNames.map(\.key)).flatMap { v in Self.viewNames.first { $0.key == v }?.value }
            ?? UserDefaults.standard.string(forKey: "layoutStyle").flatMap(LayoutStyle.init) ?? .balanced
        let chosen = ThemeLibrary.named(UserDefaults.standard.string(forKey: "theme") ?? ThemeLibrary.defaultID), theme = Theme(chosen, dark: false)
        let layout = MindLayout(root: part, style: style, look: theme.look)
        guard let picture = Exporter.picture(layout, theme: theme, longest: 1600) else { throw Problem(message: "The picture couldn't be made.") }
        var out: JSON = ["map": name(file), "revision": Self.revision(root), "width": picture.width, "height": picture.height, Self.pictureKey: picture.data.base64EncodedString()]
        if max(layout.size.width, layout.size.height) > 3200 { out["hint"] = "This map is too big to read in one picture. Ask for one topic, or fewer levels." }
        return waiting(file, out)
    }

    private func view() throws -> JSON {
        guard let front = OpenMaps.front, MapLibrary.isMap(front.file) else { throw Problem(message: "No map is open.") }
        guard let root = try? load(front.file) else { throw Problem(message: "The map in front is private.") }
        var out: JSON = ["map": name(front.file.resolvingSymlinksInPath().standardizedFileURL), "revision": Self.revision(root),
                         "view": Self.viewNames.first { $0.value == front.style }?.key ?? "", "focus": front.ui.focusMode]
        let filters = savedFilters()
        if !filters.isEmpty { out["saved_filters"] = filters.map { ["name": $0.name, "finds": $0.filter.summary] } }
        if let filter = front.ui.filter { out["filtered_by"] = filter.summary }
        let picked = front.ui.selection.map { [$0] + front.ui.extra } ?? []
        let paths = picked.compactMap { root.indexPath(of: $0) }.filter { !isHidden($0, in: root) }
        if let path = paths.first { out["selected"] = describe(root[path: path], path, depth: 0) }
        if paths.count > 1 { out["also_selected"] = paths.dropFirst().map { describe(root[path: $0], $0, depth: 0) } }
        if paths.count < picked.count { out["private"] = "The person selected something private." }
        return waiting(front.file, out)
    }

    /// Works without changing the map: a topic that has no ID yet is found by its words.
    private func link(_ input: Input) throws -> JSON {
        let file = try find(input), root = try load(file), path = try topic(input, "topic", in: root, required: false) ?? []
        return ["map": name(file), "title": root[path: path].shown, "url": TopicLink(file: file, topic: path.isEmpty ? nil : root[path: path], at: path).url.absoluteString]
    }

    // MARK: Showing

    static let viewNames: KeyValuePairs<String, LayoutStyle> = ["two-sided": .balanced, "right": .right, "top-down": .topDown, "outline": .outline, "board": .board]

    private func show(_ input: Input) async throws -> JSON {
        let file = try find(input), root = try load(file)
        var display = Display(focus: try input.flag("focus"), levels: try input.number("levels", 0...100))
        if let view = try input.choice("view", Self.viewNames.map(\.key)) { display.style = Self.viewNames.first { $0.key == view }?.value }
        display.topic = try topic(input, "topic", in: root, required: false)
        display.filter = try savedFilter(input)
        display.showsAll = try input.flag("clear_filter") ?? false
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
    private func change(_ input: Input, _ tool: String, _ client: String, _ abilities: Set<AIAccess.Ability>,
                        _ edits: (MindNode) throws -> [MapEdit]) async throws -> JSON {
        // Adding a loose thought works on any version of a map, so capture has no revision.
        let file = try find(input), revision = try input.text("revision", required: input.tool.properties["revision"] != nil)
        let reason = String((try input.line("reason", required: false) ?? "").prefix(300))
        /// The changes, for the map as it is now, and the map after them.
        func work(_ root: MindNode) throws -> (edits: [MapEdit], after: MindNode) {
            guard revision == nil || Self.revision(root) == revision else {
                throw Problem(message: "The map has changed since you read it. Call read_map again and use its new ids and revision.")
            }
            let list = try edits(root)
            var after = root
            for edit in list where !edit.apply(to: &after) { throw Problem(message: "That change can't be made.") }
            return (list, after)
        }
        // Try it first, so nobody is asked about a change that can't be made.
        let before = try load(file), plan = try work(before)
        if access().mustAsk(abilities) {
            let question = Question(client: client, summary: Self.summary(plan.edits, before),
                                    details: (reason.isEmpty ? [] : ["Why: \(reason)"]) + Self.details(plan.edits, before))
            guard await ask(question) else { throw Problem(message: "The person didn't allow this change.") }
        }
        // Settings may have changed while a question was open, or a map was opening.
        func isStillAllowed() throws {
            try Task.checkCancellation()
            guard abilities.allSatisfy(access().allows) else { throw Problem(message: "This was turned off in Settings.") }
            guard maps().contains(file) else { throw Problem(message: "This map isn't shared anymore.") }
            _ = try load(file)          // it may have been made private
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
                open.map.suggest(done, client: client, reason: reason)
                logs[file] = open.map.log
                out["status"] = "Shown to the person, who will keep or discard it. It isn't in the file yet. get_decisions tells you what they decided."
            } else {
                var trial = open.map.root
                guard done.allSatisfy({ $0.apply(to: &trial) }) else {
                    throw Problem(message: "This builds on changes the person hasn't kept or discarded yet.")
                }
                open.map.apply("AI: \(tool)", undo: open.undo) { $0 = trial }
                OpenMaps.mark(done.map(\.topic), file)
                record(file, client, done.count)
            }
            after = open.map.review.draft
        } else if access().reviews {
            throw Problem(message: "The map couldn't be opened for the person to review the change.")
        } else {
            var list: [MapEdit] = []
            after = try MapStore.update(file) { root in
                if isPrivate(root) { throw Self.missing(name(file)) }
                let result = try work(root)
                list = result.edits
                root = result.after
            }
            done = list
            record(file, client, done.count)
        }
        let ends = ends(after)
        out["revision"] = Self.revision(after)
        var seen: Set<UUID> = []
        out["changed"] = done.filter { seen.insert($0.topic).inserted }.compactMap { edit in
            after.indexPath(of: edit.topic).flatMap { isHidden($0, in: after) ? nil : describe(after[path: $0], $0, depth: 0, ends) }
        }
        return waiting(file, out)
    }

    private static func summary(_ edits: [MapEdit], _ root: MindNode) -> String {
        let place = " in “\(root.shown)”"
        if Set(edits.map(\.kind)).count > 1 { return "make \(edits.count) changes" + place }
        if case .edit = edits.first, edits.count > 1 { return "change \(count(edits.count))" + place }
        if case .move = edits.first, edits.count > 1 { return "move \(count(edits.count))" + place }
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
        if edits.count > 1, !edits.allSatisfy({ $0.kind == edits[0].kind && [0, 3].contains($0.kind) }) {
            var now = root
            return edits.map { edit in defer { _ = edit.apply(to: &now) }; return edit.summary(in: now) }
        }
        return edits.flatMap { edit -> [String] in
            switch edit {
            case .add(let node, _, _): return [node.shown + under(node)]
            case .delete(let id): return [root.find(id).map { $0.shown + under($0) } ?? ""]
            case .edit(_, let title, let note, let task): return MapEdit.parts(title, note, task)
            default: return []
            }
        }
    }

    /// Finds the topic an argument names. In `change_map`, that can also be one added earlier in
    /// the same request.
    private typealias Finder = (_ input: Input, _ key: String) throws -> UUID

    private func finder(_ root: MindNode) -> Finder { { input, key in root[path: try self.topic(input, key, in: root)!].id } }

    private func addTopics(_ input: Input, _ client: String) async throws -> JSON { try await one(input, "Add Topics", client, .add) }
    private func editTopic(_ input: Input, _ client: String) async throws -> JSON { try await one(input, "Edit Topic", client, .edit) }
    private func moveTopic(_ input: Input, _ client: String) async throws -> JSON { try await one(input, "Move Topic", client, .edit) }
    private func connectTopics(_ input: Input, _ client: String) async throws -> JSON {
        try await one(input, try input.flag("remove") == true ? "Remove Line" : "Connect Topics", client, .edit)
    }
    private func one(_ input: Input, _ name: String, _ client: String, _ ability: AIAccess.Ability) async throws -> JSON {
        try await change(input, name, client, [ability]) { root in try self.edits(input, on: root, find: self.finder(root)) }
    }

    /// The change one request asks for. `now` is the map with everything before it already done.
    private func edits(_ input: Input, on now: MindNode, find: Finder) throws -> [MapEdit] {
        switch input.tool.name {
        case "add_topics":
            let topics = try input.newTopics(), position = try input.number("position", 1...100_000), parent = now.find(try find(input, "parent"))!
            let before = position.flatMap { parent.children.indices.contains($0 - 1) ? parent.children[$0 - 1].id : nil }
            return now.copies(of: topics).map { .add($0, parent: parent.id, before: before) }
        case "edit_topic":
            let title = try input.line("title"), note = try input.note("note"), task = try input.choice("task", ["done", "not_done", "none"])
            guard title != nil || note != nil || task != nil else { throw Problem(message: "Give a new title, note or task.") }
            let id = try find(input, "topic")
            if id == now.id, task != nil { throw Problem(message: "The center can't be a task.") }
            return [.edit(id, title: title, note: note, task: task.flatMap(MapEdit.Task.init))]
        case "move_topic":
            let position = try input.number("position", 1...100_000), id = try find(input, "topic"), parent = try find(input, "parent")
            guard id != now.id else { throw Problem(message: "The center can't be moved.") }
            guard now.find(id)?.find(parent) == nil else { throw Problem(message: "A topic can't be moved into itself.") }
            try refusePrivate(under: id, in: now, "move")
            let siblings = now.find(parent)!.children.filter { $0.id != id }
            let before = position.flatMap { siblings.indices.contains($0 - 1) ? siblings[$0 - 1].id : nil }
            return [.move(id, parent: parent, before: before)]
        case "connect_topics":
            let label = try input.text("label", required: false) ?? "", from = try find(input, "from"), to = try find(input, "to")
            guard from != to else { throw Problem(message: "A line needs two different topics.") }
            return [try input.flag("remove") ?? false ? .disconnect(from, to: to) : .connect(from, to: to, label: label, newID: Connection.newID())]
        default: throw Problem(message: "Unknown change.")
        }
    }

    private func delete(_ id: UUID, from now: MindNode) throws -> MapEdit {
        guard id != now.id else { throw Problem(message: "The center can't be deleted.") }
        try refusePrivate(under: id, in: now, "delete")
        return .delete(id)
    }

    /// AI apps can't take along what they can't see.
    private func refusePrivate(under id: UUID, in map: MindNode, _ verb: String) throws {
        func hasPrivate(_ n: MindNode) -> Bool { isPrivate(n) || n.children.contains(where: hasPrivate) }
        if let node = map.find(id), hasPrivate(node) { throw Problem(message: "“\(node.shown)” has something private under it, so only the person can \(verb) it.") }
    }

    private func deleteTopics(_ input: Input, _ client: String) async throws -> JSON {
        let ids = try input.list("topics")
        return try await change(input, "Delete Topics", client, [.delete]) { root in
            let paths = try ids.map { id in
                guard let path = Self.path(id, in: root), !self.isHidden(path, in: root) else { throw Problem(message: "There's no topic “\(id)”.") }
                return path
            }
            // Deleting a topic already takes what's under it.
            var seen: Set<[Int]> = []
            return try paths.filter { p in seen.insert(p).inserted && !paths.contains { $0 != p && p.starts(with: $0) } }.map { try self.delete(root[path: $0].id, from: root) }
        }
    }

    /// Several changes as one: all of them or none. Ids are the ones from the revision, however
    /// the changes before moved things around.
    private func changeMap(_ input: Input, _ client: String) async throws -> JSON {
        let tools: [String: (tool: String, ability: AIAccess.Ability, extra: Set<String>)] = [
            "add": ("add_topics", .add, ["as"]), "edit": ("edit_topic", .edit, []), "move": ("move_topic", .edit, []),
            "connect": ("connect_topics", .edit, []), "disconnect": ("connect_topics", .edit, []), "delete": ("delete_topics", .delete, ["topic"]),
        ]
        guard let list = input.values["changes"] as? [JSON], !list.isEmpty, list.count <= 200 else {
            throw Problem(message: "“changes” must be a list of 1 to 200 changes, each an object with an action.")
        }
        var steps: [(action: String, input: Input, name: String?)] = [], abilities: Set<AIAccess.Ability> = []
        for (i, item) in list.enumerated() {
            guard let action = item["action"] as? String, let kind = tools[action] else {
                throw Problem(message: "Change \(i + 1): “action” must be one of: \(tools.keys.sorted().joined(separator: ", ")).")
            }
            let tool = Self.all.first { $0.name == kind.tool }!
            let own: Set<String> = action == "delete" ? ["topic"] : Set(tool.properties.keys).subtracting(["map", "revision", "reason", "remove"]).union(kind.extra)
            if let extra = item.keys.sorted().first(where: { $0 != "action" && !own.contains($0) }) {
                throw Problem(message: "Change \(i + 1): \(action) has no “\(extra)”. It takes: \(own.sorted().joined(separator: ", ")).")
            }
            guard access().allows(kind.ability) else {
                throw Problem(message: "Change \(i + 1): “\(kind.ability.label)” is turned off in Mindmap Markdown's settings.")
            }
            abilities.insert(kind.ability)
            var values = item
            values["action"] = nil; values["as"] = nil
            if action == "disconnect" { values["remove"] = true }
            let step = Input(values, tool)
            steps.append((action, step, try Input(item, tool).text("as", required: false)))
        }
        return try await change(input, "Change Map", client, abilities) { root in
            var now = root, out: [MapEdit] = [], names: [String: UUID] = [:]
            for (i, step) in steps.enumerated() {
                do {
                    let find: Finder = { input, key in
                        let text = try input.text(key)!
                        let id = try names[text] ?? root[path: self.topic(input, key, in: root)!].id
                        guard now.find(id) != nil else { throw Problem(message: "“\(text)” was deleted by an earlier change.") }
                        return id
                    }
                    let some = step.action == "delete" ? [try self.delete(try find(step.input, "topic"), from: now)] : try self.edits(step.input, on: now, find: find)
                    for edit in some where !edit.apply(to: &now) { throw Problem(message: "That can't be done.") }
                    if let name = step.name {
                        guard some.count == 1 else { throw Problem(message: "“as” names one topic, so add only one.") }
                        guard names[name] == nil, Self.path(name, in: root) == nil else { throw Problem(message: "“\(name)” already means another topic. Use a different name for “as”.") }
                        names[name] = some[0].topic
                    }
                    out += some
                } catch let problem as Problem { throw Problem(message: "Change \(i + 1): \(problem.message)") }
            }
            return out
        }
    }

    private func capture(_ input: Input, _ client: String) async throws -> JSON {
        guard let thoughts = try input.strings("thoughts", max: 100), !thoughts.isEmpty else { throw Problem(message: "“thoughts” is missing.") }
        let nodes = try thoughts.map { MindNode(title: try Input.title($0, "thoughts")) }
        return try await change(input, "Add Thoughts", client, [.add]) { root in
            if let inbox = root.children.first(where: { $0.title == MindNode.inboxTitle }) { return nodes.map { .add($0, parent: inbox.id, before: nil) } }
            return [.add(MindNode(title: MindNode.inboxTitle, children: nodes), parent: root.id, before: nil)]
        }
    }

    // MARK: What the person decided

    func fileMoved(from old: URL, to new: URL) {
        if let log = logs.removeValue(forKey: old.standardizedFileURL) { logs[new.resolvingSymlinksInPath().standardizedFileURL] = log }
    }

    private func decisions(_ input: Input, _ client: String) async throws -> JSON {
        let file = try find(input)
        _ = try load(file)
        let end = Date().addingTimeInterval(Double(try input.number("wait_seconds", 0...50) ?? 0))
        func isWaiting() -> Bool { document(file)?.map.review.suggestions.contains { $0.client == client } ?? false }
        while isWaiting(), Date() < end { try await Task.sleep(for: .milliseconds(200)) }
        guard tools(for: file) else { throw Self.missing(name(file)) }
        let root = try load(file), open = document(file)?.map
        // The map's own list is the one to trust: its file may have another name by now.
        let log = open.flatMap { $0.log.entries.isEmpty ? nil : $0.log } ?? logs[file]
        let own = (log?.entries ?? []).filter { $0.client == client }
        let list = own.suffix(100).map { entry -> JSON in
            // Closing a map throws away what was waiting.
            let isLost = entry.outcome == .waiting && open?.log !== log
            var out: JSON = ["change": entry.summary, "decision": isLost ? "map_closed_first" : entry.outcome.rawValue]
            if !entry.reason.isEmpty { out["reason"] = entry.reason }
            if entry.outcome != .discarded, !isLost, let path = root.indexPath(of: entry.topic), !isHidden(path, in: root) { out["topic"] = Self.id(path) }
            return out
        }
        return ["map": name(file), "revision": Self.revision(root), "decisions": list,
                "waiting": open?.review.suggestions.filter { $0.client == client }.count ?? 0]
    }

    private func tools(for file: URL) -> Bool { access().allows(.read) && maps().contains(file) }

    private func withdraw(_ input: Input, _ client: String) throws -> JSON {
        let file = try find(input)
        _ = try load(file)
        guard let open = document(file)?.map else { return ["map": name(file), "withdrawn": 0] }
        let count = open.withdraw(client)
        return waiting(file, ["map": name(file), "withdrawn": count, "revision": Self.revision(open.review.draft)])
    }

    // MARK: Maps as resources

    /// Every map, for AI apps that let people pick one.
    /// Which maps there are, without opening them.
    var mapNames: [String] { access().allows(.read) ? maps().map(name) : [] }

    func resources() -> [JSON] {
        guard access().allows(.read) else { return [] }
        return maps().compactMap { file in
            guard let root = try? load(file) else { return nil }
            return ["uri": Self.uri(name(file)), "name": name(file), "title": root.shown, "mimeType": "text/markdown"]
        }
    }

    func resource(_ uri: String) -> String? {
        guard access().allows(.read), let file = maps().first(where: { Self.uri(name($0)) == uri }), let root = try? load(file), let top = try? frontMatter(file)
        else { return nil }
        return MarkdownCodec.serialize(visible(root, in: root), frontMatter: top)
    }

    static func uri(_ name: String) -> String {
        "mindmap://map/" + (name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/-._~"))) ?? name)
    }

    // MARK: Files

    private func createMap(_ input: Input, _ client: String) async throws -> JSON {
        guard let folder else { throw Problem(message: "Creating maps needs a shared folder. The person can choose one in Settings.") }
        let title = try input.line("name")!, topics = MindNode(title: "x").copies(of: try input.newTopics(required: false))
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
        _ = try load(file)
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        return ["map": name(file), "in_trash": true]
    }

    // MARK: Input

    private func topic(_ input: Input, _ key: String, in root: MindNode, required: Bool = true) throws -> [Int]? {
        guard let id = try input.text(key, required: required) else { return nil }
        guard let path = Self.path(id, in: root), !isHidden(path, in: root) else { throw Problem(message: "There's no topic “\(id)”. Call read_map for the current ids.") }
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

        func line(_ key: String, required: Bool) throws -> String? {
            guard let text = try text(key, required: required) else { return nil }
            return text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }

        func strings(_ key: String, max: Int) throws -> [String]? {
            guard let value = values[key] else { return nil }
            guard let list = value as? [String], list.count <= max else { throw Problem(message: "“\(key)” must be a list of at most \(max) texts.") }
            return list
        }

        /// New topics, as a list of them or as text to read them from.
        func newTopics(required: Bool = true) throws -> [MindNode] {
            guard let text = try text("text", required: false) else {
                if required, values["topics"] == nil { throw Problem(message: "“topics” is missing. Give “topics” or “text”.") }
                return try topics("topics", required: required)
            }
            guard values["topics"] == nil else { throw Problem(message: "Give “topics” or “text”, not both.") }
            let found = OutlineText.topics(from: text)
            guard found.reduce(found.count, { $0 + $1.descendantCount }) <= 1000 else { throw Problem(message: "Add at most 1,000 topics at a time.") }
            func check(_ n: MindNode) throws { _ = try Self.title(n.title, "text"); try n.children.forEach(check) }
            try found.forEach(check)
            return found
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

        static func title(_ value: Any?, _ key: String) throws -> String {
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
        /// Also offered when only one of these is on. The tool itself checks what each change needs.
        var orElse: [AIAccess.Ability] = []

        func isAllowed(_ access: AIAccess) -> Bool { ([ability] + orElse).contains(where: access.allows) }

        var definition: JSON {
            ["name": name, "title": title, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false] as JSON,
             "annotations": ["title": title, "readOnlyHint": ability == .read, "destructiveHint": ability.removes || ability == .edit || orElse.contains(.delete),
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

    private static let reason = text("Why, in one short sentence. The person sees it next to the change.")
    private static let outline = text("Instead of topics: a Markdown list, headings, indented lines or a Mermaid chart to turn into topics.")

    static let all: [Tool] = [
        Tool(name: "list_maps", title: "List maps", ability: .read,
             description: "Lists the mind maps you can use, with when each last changed, its tags, tasks still to do and unsorted thoughts.",
             properties: ["changed_since": text("Only maps changed on or after this day, such as 2026-12-22. Newest first."),
                          "sort": text("name (default) or recent.", ["name", "recent"]), "limit": whole("How many at most. Normally 200.")]),
        Tool(name: "read_map", title: "Read a map", ability: .read,
             description: "Returns a map's topics with their ids, notes, tasks and due dates, and the revision needed to change it. Unsorted thoughts are under a branch called Inbox.",
             properties: ["map": map, "topic": text("Read only this topic id and what's under it."), "depth": whole("How many levels to include."),
                          "format": text("topics (default) has ids. The others are text: markdown is the file, list a plain nested list, and mermaid and opml are for other apps.",
                                         ["topics", "markdown", "list", "mermaid", "opml"])]),
        Tool(name: "search_maps", title: "Search maps", ability: .read,
             description: "Finds topics by words in the title or note, by tag, and by task, in all the maps you can use or in one. Give at least one of query, tags and task.",
             properties: ["query": text("Words that all have to be there."), "map": text("Search only this map. Leave out for all of them."),
                          "tags": ["type": "array", "items": ["type": "string"], "description": "Tags, without #. A topic with any of them is found."] as JSON,
                          "every_tag": yes("Find only topics that have all the tags."), "task": text("open for tasks to do, done, or all.", ["open", "done", "all"]),
                          "filter": text("Name of one of the person's saved filters. get_view lists them."), "limit": whole("How many at most. Normally 60.")]),
        Tool(name: "get_image", title: "See a map", ability: .read,
             description: "Returns a picture of a map or one branch. Use it to judge balance, length and lines. read_map is better for the words.",
             properties: ["map": map, "topic": text("Show only this topic id and what's under it."), "levels": whole("How many levels to show."),
                          "view": text("How to draw it.", viewNames.map(\.key))]),
        Tool(name: "get_link", title: "Get a link", ability: .read,
             description: "Returns a link that opens a map at a topic in the app. Put it in a reminder, a note or an answer, so the person can get back to it.",
             properties: ["map": map, "topic": text("Topic id. Leave out for the map as a whole.")]),
        Tool(name: "get_decisions", title: "See what was decided", ability: .read,
             description: "Says which of your changes the person kept, discarded (and why) or hasn't decided on. Check it before building on them, and don't suggest a discarded change again.",
             properties: ["map": map, "wait_seconds": whole("Wait up to this long, at most 50, until everything is decided.", 0)]),
        Tool(name: "get_view", title: "See what's on screen", ability: .read,
             description: "Says which map is in front and which topic is selected. Use it when the person says \"this\" or \"here\".", properties: [:]),
        Tool(name: "open_map", title: "Open a map", ability: .show, description: "Opens a map in the app and shows it to the person. Can also select a topic and change the view.",
             properties: ["map": map, "topic": text("Topic id to select."), "view": text("How to draw the map.", viewNames.map(\.key)),
                          "focus": yes("Fade everything outside the selected topic's branch."), "levels": whole("Fold to this many levels. 0 shows everything.", 0),
                          "filter": text("Name of a saved filter to turn on. get_view lists them."), "clear_filter": yes("Turn the filter off.")],
             idempotent: true),
        Tool(name: "create_map", title: "Create a map", ability: .create, description: "Makes a new map file in the shared folder. Never replaces a file.",
             properties: ["name": text("The map's name, which is also its center and file name."), "folder": text("Folder inside the shared one."),
                          "note": text("Note for the center."), "topics": topicList, "text": outline, "open": yes("Show it when done.")], required: ["name"]),
        Tool(name: "add_topics", title: "Add topics", ability: .add, description: "Adds topics under a topic. Use parent \"0\" for new main branches. A due date goes at the end of the title, as 📅 2026-12-31.",
             properties: ["map": map, "revision": revision, "parent": text("Topic id to add under."), "topics": topicList, "text": outline, "position": position, "reason": reason],
             required: ["revision", "parent"]),
        Tool(name: "capture", title: "Add loose thoughts", ability: .add,
             description: "Adds thoughts to a map's brain dump, for the person to sort later. Needs no revision. Use it when it isn't clear where something goes.",
             properties: ["map": map, "thoughts": ["type": "array", "items": ["type": "string"], "description": "Short thoughts, one topic each."] as JSON, "reason": reason],
             required: ["thoughts"]),
        Tool(name: "change_map", title: "Make several changes", ability: .edit,
             description: """
             Makes up to 200 changes at once: all of them or none. Better than one call for each. Ids are the ones from the revision, and stay \
             the same for the whole list. Each change has an action: add (parent, topics or text, position, and as: a name for the new topic \
             that later changes can use as an id), edit (topic, title, note, task), move (topic, parent, position), connect (from, to, label), \
             disconnect (from, to) or delete (topic).
             """,
             properties: ["map": map, "revision": revision, "reason": reason, "changes": ["type": "array", "minItems": 1, "maxItems": 200, "description": "The changes, in order.", "items": [
                "type": "object", "required": ["action"], "properties": [
                    "action": text("What to do.", ["add", "edit", "move", "connect", "disconnect", "delete"]), "topic": text("Topic id."), "parent": text("Topic id."),
                    "from": text("Topic id."), "to": text("Topic id."), "as": text("A name for the added topic, such as new1."), "topics": topicList, "text": outline,
                    "title": text("New title."), "note": text("New note."), "task": text("Task state.", ["done", "not_done", "none"]), "label": text("Words on the line."), "position": position,
                ] as JSON] as JSON] as JSON],
             required: ["revision", "changes"], orElse: [.add, .delete]),
        Tool(name: "withdraw_changes", title: "Take back changes", ability: .add,
             description: "Takes back all your changes to a map that are still waiting for the person. What they already kept stays.",
             properties: ["map": map], idempotent: true, orElse: [.edit, .delete]),
        Tool(name: "edit_topic", title: "Edit a topic", ability: .edit, description: "Changes a topic's title, note or task state. What you leave out stays as it is. To set a due date, end the title with 📅 2026-12-31. A new title without one keeps the old date.",
             properties: ["map": map, "revision": revision, "topic": text("Topic id."), "title": text("New title."),
                          "note": text("New note, replacing the old one. Empty removes it."),
                          "task": text("done, not_done, or none to make it an ordinary topic.", ["done", "not_done", "none"]), "reason": reason],
             required: ["revision", "topic"], idempotent: true),
        Tool(name: "move_topic", title: "Move a topic", ability: .edit, description: "Moves a topic, with everything under it, to another parent or place.",
             properties: ["map": map, "revision": revision, "topic": text("Topic id to move."), "parent": text("Topic id to move it under."), "position": position, "reason": reason],
             required: ["revision", "topic", "parent"]),
        Tool(name: "connect_topics", title: "Connect topics", ability: .edit, description: "Draws a line from one topic to another, or removes it. For ideas that belong together but sit on different branches.",
             properties: ["map": map, "revision": revision, "from": text("Topic id where the line starts."), "to": text("Topic id it leads to."),
                          "label": text("A few words on the line."), "remove": yes("Remove the line instead."), "reason": reason],
             required: ["revision", "from", "to"], idempotent: true),
        Tool(name: "delete_topics", title: "Delete topics", ability: .delete, description: "Deletes topics and everything under them.",
             properties: ["map": map, "revision": revision, "topics": ["type": "array", "items": ["type": "string"], "description": "Topic ids."] as JSON, "reason": reason],
             required: ["revision", "topics"]),
        Tool(name: "trash_map", title: "Move a map to the Trash", ability: .trash, description: "Moves a whole map file to the Trash. The map must not be open.",
             properties: ["map": text("Name or path from list_maps.")], required: ["map"]),
    ]
}
