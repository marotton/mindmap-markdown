import Foundation

/// Decides whether a file can be opened without losing anything when it is saved again.
///
/// Saving rewrites the whole file from the map, so only files that are marked as maps
/// (`type: mindmap` in the front matter) and hold nothing but headings, bullets and notes are safe.
enum MapFileCheck {
    enum Problem: Equatable {
        case notMarkedAsMap
        case unsupported([String])
    }

    static func problem(in text: String, requireType: Bool = true, refuseUnsupported: Bool = true) -> Problem? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        let end = frontMatterEnd(lines)
        if requireType {
            guard let end, isMindmap(lines[1..<end]) else { return .notMarkedAsMap }
        }
        guard refuseUnsupported else { return nil }
        let found = unsupported(in: lines[(end.map { $0 + 1 } ?? 0)...])
        return found.isEmpty ? nil : .unsupported(found)
    }

    /// The error shown when a file is refused.
    static func error(for problem: Problem, fileName: String) -> NSError {
        let title: String, detail: String
        switch problem {
        case .notMarkedAsMap:
            title = "“\(fileName)” isn’t marked as a mind map."
            detail = "The file was not changed. To open it as a map, add “type: mindmap” to the front matter at the top."
        case .unsupported(let kinds):
            title = "“\(fileName)” has content a mind map can’t keep."
            detail = "The file was not changed. Saving it here would lose or change: \(kinds.joined(separator: ", "))."
        }
        return NSError(domain: "MindmapMarkdown.MapFileCheck", code: 1, userInfo: [
            NSLocalizedDescriptionKey: title + " " + detail,
            NSLocalizedFailureReasonErrorKey: detail,
        ])
    }

    /// `nil` when the front matter starts but doesn't end, so more of the file is needed.
    static func isMarked(_ start: String) -> Bool? {
        let lines = start.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return false }
        return frontMatterEnd(lines).map { isMindmap(lines[1..<$0]) }
    }

    private static func frontMatterEnd(_ lines: [String]) -> Int? {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        return lines.indices.dropFirst().first {
            ["---", "..."].contains(lines[$0].trimmingCharacters(in: .whitespaces))
        }
    }

    private static func isMindmap(_ frontMatter: ArraySlice<String>) -> Bool {
        for line in frontMatter {
            guard line.first != " ", line.first != "\t", let colon = line.firstIndex(of: ":"),
                  line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "type" else { continue }
            var value = String(line[line.index(after: colon)...])
            if let comment = value.range(of: " #") { value = String(value[..<comment.lowerBound]) }
            return value.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")).lowercased() == "mindmap"
        }
        return false
    }

    /// Names each kind of content a map would lose or move, in order of appearance.
    private static func unsupported(in body: ArraySlice<String>) -> [String] {
        var found: [String] = []
        func add(_ kind: String) { if !found.contains(kind) { found.append(kind) } }
        func matches(_ line: String, _ pattern: String) -> Bool {
            line.range(of: pattern, options: .regularExpression) != nil
        }
        /// A heading or bullet that text could belong to. Headings have no indent.
        struct Topic { var indent: Int?; var hasChildren = false }
        enum Previous { case heading, bullet, note, blank }
        var fence: String?
        var heading: Topic?
        var titleLevel: Int?
        var bullets: [Topic] = []            // the bullets the current line sits under
        var previous = Previous.blank

        /// Four or more spaces beyond what the list allows make a line indented code, not a bullet.
        func openBullet(indent: Int) -> Bool {
            while let last = bullets.last?.indent, last > indent { bullets.removeLast() }
            if bullets.last?.indent == indent { bullets[bullets.count - 1] = Topic(indent: indent); return true }
            guard indent <= (bullets.last?.indent.map { $0 + 5 } ?? 3) else { return false }
            if bullets.isEmpty { heading?.hasChildren = true } else { bullets[bullets.count - 1].hasChildren = true }
            bullets.append(Topic(indent: indent))
            return true
        }

        /// Text is a note when it follows its topic directly. After the topic's children it
        /// would move when saved.
        func checkNote(indent: Int) {
            while let last = bullets.last?.indent, indent < last + 2 { bullets.removeLast() }
            let owner = bullets.last ?? heading
            if owner == nil { add("text above the title") }
            else if indent - (owner?.indent.map { $0 + 2 } ?? 0) >= 4 { add("indented code") }
            else if previous == .bullet { add("wrapped lines") }
            else if owner?.hasChildren == true { add("text after a list") }
        }

        for raw in body {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.isEmpty { previous = .blank; continue }
            let indent = line.prefix { $0 == " " }.count
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3)); add("code blocks")
            } else if matches(line, #"^ {0,3}(-{3,}|([*_])[ \t]*(\2[ \t]*){2,})[ \t]*$"#) {
                // "- ---" is a bullet the app itself writes, so spaced dashes are not dividers.
                add("divider lines")
            } else if previous == .note, matches(trimmed, #"^(=+|-+)$"#) {
                add("underlined headings")
            } else if matches(line, #"^ {0,3}#{1,6}(\s|$)"#) {
                // A map has one center, so a second title would end up under the first.
                let level = trimmed.prefix { $0 == "#" }.count
                if let titleLevel { if level <= titleLevel { add("more than one title") } }
                else { titleLevel = level; if !bullets.isEmpty { add("a list above the title") } }
                heading?.hasChildren = true
                heading = Topic(indent: nil)
                bullets = []
                previous = .heading
                continue
            } else if matches(line, #"^ *[-*+](\s{1,4}\S|\s*$)"#), openBullet(indent: indent) {
                previous = .bullet
                continue
            } else if matches(line, #"^[ \t]*[-*+]\s"#) {
                add("indented code")
            } else if trimmed.hasPrefix("<") {
                add(trimmed.hasPrefix("<!--") ? "comments" : "HTML")
            } else if trimmed.hasPrefix("|") {
                add("tables")
            } else if trimmed.hasPrefix(">") {
                add("quotes")
            } else if matches(trimmed, #"^\d{1,9}[.)](\s|$)"#) {
                add("numbered lists")
            } else {
                checkNote(indent: indent)
                previous = .note
                continue
            }
            previous = .blank
        }
        return found
    }
}
