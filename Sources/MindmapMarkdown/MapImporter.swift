import Foundation

/// Turns OPML outlines and FreeMind maps into maps.
enum MapImporter {
    static let extensions = ["opml", "mm"]

    enum Failure: LocalizedError {
        case unreadable, empty, notAMap
        var errorDescription: String? {
            switch self {
            case .unreadable: return "The file isn’t valid XML."
            case .empty: return "The file has no topics."
            case .notAMap: return "The file isn’t an OPML outline or a FreeMind map."
            }
        }
    }

    static func read(_ data: Data, name: String) throws -> MindNode {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]), let top = xml.rootElement()
        else { throw Failure.unreadable }
        let topics: [MindNode], title: String?
        switch top.name?.lowercased() {
        case "opml":
            topics = (top.elements(forName: "body").first?.elements(forName: "outline") ?? []).map(outline)
            title = top.elements(forName: "head").first?.elements(forName: "title").first?.stringValue
        case "map":
            topics = top.elements(forName: "node").map(freeMind)
            title = nil
        default: throw Failure.notAMap
        }
        guard let first = topics.first else { throw Failure.empty }
        // One topic at the top is the center. Several need a center to hang from.
        if topics.count == 1 { return first }
        return MindNode(title: oneLine(title ?? "").isEmpty ? name : oneLine(title!), children: topics)
    }

    private static func outline(_ e: XMLElement) -> MindNode {
        func value(_ name: String) -> String { e.attribute(forName: name)?.stringValue ?? "" }
        let text = value("text").isEmpty ? value("title") : value("text")
        var node = MindNode(title: oneLine(text), children: e.elements(forName: "outline").map(outline),
                            note: NoteText.tidy(value("_note")))
        switch value("_status").lowercased() {
        case "checked": node.setDone(true)
        case "unchecked": node.setDone(false)
        default: break
        }
        return node
    }

    private static func freeMind(_ e: XMLElement) -> MindNode {
        var title = e.attribute(forName: "TEXT")?.stringValue ?? "", notes: [String] = []
        for rich in e.elements(forName: "richcontent") {
            let text = plain(rich)
            switch rich.attribute(forName: "TYPE")?.stringValue?.uppercased() {
            case "NODE": if title.isEmpty { title = text }
            default: notes.append(text)
            }
        }
        if let link = e.attribute(forName: "LINK")?.stringValue, !link.isEmpty { notes.append(link) }
        return MindNode(title: oneLine(title), children: e.elements(forName: "node").map(freeMind),
                        note: NoteText.tidy(notes.joined(separator: "\n\n")))
    }

    /// The words in a bit of HTML, one line per paragraph.
    private static func plain(_ node: XMLNode) -> String {
        var out = ""
        func visit(_ n: XMLNode) {
            let name = n.name?.lowercased() ?? ""
            if n.kind == .text {
                out += (n.stringValue ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            }
            if ["head", "style", "script"].contains(name) { return }
            n.children?.forEach(visit)
            if ["p", "br", "li", "div", "tr"].contains(name) { out += "\n" }
        }
        visit(node)
        return out.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func oneLine(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
