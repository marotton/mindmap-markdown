import Foundation

/// A Mermaid chart found in a file.
struct MermaidChart: Equatable {
    /// The nearest heading above the chart, or "" at the top of a file.
    let heading: String
    let line: Int              // where the chart starts, counted from 1
    let source: String

    static let fileExtensions = ["mmd", "mermaid"]

    /// Every ```mermaid block in a Markdown file, or the whole text of a Mermaid file.
    static func find(in text: String, fileExtension: String) -> [MermaidChart] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if fileExtensions.contains(fileExtension.lowercased()) {
            return text.allSatisfy(\.isWhitespace) ? [] : [MermaidChart(heading: "", line: 1, source: text)]
        }
        var charts: [MermaidChart] = [], heading = ""
        var fence: (mark: Character, count: Int, indent: Int, isMermaid: Bool, start: Int)?
        var block: [String] = []
        var items: [Int] = []       // where the text of each open list item starts
        for (n, line) in lines.enumerated() {
            // Charts inside a quote or callout have "> " in front of every line.
            let bare = line.replacingOccurrences(of: #"^[ \t]*(>[ ]?)+"#, with: "", options: .regularExpression)
            let trimmed = bare.trimmingCharacters(in: .whitespaces)
            let indent = columns(bare.prefix { $0 == " " || $0 == "\t" })
            if fence == nil, !trimmed.isEmpty { items.removeAll { $0 > indent } }
            let mark = trimmed.first
            let count = mark == "`" || mark == "~" ? trimmed.prefix { $0 == mark }.count : 0
            if let f = fence {
                if mark == f.mark, count >= f.count, trimmed.count == count {
                    if f.isMermaid { charts.append(MermaidChart(heading: heading, line: f.start, source: block.joined(separator: "\n"))) }
                    fence = nil
                } else if f.isMermaid {
                    block.append(String(strip(bare, f.indent)))
                }
            } else if indent - (items.last ?? 0) >= 4 {
                continue            // indented code, so a fence in it is only an example
            } else if count >= 3 {
                let language = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).split { $0 == " " || $0 == "{" }.first
                fence = (mark!, count, bare.prefix { $0 == " " }.count, language?.lowercased() == "mermaid", n + 1)
                block = []
            } else if trimmed.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil {
                heading = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            } else if let marker = trimmed.range(of: #"^([-*+]|\d{1,9}[.)])[ \t]+(?=\S)"#, options: .regularExpression) {
                let space = bare.prefix { $0 == " " || $0 == "\t" }.count
                items.append(columns(bare.prefix(space + trimmed.distance(from: marker.lowerBound, to: marker.upperBound))))
            }
        }
        return charts
    }

    /// How many columns the start of a line takes up. A tab goes to the next multiple of four.
    private static func columns(_ start: Substring) -> Int {
        start.reduce(0) { $0 + ($1 == "\t" ? 4 - $0 % 4 : 1) }
    }

    /// Removes the indent of a block that sits inside a list.
    private static func strip(_ line: String, _ indent: Int) -> Substring {
        line.dropFirst(min(indent, line.prefix { $0 == " " }.count))
    }
}
