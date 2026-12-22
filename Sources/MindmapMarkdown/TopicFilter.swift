import Foundation

/// Which topics to look for: words, tags and tasks. Search by AI apps and saved filters share it.
struct TopicFilter: Codable, Equatable, Hashable {
    enum Tasks: String, Codable, CaseIterable, Identifiable {
        case any, open, done, all
        var id: String { rawValue }
        var label: String {
            switch self {
            case .any: return "Any topic"
            case .open: return "Tasks to do"
            case .done: return "Tasks done"
            case .all: return "All tasks"
            }
        }
    }

    var words = ""
    var tags: [String] = []
    var needsEveryTag = false
    var tasks = Tasks.any

    /// The tag, when that's all it looks for.
    var onlyTag: String? { tags.count == 1 && self == TopicFilter(tags: tags) ? tags[0] : nil }

    var isEmpty: Bool { words.allSatisfy(\.isWhitespace) && tags.isEmpty && tasks == .any }

    /// A tag also stands for the ones inside it, as in Obsidian: "work" finds "#work/home".
    static func has(_ tags: [String], _ wanted: String) -> Bool { tags.contains { $0 == wanted || $0.hasPrefix(wanted + "/") } }

    func matches(_ topic: MindNode) -> Bool {
        switch tasks {
        case .any: break
        case .open: if topic.isDone != false { return false }
        case .done: if topic.isDone != true { return false }
        case .all: if topic.isDone == nil { return false }
        }
        if !tags.isEmpty {
            let own = topic.tags, found = tags.map { Self.has(own, $0.lowercased()) }
            guard needsEveryTag ? !found.contains(false) : found.contains(true) else { return false }
        }
        let list = words.lowercased().split(whereSeparator: \.isWhitespace)
        guard !list.isEmpty else { return true }
        let text = (topic.shown + " " + topic.note).lowercased()
        return list.allSatisfy { text.contains($0) }
    }
}
