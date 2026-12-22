import Foundation

/// Notes are saved as plain paragraphs. A line that Markdown would read as something else,
/// such as "- x" or "# x", gets a backslash so it stays part of the note.
enum NoteText {
    /// Drops space at the start of each line and extra blank lines, which paragraphs can't keep.
    static func tidy(_ note: String) -> String {
        var lines: [String] = []
        for raw in note.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines) {
            let line = String(raw.drop { $0.isWhitespace })
            if line.isEmpty && (lines.isEmpty || lines.last == "") { continue }
            lines.append(line)
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// The lines to save for a note that has been tidied.
    static func save(_ note: String) -> [String] {
        note.isEmpty ? [] : note.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).map(escape)
    }

    private static let special = try! NSRegularExpression(
        pattern: #"^(?:#{1,6}(?:\s|$)|[-*+](?:\s|$)|[-*_]{3,}|=+\s*$|-+\s*$|`{3}|~{3}|>|\||<|(?:\*[ \t]*){3}|(?:_[ \t]*){3})"#)

    static func escape(_ line: String) -> String {
        let all = NSRange(line.startIndex..., in: line)
        if special.firstMatch(in: line, range: all) != nil { return "\\" + line }
        // "1. x" becomes "1\. x", and "1\. x" becomes "1\\. x".
        if let m = line.range(of: #"^\d{1,9}\\*[.)](?=\s|$)"#, options: .regularExpression) {
            return line.replacingCharacters(in: m, with: line[m].dropLast() + "\\" + String(line[m].last!))
        }
        // A backslash that reading would remove needs another in front of it.
        return line.hasPrefix("\\") && unescape(line) != line ? "\\" + line : line
    }

    /// Undoes `escape`, and leaves every other backslash alone.
    static func unescape(_ line: String) -> String {
        if line.hasPrefix("\\") {
            let rest = String(line.dropFirst())
            return escape(rest) == line ? rest : line
        }
        guard let m = line.range(of: #"^\d{1,9}\\+[.)](?=\s|$)"#, options: .regularExpression) else { return line }
        let slash = line[m].firstIndex(of: "\\")!
        var rest = line
        rest.remove(at: slash)
        return rest
    }
}
