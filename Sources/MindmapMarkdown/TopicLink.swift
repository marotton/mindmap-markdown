import AppKit

/// A web-style link that opens a map at one topic, from any app:
/// `mindmap-markdown://open?file=/…/Trip.md&id=link-k3f9ab&title=Museum`.
struct TopicLink: Equatable {
    static let scheme = "mindmap-markdown"
    /// IDs made for links start with this, so removing a line between topics doesn't take them away.
    static let prefix = "link-"

    var file: String
    var id: String?
    /// Finds the topic if the ID is gone.
    var title: String?
    /// Where it was, such as 1.2, to tell topics with the same words apart.
    var at: String?

    init(file: URL, topic: MindNode?, at place: [Int] = []) {
        at = place.isEmpty ? nil : place.map { String($0 + 1) }.joined(separator: ".")
        self.file = file.path
        id = topic?.blockID
        title = topic?.shown
    }

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host?.lowercased() == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        guard let file = value("file"), file.hasPrefix("/"), MapLibrary.isMarkdown(URL(fileURLWithPath: file)) else { return nil }
        self.file = file
        id = value("id")
        title = value("title")
        at = value("at")
    }

    var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "file", value: file)] + [("id", id), ("title", title), ("at", at)].compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        // A plus sign would be read as a space by some apps, and a bracket ends a Markdown link.
        let text = parts.url!.absoluteString.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return URL(string: text) ?? parts.url!
    }
}

extension MindNode {
    /// Gives a topic an ID that links can use. One made for a line would go away with the line,
    /// so it's changed into one that stays.
    mutating func addLinkID(_ topic: UUID) {
        guard let path = indexPath(of: topic), !self[path: path].label.isEmpty else { return }
        let known = blockIDs, old = self[path: path].blockID
        if let old, !Connection.isMade(old), known[old] == topic { return }
        var id = TopicLink.prefix + (old ?? Connection.newID())
        while known[id] != nil { id = TopicLink.prefix + Connection.newID() }
        var parts = TitleParts(self[path: path].title)
        parts.blockID = id
        self[path: path].title = parts.title
        if let old, known[old] == topic { redirectConnections(from: old, to: id) }
    }

    /// The place of the topic a link means: by ID, or else by its words.
    func place(id: String?, title: String?, at: String? = nil) -> [Int]? {
        if let id, let topic = blockIDs[id] { return indexPath(of: topic) }
        guard let wanted = title?.lowercased() else { return nil }
        if let at, let path = AITools.path(at, in: self), self[path: path].shown.lowercased() == wanted { return path }
        func search(_ n: MindNode, _ path: [Int]) -> [Int]? {
            if n.shown.lowercased() == wanted { return path }
            for (i, child) in n.children.enumerated() { if let found = search(child, path + [i]) { return found } }
            return nil
        }
        return search(self, [])
    }

    /// The topic a `[[map#heading]]` or `[[map#^id]]` link means.
    func place(anchor: String) -> [Int]? {
        anchor.isEmpty ? nil : anchor.hasPrefix("^") ? place(id: String(anchor.dropFirst()), title: nil) : place(id: nil, title: anchor)
    }
}
