import Foundation

/// Decides whether a file can be opened without losing anything when it is saved again.
///
/// Saving rewrites the whole file from the map, so only files that are marked as maps
/// (`type: mindmap` in the front matter) and hold nothing but headings and bullets are safe.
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

    /// Names each kind of content that isn't a heading or a bullet, in order of appearance.
    private static func unsupported(in body: ArraySlice<String>) -> [String] {
        var found: [String] = []
        func add(_ kind: String) { if !found.contains(kind) { found.append(kind) } }
        func matches(_ line: String, _ pattern: String) -> Bool {
            line.range(of: pattern, options: .regularExpression) != nil
        }
        var fence: String?
        var openBullets: [Int] = []          // indents of the bullets the current line sits under
        /// Four or more spaces beyond what the list allows make a line indented code, not a bullet.
        func isBullet(_ line: String) -> Bool {
            let line = line.replacingOccurrences(of: "\t", with: "    ")
            guard matches(line, #"^ *[-*+](\s{1,4}\S|\s+$)"#) else { return false }
            let indent = line.prefix { $0 == " " }.count
            while let last = openBullets.last, last > indent { openBullets.removeLast() }
            if openBullets.last == indent { return true }
            guard indent <= (openBullets.last.map { $0 + 5 } ?? 3) else { return false }
            openBullets.append(indent)
            return true
        }
        for line in body {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3)); add("code blocks")
            } else if matches(line, #"^ {0,3}(-{3,}|([*_])[ \t]*(\2[ \t]*){2,})[ \t]*$"#) {
                // "- ---" is a bullet the app itself writes, so spaced dashes are not dividers.
                add("divider lines")
            } else if matches(line, #"^ {0,3}#{1,6}(\s|$)"#) {
                openBullets = []
            } else if isBullet(line) {
                continue
            } else if matches(line, #"^[ \t]*[-*+]\s"#) {
                add("indented code")
            } else if trimmed.hasPrefix("<!--") {
                add("comments")
            } else if trimmed.hasPrefix("|") {
                add("tables")
            } else if trimmed.hasPrefix(">") {
                add("quotes")
            } else if matches(trimmed, #"^\d+[.)]\s"#) {
                add("numbered lists")
            } else {
                add("paragraphs")
            }
        }
        return found
    }
}
