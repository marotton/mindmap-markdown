import AppKit

/// The parts of a theme that affect size and shape, by depth: 0 = center, 1 = main branch,
/// 2 and deeper = topic.
struct NodeStyle: Equatable {
    let file: ThemeFile
    private let fonts: [NSFont]

    init(_ file: ThemeFile) {
        self.file = file
        fonts = [file.type.root, file.type.branch, file.type.topic].map(Self.font)
    }

    static let maxTextWidth: CGFloat = 240
    static let checkbox: CGFloat = 14
    static let gap: CGFloat = 8
    /// Between the calendar icon and the day.
    static let dueGap: CGFloat = 4

    /// Small type for "2/5" on a branch with tasks.
    var progressFont: NSFont { .monospacedDigitSystemFont(ofSize: max(10, file.type.topic.size - 2), weight: .semibold) }

    func font(_ depth: Int) -> NSFont { fonts[min(depth, 2)] }

    func padding(_ depth: Int) -> CGSize {
        switch depth {
        case 0: return file.fillsRoot ? CGSize(width: 28, height: 16) : CGSize(width: 12, height: 6)
        case 1: return !file.fillsRoot && !file.fillsBranches ? CGSize(width: 8, height: 5) : CGSize(width: 16, height: 9)
        default: return file.topicStyle == .underline ? CGSize(width: 6, height: 5) : CGSize(width: 8, height: 5)
        }
    }
    func isUnderlined(_ depth: Int) -> Bool {
        switch depth {
        case 0: return file.rootStyle == .underline
        case 1: return file.branchStyle == .underline
        default: return file.topicStyle == .underline
        }
    }
    /// Line width where a line *ends* at a node of this depth.
    func thickness(_ depth: Int) -> CGFloat {
        depth <= 1 ? file.lines.branch : depth == 2 ? file.lines.topic : file.lines.deep
    }
    func corner(_ depth: Int, height: CGFloat) -> CGFloat {
        let c = depth == 0 ? file.corners.root : depth == 1 ? file.corners.branch : file.corners.topic
        return min(c, height / 2)
    }

    private static func font(_ face: ThemeFile.Face) -> NSFont {
        let weight: NSFont.Weight
        switch face.weight {
        case .regular: weight = .regular
        case .medium: weight = .medium
        case .semibold: weight = .semibold
        case .bold: weight = .bold
        }
        switch face.family {
        case "system": return .systemFont(ofSize: face.size, weight: weight)
        case "monospaced": return .monospacedSystemFont(ofSize: face.size, weight: weight)
        default:
            let d = NSFontDescriptor(fontAttributes: [.family: face.family, .traits: [NSFontDescriptor.TraitKey.weight: weight]])
            guard let font = NSFont(descriptor: d, size: face.size), font.familyName == face.family
            else { return .systemFont(ofSize: face.size, weight: weight) }
            return font
        }
    }
}

struct LaidOutNode: Identifiable {
    let id: UUID
    let label: String          // as shown, with links as plain words
    let links: [MapLink]
    let isDone: Bool?          // nil = not a task
    let due: String?           // "Today" or "Dec 31"
    let isOverdue: Bool
    let progress: String?      // "2/5" when there are tasks below
    let note: String
    let depth: Int
    let side: CGFloat          // +1 right, -1 left, 0 root
    var frame: CGRect
    var textSize: CGSize
    let branch: Int
    let parent: UUID?
    let childCount: Int
    let hiddenCount: Int       // descendants hidden by folding
    let underlined: Bool
    /// On the board, topics are as wide as their card, with the words at the left.
    var fills = false

    /// Point where edges attach: vertical centre for pills, the underline for plain topics.
    var anchorY: CGFloat { underlined ? frame.maxY : frame.midY }
    var farX: CGFloat { side < 0 ? frame.minX : frame.maxX }
    var nearX: CGFloat { side < 0 ? frame.maxX : frame.minX }
}

struct MindLayout {
    private(set) var nodes: [LaidOutNode] = []
    private(set) var size: CGSize = .zero
    /// Lines between topics. Inside a folded branch, they lead to the topic that hides it.
    private(set) var lines: [Line] = []
    struct Line: Equatable { let from, to: UUID; let label: String }
    /// On the board: the main branches, and the topics right under them with all that's theirs.
    struct Area: Equatable { let id: UUID; var frame: CGRect }
    private(set) var columns: [Area] = [], cards: [Area] = []
    let style: LayoutStyle
    let maxTextWidth: CGFloat
    private var index: [UUID: Int] = [:]

    subscript(id: UUID?) -> LaidOutNode? { id.flatMap { index[$0] }.map { nodes[$0] } }

    static let padding: CGFloat = 140
    static let indent: CGFloat = 28
    static let columnWidth: CGFloat = 264
    private static func shift(_ depth: Int) -> CGFloat { CGFloat(min(max(depth - 2, 0), 4)) * 14 }
    /// How wide a topic is on the board: a heading, or a row on a card.
    private static func rowWidth(_ depth: Int) -> CGFloat { columnWidth - 20 - (depth > 1 ? 12 + shift(depth) : 0) }

    /// Where something dropped on the board goes: which topic it goes under, and what it goes
    /// in front of. `nil` when that's outside the columns.
    func slot(at p: CGPoint, for topic: UUID, in map: MindNode) -> (parent: UUID, before: UUID?)? {
        guard let root = nodes.first?.id else { return nil }
        let area = columns.reduce(CGRect.null) { $0.union($1.frame) }.insetBy(dx: -60, dy: -60)
        guard area.contains(p) else { return nil }
        if map.parentID(of: topic) == root {
            // A column goes between columns.
            let others = columns.filter { $0.id != topic }
            guard !others.isEmpty else { return nil }
            return (root, others.first { p.x < $0.frame.midX }?.id)
        }
        guard let column = columns.min(by: { abs($0.frame.midX - p.x) < abs($1.frame.midX - p.x) }), abs(column.frame.midX - p.x) < Self.columnWidth / 2 + 12 else { return nil }
        let mine = Set(map.find(column.id)?.children.map(\.id) ?? [])
        return (column.id, cards.first { mine.contains($0.id) && $0.id != topic && p.y < $0.frame.midY }?.id)
    }

    enum Direction { case up, down, left, right }

    /// Where an arrow key goes in the top-down and outline views, which are read like a list.
    func neighbor(of id: UUID, _ direction: Direction) -> UUID? {
        guard let i = index[id] else { return nil }
        let cur = nodes[i]
        if style == .board, cur.depth > 0, direction == .left || direction == .right {
            // To the topic at about the same height in the next column.
            guard let c = columns.firstIndex(where: { $0.frame.minX <= cur.frame.midX && cur.frame.midX <= $0.frame.maxX }) else { return nil }
            let next = direction == .left ? c - 1 : c + 1
            guard columns.indices.contains(next) else { return nil }
            let box = columns[next].frame, isHeader = cur.depth == 1
            return nodes.filter { $0.depth > 0 && box.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) && ($0.depth == 1) == isHeader }
                .min { abs($0.frame.midY - cur.frame.midY) < abs($1.frame.midY - cur.frame.midY) }?.id ?? columns[next].id
        }
        switch direction {
        case .down where (style == .topDown || style == .board) && cur.depth > 0, .up where (style == .topDown || style == .board) && cur.depth > 0:
            let j = direction == .down ? i + 1 : i - 1
            guard nodes.indices.contains(j) else { return nil }
            if direction == .up && cur.depth == 1 { return cur.parent }
            return nodes[j].branch == cur.branch ? nodes[j].id : nil
        case .down: return nodes.indices.contains(i + 1) ? nodes[i + 1].id : nil
        case .up: return i > 0 ? nodes[i - 1].id : nil
        case .left, .right:
            if style == .topDown && cur.depth == 1 {
                let columns = nodes.filter { $0.depth == 1 }
                guard let c = columns.firstIndex(where: { $0.id == id }) else { return nil }
                let next = direction == .left ? c - 1 : c + 1
                return columns.indices.contains(next) ? columns[next].id : nil
            }
            return direction == .left ? cur.parent : nodes.first { $0.parent == id }?.id
        }
    }

    /// `counting` is the whole map, when `root` leaves out some topics. Progress such as 1/2
    /// then still counts all tasks.
    /// `beside` is for the outline next to the map: its lines fit the width, with less space around.
    init(root: MindNode, style: LayoutStyle, look: NodeStyle, counting whole: MindNode? = nil, beside width: CGFloat? = nil) {
        self.style = style
        let today = DueDate.today
        var tasks: [UUID: (done: Int, total: Int)] = [:]
        // The center is the map's name, so it has no date.
        func due(_ n: MindNode, _ depth: Int) -> String? { depth == 0 ? nil : n.due?.label(today: today) }
        func count(_ n: MindNode) { tasks[n.id] = n.progress; n.children.forEach(count) }
        if let whole { count(whole) }
        let maxTextWidth = style == .outline ? width.map { min(max($0 - 150, 150), 520) } ?? 520 : style == .board ? Self.columnWidth - 96 : NodeStyle.maxTextWidth
        self.maxTextWidth = maxTextWidth
        var heights: [UUID: CGFloat] = [:]
        var sizes: [UUID: (box: CGSize, text: CGSize)] = [:]

        func measure(_ n: MindNode, _ depth: Int) -> (box: CGSize, text: CGSize) {
            if let s = sizes[n.id] { return s }
            let p = look.padding(depth)
            let extras = (n.isDone == nil ? 0 : NodeStyle.checkbox + NodeStyle.gap)
                + (n.links.isEmpty ? 0 : NodeStyle.checkbox + NodeStyle.gap)
                + (n.note.isEmpty ? 0 : NodeStyle.checkbox + NodeStyle.gap)
                + (due(n, depth).map { NodeStyle.checkbox + NodeStyle.dueGap + TextMeasure.size($0, font: look.progressFont).width + NodeStyle.gap } ?? 0)
                + (progress(n, depth).map { TextMeasure.size($0, font: look.progressFont).width + NodeStyle.gap } ?? 0)
            // On the board, words get what's left of the card after the indent and the icons.
            let room = style == .board && depth > 0 ? max(48, Self.rowWidth(depth) - p.width * 2 - extras - 3) : maxTextWidth
            let t = TextMeasure.size(n.shown, font: look.font(depth), maxWidth: room)
            let box = CGSize(width: max(t.width + extras + p.width * 2, depth == 0 && look.file.fillsRoot ? 120 : 44),
                             height: t.height + p.height * 2)
            sizes[n.id] = (box, t)
            return (box, t)
        }
        func progress(_ n: MindNode, _ depth: Int) -> String? {
            let p = tasks[n.id] ?? n.progress
            return depth > 0 && p.total > 0 ? "\(p.done)/\(p.total)" : nil
        }
        func vGap(_ childDepth: Int) -> CGFloat { childDepth == 1 ? 26 : childDepth == 2 ? 10 : 6 }
        func hGap(_ parentDepth: Int) -> CGFloat { parentDepth == 0 ? 70 : parentDepth == 1 ? 44 : 32 }
        func visibleChildren(_ n: MindNode) -> [MindNode] { n.collapsed ? [] : n.children }

        @discardableResult
        func subtreeHeight(_ n: MindNode, _ depth: Int) -> CGFloat {
            if let h = heights[n.id] { return h }
            let kids = visibleChildren(n)
            let own = measure(n, depth).box.height
            let sum = kids.map { subtreeHeight($0, depth + 1) }.reduce(0, +)
                + vGap(depth + 1) * CGFloat(max(0, kids.count - 1))
            let h = max(own, sum)
            heights[n.id] = h
            return h
        }

        var out: [LaidOutNode] = []
        func add(_ n: MindNode, depth: Int, side: CGFloat, x: CGFloat, y: CGFloat, branch: Int, parent: UUID?) {
            let m = measure(n, depth)
            out.append(LaidOutNode(id: n.id, label: n.shown, links: n.links, isDone: n.isDone, due: due(n, depth),
                                   isOverdue: n.isDone == false && n.due.map { $0 < today } ?? false, progress: progress(n, depth), note: n.note,
                                   depth: depth, side: side,
                                   frame: CGRect(origin: CGPoint(x: x, y: y), size: m.box),
                                   textSize: m.text, branch: branch, parent: parent,
                                   childCount: n.children.count,
                                   hiddenCount: n.collapsed ? n.descendantCount : 0,
                                   underlined: !style.isColumns && look.isUnderlined(depth)))
        }
        func place(_ n: MindNode, depth: Int, side: CGFloat, nearX: CGFloat, top: CGFloat,
                   branch: Int, parent: UUID) {
            let m = measure(n, depth)
            let centerY = top + subtreeHeight(n, depth) / 2
            let x = side > 0 ? nearX : nearX - m.box.width
            add(n, depth: depth, side: side, x: x, y: centerY - m.box.height / 2, branch: branch, parent: parent)
            let kids = visibleChildren(n)
            placeGroup(kids, depth: depth + 1, side: side,
                       nearX: nearX + side * (m.box.width + hGap(depth)),
                       centerY: centerY, branch: { _ in branch }, parent: n.id)
        }
        func placeGroup(_ kids: [MindNode], depth: Int, side: CGFloat, nearX: CGFloat,
                        centerY: CGFloat, branch: (MindNode) -> Int, parent: UUID) {
            let total = kids.map { subtreeHeight($0, depth) }.reduce(0, +)
                + vGap(depth) * CGFloat(max(0, kids.count - 1))
            var y = centerY - total / 2
            for k in kids {
                place(k, depth: depth, side: side, nearX: nearX, top: y, branch: branch(k), parent: parent)
                y += subtreeHeight(k, depth) + vGap(depth)
            }
        }

        // Root at the origin.
        let rm = measure(root, 0)
        add(root, depth: 0, side: 0, x: -rm.box.width / 2, y: -rm.box.height / 2, branch: -1, parent: nil)

        /// Lists a topic and everything under it, one per row. Returns the bottom right corner.
        func list(_ n: MindNode, depth: Int, x: CGFloat, y: CGFloat, branch: Int, parent: UUID) -> CGPoint {
            let box = measure(n, depth).box
            add(n, depth: depth, side: 1, x: x, y: y, branch: branch, parent: parent)
            var end = CGPoint(x: x + box.width, y: y + box.height)
            for child in visibleChildren(n) {
                let e = list(child, depth: depth + 1, x: x + Self.indent, y: end.y + 7, branch: branch, parent: n.id)
                end = CGPoint(x: max(end.x, e.x), y: e.y)
            }
            return end
        }

        // Split first-level branches: fill the right side until it carries half the weight.
        let kids = visibleChildren(root)
        let weights = kids.map { subtreeHeight($0, 1) }
        let totalWeight = weights.reduce(0, +)
        var right: [MindNode] = [], left: [MindNode] = [], acc: CGFloat = 0
        for (k, w) in zip(kids, weights) {
            if style == .right || acc < totalWeight / 2 { right.append(k); acc += w } else { left.append(k) }
        }
        let branchIndex = Dictionary(uniqueKeysWithValues: root.children.enumerated().map { ($1.id, $0) })
        let gap = hGap(0)
        if style == .outline {
            var y = rm.box.height / 2 + 16
            for k in kids {
                y = list(k, depth: 1, x: -rm.box.width / 2 + Self.indent, y: y,
                         branch: branchIndex[k.id] ?? 0, parent: root.id).y + 16
            }
        } else if style == .board {
            let inner: CGFloat = 10, top = rm.box.height / 2 + 30
            var x: CGFloat = 0
            for k in kids {
                let head = measure(k, 1).box, branch = branchIndex[k.id] ?? 0
                add(k, depth: 1, side: 1, x: x + inner, y: top + inner, branch: branch, parent: root.id)
                out[out.count - 1].frame.size.width = Self.rowWidth(1)
                var y = top + inner + head.height + 12
                for card in visibleChildren(k) {
                    let start = y
                    y += 6
                    func row(_ n: MindNode, _ depth: Int, _ parent: UUID) {
                        let shift = Self.shift(depth)
                        add(n, depth: depth, side: 1, x: x + inner + 6 + shift, y: y, branch: branch, parent: parent)
                        out[out.count - 1].frame.size.width = Self.rowWidth(depth)
                        out[out.count - 1].fills = true
                        y += measure(n, depth).box.height + 2
                        visibleChildren(n).forEach { row($0, depth + 1, n.id) }
                    }
                    row(card, 2, k.id)
                    y += 4
                    cards.append(Area(id: card.id, frame: CGRect(x: x + inner, y: start, width: Self.columnWidth - inner * 2, height: y - start)))
                    y += 9
                }
                columns.append(Area(id: k.id, frame: CGRect(x: x, y: top, width: Self.columnWidth, height: max(y - top + 4, 130))))
                x += Self.columnWidth + 16
            }
            // Columns are all as tall as the tallest, so there's always room to drop something.
            let tallest = columns.map(\.frame.height).max() ?? 0
            for i in columns.indices { columns[i].frame.size.height = tallest }
            if !kids.isEmpty { out[0].frame.origin.x = (x - 16 - rm.box.width) / 2 }
        } else if style == .topDown {
            var x: CGFloat = 0
            for k in kids {
                x = list(k, depth: 1, x: x, y: rm.box.height / 2 + 56,
                         branch: branchIndex[k.id] ?? 0, parent: root.id).x + 40
            }
            if !kids.isEmpty { out[0].frame.origin.x = (x - 40 - rm.box.width) / 2 }
        } else {
        placeGroup(right, depth: 1, side: 1, nearX: rm.box.width / 2 + gap, centerY: 0,
                   branch: { branchIndex[$0.id] ?? 0 }, parent: root.id)
        // Left side runs bottom-to-top so reading order goes clockwise around the root.
        placeGroup(left.reversed(), depth: 1, side: -1, nearX: -rm.box.width / 2 - gap, centerY: 0,
                   branch: { branchIndex[$0.id] ?? 0 }, parent: root.id)
        }

        // Shift everything into positive canvas coordinates.
        let bounds = columns.reduce(out.reduce(CGRect.null) { $0.union($1.frame) }) { $0.union($1.frame) }
        let before: CGFloat = width == nil ? Self.padding : 28, after: CGFloat = width == nil ? Self.padding : 72, above: CGFloat = width == nil ? Self.padding : 72
        let dx = before - bounds.minX, dy = above - bounds.minY
        for i in out.indices { out[i].frame = out[i].frame.offsetBy(dx: dx, dy: dy) }
        for i in columns.indices { columns[i].frame = columns[i].frame.offsetBy(dx: dx, dy: dy) }
        for i in cards.indices { cards[i].frame = cards[i].frame.offsetBy(dx: dx, dy: dy) }
        nodes = out
        size = CGSize(width: bounds.width + before + after, height: bounds.height + above * 2)
        index = Dictionary(uniqueKeysWithValues: out.enumerated().map { ($1.id, $0) })

        let ids = root.blockIDs
        guard !ids.isEmpty else { return }
        var visible: [UUID: UUID] = [:], found: [(UUID, Connection)] = []
        func visit(_ n: MindNode, _ hiddenBy: UUID?) {
            visible[n.id] = hiddenBy ?? n.id
            found += n.connections.map { (n.id, $0) }
            n.children.forEach { visit($0, hiddenBy ?? (n.collapsed ? n.id : nil)) }
        }
        visit(root, nil)
        for (from, c) in found {
            guard let to = ids[c.target], let a = visible[from], let b = visible[to], a != b else { continue }
            lines.append(Line(from: a, to: b, label: c.label))
        }
    }
}

enum TextMeasure {
    nonisolated(unsafe) private static var cache: [String: CGSize] = [:]

    static func size(_ text: String, font: NSFont, maxWidth: CGFloat = NodeStyle.maxTextWidth) -> CGSize {
        let key = "\(font.fontName)|\(font.pointSize)|\(maxWidth)|\(text)"
        if let s = cache[key] { return s }
        let sample = text.isEmpty ? " " : text
        let r = (sample as NSString).boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        // A couple of points of slack so SwiftUI's Text never wraps earlier than AppKit predicted.
        // SwiftUI can make a line up to a point taller than AppKit does. Once text wraps, it needs that room or its last line is cut off.
        let single = ("X" as NSString).size(withAttributes: [.font: font]).height
        let lines = (r.height / max(single, 1)).rounded()
        let tallest = lines > 1 ? lines * (font.ascender.rounded(.toNearestOrEven) + ceil(-font.descender)) : 0
        let s = CGSize(width: ceil(text.isEmpty ? 30 : r.width) + 3, height: ceil(max(r.height, tallest)))
        if cache.count > 5000 { cache.removeAll() }
        cache[key] = s
        return s
    }
}
