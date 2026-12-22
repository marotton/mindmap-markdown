import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let markdownText = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

/// A reference-type document: edits are visible immediately (a FileDocument binding defers
/// writes, so a read right after a write returns the old tree), and undo is explicit,
/// which lets "add topic + type its title" collapse into a single undo step.
final class MindMapDocument: ReferenceFileDocument {
    static var readableContentTypes: [UTType] { [.markdownText, .plainText] }
    static var writableContentTypes: [UTType] { [.markdownText] }

    @Published private(set) var root: MindNode { didSet { review.update(root); note() } }
    /// Changes AI apps suggested. They're never saved until the person keeps them.
    @Published private(set) var review: Review
    /// What became of each suggestion.
    let log = ReviewLog()
    /// Told when AI changes become part of the map: which AI app, and how many.
    var onKept: ((String, Int) -> Void)?
    /// The YAML block at the top of the file. Not part of undo: only `created` and any keys
    /// the user added by hand live here, and the app never edits those.
    private(set) var frontMatter: FrontMatter

    init(root: MindNode = .blank, frontMatter: FrontMatter = FrontMatter()) { self.root = root; review = Review(root); self.frontMatter = frontMatter }

    required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { throw CocoaError(.fileReadCorruptFile) }
        if let problem = MapFileCheck.problem(in: text, requireType: Preferences.requireType,
                                              refuseUnsupported: Preferences.refuseUnsupported) {
            throw MapFileCheck.error(for: problem, fileName: configuration.file.filename ?? "This file")
        }
        let name = configuration.file.filename.map { ($0 as NSString).deletingPathExtension } ?? "Central Idea"
        let map = MarkdownCodec.parse(text, fallbackTitle: name)
        root = map
        review = Review(map)
        let fileCreated = configuration.file.fileAttributes[FileAttributeKey.creationDate.rawValue] as? Date
        frontMatter = FrontMatter.parse(text, fileCreated: fileCreated)
    }

    struct Snapshot { var root: MindNode; var frontMatter: FrontMatter }

    /// Stores a note that is still being typed. Set by the editor.
    var commitPendingEdits: (() -> Void)?

    func snapshot(contentType: UTType) throws -> Snapshot {
        if Thread.isMainThread { commitPendingEdits?() }
        return Snapshot(root: root, frontMatter: frontMatter)
    }

    func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        let text = MarkdownCodec.serialize(snapshot.root, frontMatter: snapshot.frontMatter)
        return FileWrapper(regularFileWithContents: Data(text.utf8))
    }

    /// Applies an edit as one undoable step. Registering the undo is also what marks the
    /// document dirty, so autosave picks the change up.
    func apply(_ actionName: String, undo: UndoManager?, _ change: (inout MindNode) -> Void) {
        var next = root
        change(&next)
        next.tidyInbox(previous: root)
        next.tidyConnections(previous: root)
        guard next != root else { return }
        replace(with: next, actionName: actionName, undo: undo)
    }

    // MARK: Suggestions from AI apps

    func suggest(_ edits: [MapEdit], client: String, reason: String = "") {
        let group = UUID()
        for edit in edits { review.add(edit, client: client, group: group, reason: reason, to: root) }
        note(replaced: true)
    }

    private func note(replaced: Bool = false) {
        guard !review.suggestions.isEmpty || !log.entries.isEmpty else { return }
        let map = review.display, old = root
        log.update(review.suggestions, replaced: replaced) { $0.edit.summary(in: map, old: old) }
    }

    /// An AI app takes back what it suggested. Returns how many changes that were.
    func withdraw(_ client: String) -> Int {
        let own = review.suggestions.filter { $0.client == client }
        own.forEach { review.discard($0.id) }
        review.update(root)
        log.forget(Set(own.map(\.id)))
        note()              // what another AI app built on them can't be made anymore
        return own.count
    }

    /// Makes suggested changes part of the map, as one step that can be undone.
    func keep(_ ids: [UUID], undo: UndoManager?) {
        var edits: [MapEdit] = [], next = root
        let before = review.suggestions
        for id in ids {
            let some = review.take(id, from: next)
            edits += some
            some.forEach { _ = $0.apply(to: &next) }
        }
        guard !edits.isEmpty else { return }
        let left = Set(review.suggestions.map(\.id)), kept = before.filter { !left.contains($0.id) }
        log.decide(Set(kept.map(\.id)), .kept)
        for (client, some) in Dictionary(grouping: kept, by: \.client) { onKept?(client, some.count) }
        apply(edits.count == 1 ? "Keep Suggestion" : "Keep Suggestions", undo: undo) { map in edits.forEach { _ = $0.apply(to: &map) } }
        review.update(root)
    }

    func discard(_ id: UUID?, reason: String = "") { discard(id.map { [$0] } ?? review.suggestions.map(\.id), reason: reason) }

    func discard(_ ids: [UUID], reason: String = "") {
        log.decide(Set(ids), .discarded, reason: reason)
        ids.forEach { review.discard($0) }
        review.update(root)
        note()              // what built on them can't be made anymore
    }

    /// Call before the person changes topics. Working on a suggested topic keeps it.
    func adopt(_ topics: [UUID?], undo: UndoManager?) {
        let ids = review.suggestions.filter { s in
            if case .delete = s.edit { return false }
            return topics.contains { $0.map { $0 == s.edit.topic || s.edit.creates.contains($0) } ?? false }
        }.map(\.id)
        if !ids.isEmpty { keep(ids, undo: undo) }
    }

    func replace(with next: MindNode, actionName: String, undo: UndoManager?) {
        let previous = root
        root = next
        undo?.registerUndo(withTarget: self) { doc in
            doc.replace(with: previous, actionName: actionName, undo: undo)
        }
        undo?.setActionName(actionName)
    }
}
