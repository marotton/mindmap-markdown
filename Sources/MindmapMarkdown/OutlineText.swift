import Foundation

/// Turns text from anywhere into topics: a list, an AI app's answer, a Mermaid chart or plain
/// lines. Nothing is left out: what isn't a heading or list item becomes a note or a topic.
enum OutlineText {
    private final class Box {
        let title: String, whole: MindNode?
        var note: [String] = [], children: [Box] = []
        init(_ title: String) { self.title = title; whole = nil }
        /// A topic that's already complete, from a chart.
        init(_ whole: MindNode) { title = ""; self.whole = whole }
        func node() -> MindNode {
            whole ?? MindNode(title: title, children: children.map { $0.node() }, note: NoteText.tidy(note.joined(separator: "\n")))
        }
    }

    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})\s+(.*?)(?:\s+#+)?\s*$"#)
    private static let item = try! NSRegularExpression(pattern: #"^( *)(?:[-*+•◦▪‣]|\d{1,9}[.)])\s+(.*\S)\s*$"#)

    static func topics(from text: String) -> [MindNode] {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines).joined(separator: "\n").replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\0", with: "")
        if let chart = MermaidMap.read(clean) { return chart }
        var lines = clean.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\t", with: "    ") }
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }),
           lines[1..<end].contains(where: { $0.contains(":") }) { lines.removeFirst(end + 1) }

        func match(_ pattern: NSRegularExpression, _ line: String) -> [String]? {
            pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)).map { m in
                (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
            }
        }
        func isFence(_ line: String) -> Bool { let t = line.trimmingCharacters(in: .whitespaces); return t.hasPrefix("```") || t.hasPrefix("~~~") }
        func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
        let hasStructure = lines.contains { match(heading, $0) != nil || match(item, $0) != nil || isFence($0) }

        /// Topics that later lines can go under. A heading has a level, a list item an indent.
        enum Place { case heading(Int), item(Int) }
        var top: [Box] = [], open: [(place: Place, box: Box)] = []
        func add(_ title: String, at place: Place) {
            while let last = open.last {
                switch (last.place, place) {
                case (.item, .heading): open.removeLast(); continue
                case (.heading(let a), .heading(let b)) where a >= b: open.removeLast(); continue
                case (.item(let a), .item(let b)) where a >= b: open.removeLast(); continue
                default: break
                }
                break
            }
            let box = Box(tidy(title))
            if let parent = open.last?.box { parent.children.append(box) } else { top.append(box) }
            open.append((place, box))
        }

        var fence: (mark: String, isChart: Bool, lines: [String])?, afterBlank = false
        for (n, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let f = fence {
                guard trimmed.hasPrefix(f.mark), trimmed.allSatisfy({ $0 == f.mark.first }) else { fence!.lines.append(line); continue }
                close(f)
                fence = nil
                continue
            }
            if isBlank(line) { afterBlank = true; if hasStructure { open.last?.box.note.append("") }; continue }
            defer { afterBlank = false }
            let indent = line.prefix { $0 == " " }.count
            if !hasStructure { add(trimmed, at: .item(indent)); continue }
            if isFence(line) {
                let mark = String(trimmed.prefix { $0 == trimmed.first })
                fence = (mark, trimmed.dropFirst(mark.count).lowercased().hasPrefix("mermaid"), [])
                continue
            }
            if let h = match(heading, line) { add(h[1].isEmpty ? "Untitled" : h[1], at: .heading(h[0].count)); continue }
            if trimmed.range(of: #"^([-*_])( ?\1){2,}$"#, options: .regularExpression) != nil {
                while case .item? = open.last?.place { open.removeLast() }      // a divider ends the list
                continue
            }
            if let i = match(item, line) { add(i[1], at: .item(i[0].count)); continue }
            // "Pros:" above a list is what the list is about.
            if tidy(trimmed).hasSuffix(":"), let next = lines[(n + 1)...].first(where: { !isBlank($0) }), let below = match(item, next), below[0].count >= indent {
                add(String(tidy(trimmed).dropLast()), at: .item(indent - 1))
                continue
            }
            write(trimmed, indent, isNew: afterBlank)
        }
        if let f = fence { close(f) }

        func write(_ text: String, _ indent: Int, isNew: Bool) {
            // An unindented paragraph after a list is about the heading, not the last item.
            if isNew { while case .item(let at)? = open.last?.place, indent <= at { open.removeLast() } }
            if let owner = open.last?.box { owner.note.append(text) } else { top.append(Box(tidy(text))) }
        }
        func close(_ f: (mark: String, isChart: Bool, lines: [String])) {
            if f.isChart, let chart = MermaidMap.read(f.lines.joined(separator: "\n")) {
                if let owner = open.last?.box { owner.children += chart.map(Box.init) } else { top += chart.map(Box.init) }
                return
            }
            if open.isEmpty { add("Code", at: .item(0)) }
            open.last!.box.note += [f.mark] + f.lines + [f.mark]
        }
        return top.map { $0.node() }
    }

    /// One topic for each thing in a list such as "milk, eggs and rice; bread". Each line is split at
    /// its tabs, or else its semicolons, or else its commas.
    static func list(from text: String) -> [MindNode] {
        text.components(separatedBy: .newlines).flatMap { line -> [MindNode] in
            var rest = line.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespaces), box = ""
            if let mark = rest.range(of: #"^(?:[-*+•◦▪‣]|\d{1,9}[.)]|#{1,6})\s+"#, options: .regularExpression) { rest.removeSubrange(mark) }
            // A checkbox in front is for everything on the line.
            if let mark = rest.range(of: #"^\[[ xX]\]\s+"#, options: .regularExpression) { box = rest[mark].lowercased().hasPrefix("[x") ? "[x] " : "[ ] "; rest.removeSubrange(mark) }
            var parts = split(rest).map(tidy).filter { !$0.isEmpty }
            // "a, b, and c"
            if parts.count > 2, let word = parts.last!.range(of: #"^(?:and|or|&)\s+"#, options: [.regularExpression, .caseInsensitive]) { parts[parts.count - 1].removeSubrange(word) }
            return parts.map { MindNode(title: box + $0) }
        }
    }

    /// Cuts a line at its separators, but not inside brackets or quotes, or in a number such as 1,000.
    private static func split(_ line: String) -> [String] {
        let all = Array(line), pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}", "“": "”"]
        var isInside = [Bool](repeating: false, count: all.count)
        for (i, c) in all.enumerated() where !isInside[i] {
            // One without its other half, as in "5\" pipe", is an ordinary character.
            var end: Int?
            if c == "\"" { end = all[(i + 1)...].firstIndex(of: "\"") }
            else if let close = pairs[c] {
                var depth = 0
                end = all[i...].firstIndex { if $0 == c { depth += 1 } else if $0 == close { depth -= 1 }; return depth == 0 }
            }
            if let end { for j in i...end { isInside[j] = true } }
        }
        for marks in ["\t", ";；", ",，、"] {
            let cuts = all.indices.filter { i in
                guard marks.contains(all[i]), !isInside[i] else { return false }
                return !(all[i] == "," && i > 0 && i + 1 < all.count && all[i - 1].isNumber && all[i + 1].isNumber)
            }
            guard !cuts.isEmpty else { continue }
            return zip([-1] + cuts, cuts + [all.count]).map { String(all[($0 + 1)..<$1]) }
        }
        return [line]
    }

    /// A title on one line, without the double stars AI apps put around words. Underscores stay,
    /// because they're more often part of a name such as `__init__.py`.
    private static func tidy(_ title: String) -> String {
        title.replacingOccurrences(of: #"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Reads and writes maps as Mermaid charts.
enum MermaidMap {
    /// `nil` unless every line is understood, so nothing gets lost without a word.
    static func read(_ text: String) -> [MindNode]? {
        var lines = text.components(separatedBy: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("%%")
        }
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
        lines.removeFirst()
        if first == "mindmap" { return mindmap(lines) }
        if first.range(of: #"^(graph|flowchart)(\s+(TB|TD|BT|LR|RL))?;?$"#, options: .regularExpression) != nil { return flowchart(lines) }
        return nil
    }

    private static let shapes = [("(((", ")))"), ("((", "))"), ("([", "])"), ("[[", "]]"), ("[(", ")]"), ("{{", "}}"), ("))", "(("), ("[/", "/]"), ("[\\", "\\]"),
                                 ("[", "]"), ("(", ")"), ("{", "}"), (">", "]"), (")", "(")]

    /// The words in `id[words]`, in any of Mermaid's shapes.
    private static func label(_ text: String) -> (id: String, words: String?) {
        let id = String(text.prefix { $0.isLetter || $0.isNumber || "_-.".contains($0) })
        let rest = text.dropFirst(id.count)
        for (open, close) in shapes where rest.hasPrefix(open) && rest.hasSuffix(close) && rest.count > open.count + close.count {
            return (id, plain(String(rest.dropFirst(open.count).dropLast(close.count))))
        }
        return (rest.isEmpty ? id : text, nil)
    }

    private static func plain(_ words: String) -> String {
        var s = words.trimmingCharacters(in: .whitespaces)
        for mark in ["\"", "`"] where s.count > 1 && s.hasPrefix(mark) && s.hasSuffix(mark) { s = String(s.dropFirst().dropLast()) }
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: " ", options: .regularExpression)
        for (code, mark) in [("#quot;", "\""), ("#35;", "#"), ("#lt;", "<"), ("#gt;", ">"), ("#amp;", "&")] { s = s.replacingOccurrences(of: code, with: mark) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func mindmap(_ lines: [String]) -> [MindNode]? {
        var forest = MindNode(title: ""), open: [(indent: Int, path: [Int])] = []
        for line in lines {
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(":::") || t.hasPrefix("::icon") { continue }
            if let style = t.range(of: #":::[\w -]+$"#, options: .regularExpression) { t = String(t[..<style.lowerBound]).trimmingCharacters(in: .whitespaces) }
            let indent = line.replacingOccurrences(of: "\t", with: "    ").prefix { $0 == " " }.count
            while let last = open.last, last.indent >= indent { open.removeLast() }
            let parent = open.last?.path ?? [], found = label(t)
            let words = found.words ?? t
            guard !words.isEmpty else { return nil }
            forest[path: parent].children.append(MindNode(title: words))
            open.append((indent, parent + [forest[path: parent].children.count - 1]))
        }
        return forest.children.isEmpty ? nil : forest.children
    }

    private static let arrow = try! NSRegularExpression(
        pattern: #"\s*(?:--\s+([^-|>][^|>]*?)\s+-->|==\s+([^=|>][^|>]*?)\s+==>|-\.\s*([^.|>]+?)\s*\.->|(?:<?-{2,}[>xo]?|<?={2,}>?|<?-\.+->?|~{3,})(?:\|([^|]*)\|)?)\s*"#)

    /// The first arrow into a box makes it a topic under the box the arrow comes from. Any
    /// other arrow becomes a line between topics.
    private static func flowchart(_ lines: [String]) -> [MindNode]? {
        var order: [String] = [], words: [String: String] = [:], arrows: [(from: String, to: String, label: String)] = []
        func box(_ text: String) -> String? {
            var t = text.trimmingCharacters(in: .whitespaces)
            if let style = t.range(of: #":::[\w-]+$"#, options: .regularExpression) { t = String(t[..<style.lowerBound]) }
            let found = label(t)
            guard !found.id.isEmpty, found.id.allSatisfy({ $0.isLetter || $0.isNumber || "_-.".contains($0) }) else { return nil }
            if words[found.id] == nil { order.append(found.id); words[found.id] = found.id }
            if let w = found.words, !w.isEmpty { words[found.id] = w }
            return found.id
        }
        for raw in lines {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasSuffix(";") { line.removeLast() }
            if line == "end" || line.range(of: #"^(classDef|class|style|linkStyle|click|direction|subgraph)\s"#, options: .regularExpression) != nil { continue }
            // Words in a box can look like an arrow, so they're hidden while looking for arrows.
            var masked = line
            for m in (try! NSRegularExpression(pattern: #""[^"]*"|\[[^\]]*\]|\([^)]*\)|\{[^}]*\}"#)).matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                masked = (masked as NSString).replacingCharacters(in: m.range, with: String(repeating: "_", count: m.range.length))
            }
            let ns = line as NSString
            var from: [String]?, at = 0, label = ""
            func take(_ range: NSRange) -> [String]? {
                // "A & B" names several boxes. An ampersand in a box's words is masked.
                var parts: [String] = [], start = range.location
                let cover = masked as NSString
                while true {
                    let amp = cover.range(of: " & ", range: NSRange(location: start, length: NSMaxRange(range) - start))
                    let end = amp.location == NSNotFound ? NSMaxRange(range) : amp.location
                    parts.append(ns.substring(with: NSRange(location: start, length: end - start)))
                    if amp.location == NSNotFound { break }
                    start = NSMaxRange(amp)
                }
                let ids = parts.compactMap(box)
                return ids.count == parts.count ? ids : nil
            }
            for m in arrow.matches(in: masked, range: NSRange(location: 0, length: ns.length)) where m.range.length > 0 {
                guard let ids = take(NSRange(location: at, length: m.range.location - at)) else { return nil }
                from?.forEach { a in ids.forEach { arrows.append((a, $0, label)) } }
                from = ids
                label = (1...4).lazy.map { m.range(at: $0) }.first { $0.location != NSNotFound }.map { plain(ns.substring(with: $0)) } ?? ""
                at = NSMaxRange(m.range)
            }
            guard let ids = take(NSRange(location: at, length: ns.length - at)) else { return nil }
            from?.forEach { a in ids.forEach { arrows.append((a, $0, label)) } }
        }
        guard !order.isEmpty else { return nil }

        var used: Set<Int> = [], placed: Set<String> = [], ids: [String: UUID] = [:]
        func build(_ id: String, _ label: String) -> MindNode {
            placed.insert(id)
            var node = MindNode(title: (label.isEmpty ? "" : label + ": ") + words[id]!)
            ids[id] = node.id
            for (i, a) in arrows.enumerated() where a.from == id && !placed.contains(a.to) {
                used.insert(i)
                node.children.append(build(a.to, a.label))
            }
            return node
        }
        let targets = Set(arrows.filter { $0.from != $0.to }.map(\.to))
        var forest = MindNode(title: "x")
        for id in order.filter({ !targets.contains($0) }) + order where !placed.contains(id) { forest.children.append(build(id, "")) }
        for (i, a) in arrows.enumerated() where !used.contains(i) && a.from != a.to {
            if let from = ids[a.from], let to = ids[a.to] { forest.connect(from, to: to, label: a.label) }
        }
        return forest.children
    }

    static func write(_ root: MindNode) -> String {
        var lines = ["mindmap"], count = 0
        func add(_ n: MindNode, _ depth: Int) {
            count += 1
            let box = n.isDone.map { $0 ? "☑ " : "☐ " } ?? ""
            let words = (box + n.shown + n.dueSuffix).replacingOccurrences(of: "#", with: "#35;").replacingOccurrences(of: "\"", with: "#quot;")
                .replacingOccurrences(of: "<", with: "#lt;").replacingOccurrences(of: ">", with: "#gt;")
            lines.append(String(repeating: "  ", count: depth) + (depth == 1 ? "root((\"\(words)\"))" : "t\(count)[\"\(words)\"]"))
            n.children.forEach { add($0, depth + 1) }
        }
        add(root, 1)
        return lines.joined(separator: "\n") + "\n"
    }
}
