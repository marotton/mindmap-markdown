import Foundation

/// The YAML block at the top of a map file:
///
///     ---
///     created: 2026-11-24
///     modified: 2026-11-24
///     type: mindmap
///     ---
///
/// `created` is kept from the file, `modified` is the day of the save, and `type` is always
/// `mindmap`. Any other keys (tags, aliases…) are kept exactly as written.
struct FrontMatter: Equatable {
    var created: String
    var extraLines: [String] = []

    /// `ai: false` or `ai: no` keeps AI apps away from the whole map.
    var isPrivate: Bool {
        extraLines.contains { line in
            // A comment can follow the value, and both sides can be in quotes.
            let parts = line.replacingOccurrences(of: #"\s#.*$"#, with: "", options: .regularExpression)
                .split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")).lowercased() }
            return parts.count == 2 && parts[0] == "ai" && ["false", "no", "off"].contains(parts[1])
        }
    }

    static let managedKeys: Set<String> = ["created", "modified", "type"]

    init(created: Date = Date()) { self.created = FrontMatter.day(created) }

    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Reads the front matter block if the text starts with one. `fileCreated` is used when
    /// the file has no `created:` of its own (maps saved before front matter existed).
    static func parse(_ text: String, fileCreated: Date? = nil) -> FrontMatter {
        var fm = FrontMatter(created: fileCreated ?? Date())
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return fm }
        var skippingValue = false              // continuation lines of a key we rewrite
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." { break }
            let isContinuation = line.first == " " || line.first == "\t" || trimmed.hasPrefix("- ") || trimmed.isEmpty
            if isContinuation {
                if !skippingValue { fm.extraLines.append(line) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { fm.extraLines.append(line); skippingValue = false; continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if managedKeys.contains(key) {
                skippingValue = true
                if key == "created" {
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if !value.isEmpty { fm.created = value }
                }
            } else {
                skippingValue = false
                fm.extraLines.append(line)
            }
        }
        while fm.extraLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { fm.extraLines.removeLast() }
        return fm
    }

    func render(modified: Date) -> String {
        (["---", "created: \(created)", "modified: \(FrontMatter.day(modified))", "type: mindmap"]
            + extraLines + ["---"]).joined(separator: "\n")
    }
}

/// Reads and writes mind maps as plain Markdown that reads like a normal document.
///
///     ---
///     created: 2026-11-24
///     modified: 2026-11-24
///     type: mindmap
///     ---
///
///     # Central Idea
///
///     ## Branch
///
///     - Detail
///       - Smaller detail
///
///     ## Another branch
///
/// Main branches become `##` headings and their sub-branches `###` headings (when they have
/// something under them); everything deeper is a nested `- ` list. A topic's note is a paragraph
/// below it. Folding is a view setting and is not written to the file.
///
/// On input, headings (`##`, `###`…), nested lists (`-`, `*`, `+`, `1.`) and front matter are
/// understood. Task boxes (`[ ]`, `[x]`) stay in the title as written. `MapFileCheck` decides
/// which files may be opened at all. Markmap's
/// `<!-- markmap: fold -->` marker in older files still opens those branches folded.
enum MarkdownCodec {
    private static let foldRegex = try! NSRegularExpression(pattern: #"\s*<!--\s*markmap:\s*fold\s*-->"#)
    private static let commentRegex = try! NSRegularExpression(pattern: #"^\s*<!--.*-->\s*$"#)
    private static let headingRegex = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})(?:\s+(.*?))?(?:\s+#+)?\s*$"#)
    private static let listRegex = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+]|\d{1,9}[.)])(?:\s+(.*))?$"#)

    /// Branches down to this heading level are written as headings; deeper ones as bullets.
    private static let deepestHeading = 3

    // MARK: Writing

    static func serialize(_ root: MindNode, frontMatter: FrontMatter = FrontMatter(),
                          modified: Date = Date()) -> String {
        var out = Lines(lines: [frontMatter.render(modified: modified), "", heading(1, root.title)])
        /// A group of siblings becomes headings only if one of them has topics under it —
        /// a list of one-liners reads better as bullets than as a stack of tiny headings.
        /// Tasks only work in Markdown as list items, so a group with a task is always bullets.
        func section(_ nodes: [MindNode], headingLevel: Int) {
            guard !nodes.isEmpty else { return }
            if headingLevel <= deepestHeading, !nodes.contains(where: { $0.isDone != nil }),
               nodes.contains(where: { !$0.children.isEmpty }) {
                for node in nodes {
                    out.lines += ["", heading(headingLevel, node.title)]
                    out.note(node, indent: "")
                    section(node.children, headingLevel: headingLevel + 1)
                }
            } else {
                out.lines.append("")
                out.bullets(nodes, 0)
            }
        }

        out.note(root, indent: "")
        section(root.children, headingLevel: 2)
        return out.lines.joined(separator: "\n") + "\n"
    }

    /// Topics as one nested list, for other apps. Lines between topics mean nothing there.
    static func list(_ topics: [MindNode]) -> String {
        func plain(_ n: MindNode) -> MindNode {
            var parts = TitleParts(n.title)
            parts.connections = []
            parts.blockID = nil
            return MindNode(title: parts.title, children: n.children.map(plain), note: n.note)
        }
        var out = Lines(lines: [])
        out.bullets(topics.map(plain), 0)
        return out.lines.joined(separator: "\n") + "\n"
    }

    private struct Lines {
        var lines: [String]
        var noteEnds: Set<Int> = []

        /// A note is a paragraph of its own, indented to sit inside its list item.
        mutating func note(_ node: MindNode, indent: String) {
            let text = NoteText.save(node.note)
            if !text.isEmpty { lines += [""] + text.map { $0.isEmpty ? "" : indent + $0 } }
        }

        mutating func bullets(_ nodes: [MindNode], _ level: Int) {
            let indent = String(repeating: "  ", count: level)
            for node in nodes {
                // After a note, a blank line keeps the next item easy to see.
                if let last = lines.last, !last.isEmpty, noteEnds.contains(lines.count) { lines.append("") }
                lines.append("\(indent)- \(MarkdownCodec.clean(node.title))")
                note(node, indent: indent + "  ")
                if !node.note.isEmpty { noteEnds.insert(lines.count) }
                bullets(node.children, level + 1)
            }
        }
    }

    /// A title ending in `#` gets a closing `#`, or Markdown would read its tail as decoration.
    private static func heading(_ level: Int, _ title: String) -> String {
        let text = clean(title)
        return String(repeating: "#", count: level) + " " + text + (text.hasSuffix("#") ? " #" : "")
    }

    /// On one line. Reading ends a line at any of these characters, not only at "\n".
    private static func clean(_ s: String) -> String {
        s.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    // MARK: Reading

    private final class Box {
        var title: String, collapsed: Bool, children: [Box] = [], note: [String] = []
        init(_ title: String, _ collapsed: Bool = false) { self.title = title; self.collapsed = collapsed }
        func node() -> MindNode {
            MindNode(title: title, children: children.map { $0.node() }, collapsed: collapsed,
                     note: NoteText.tidy(note.joined(separator: "\n")))
        }
    }

    static func parse(_ text: String, fallbackTitle: String = "Central Idea") -> MindNode {
        var root: Box?
        var rootLevel = 0                       // heading level of the root (0 = synthesized)
        var stack: [Box] = []                   // stack[d] = latest node at depth d
        var base = 0                            // depth of the heading that owns the current list
        var listStack: [(indent: Int, level: Int)] = []
        var inFence = false, inFrontMatter = false
        var noteOwner: Box?                     // who a blank line would belong to

        func ensureRoot() {
            if root == nil { let r = Box(fallbackTitle); root = r; stack = [r] }
        }
        @discardableResult func insert(_ box: Box, depth: Int) -> Int {
            let parent = max(0, min(depth - 1, stack.count - 1))
            stack[parent].children.append(box)
            stack = Array(stack.prefix(parent + 1)) + [box]
            return parent + 1
        }

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        for (n, raw) in lines.enumerated() {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if n == 0 && trimmed == "---" { inFrontMatter = true; continue }
            if inFrontMatter { if trimmed == "---" || trimmed == "..." { inFrontMatter = false }; continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle(); continue }
            if inFence { continue }
            if trimmed.isEmpty { noteOwner?.note.append(""); continue }

            let whole = NSRange(location: 0, length: (line as NSString).length)
            if commentRegex.firstMatch(in: line, range: whole) != nil { continue }

            let (content, folded) = stripFold(line)
            let previousOwner = noteOwner
            noteOwner = nil
            let ns = content as NSString
            let range = NSRange(location: 0, length: ns.length)

            if let m = headingRegex.firstMatch(in: content, range: range) {
                let level = m.range(at: 1).length
                let titleRange = m.range(at: 2)
                let title = titleRange.location == NSNotFound ? "" : ns.substring(with: titleRange)
                listStack = []
                if root == nil {
                    let r = Box(title, folded); root = r; stack = [r]; rootLevel = level; base = 0
                } else {
                    base = insert(Box(title, folded), depth: max(1, level - rootLevel))
                }
            } else if let m = listRegex.firstMatch(in: content, range: range) {
                ensureRoot()
                let indent = m.range(at: 1).length
                let titleRange = m.range(at: 2)
                let title = titleRange.location == NSNotFound ? "" : ns.substring(with: titleRange)
                while let last = listStack.last, last.indent > indent { listStack.removeLast() }
                let level: Int
                if let last = listStack.last, last.indent == indent { level = last.level }
                else { level = (listStack.last?.level ?? 0) + 1; listStack.append((indent, level)) }
                insert(Box(title, folded), depth: base + level)
            } else {
                ensureRoot()
                // Plain text is a note on the list item it's indented under, or on the heading.
                let indent = line.prefix { $0 == " " }.count
                let item = listStack.last { indent >= $0.indent + 2 }
                let owner = stack[min(item.map { base + $0.level } ?? base, stack.count - 1)]
                if owner !== previousOwner, !owner.note.isEmpty { owner.note.append("") }
                // Spaces at the end of a line can mean a line break, so they stay.
                owner.note.append(NoteText.unescape(String(raw.drop { $0.isWhitespace })))
                noteOwner = owner
            }
        }
        ensureRoot()
        return root!.node()
    }

    private static func stripFold(_ s: String) -> (String, Bool) {
        let ns = s as NSString
        let r = NSRange(location: 0, length: ns.length)
        guard foldRegex.firstMatch(in: s, range: r) != nil else { return (s, false) }
        return (foldRegex.stringByReplacingMatches(in: s, range: r, withTemplate: ""), true)
    }
}
