import SwiftUI

/// Callbacks the canvas forwards to the editor. `nil` actions = static render (PNG export).
struct MapActions {
    var select: (UUID) -> Void
    var edit: (UUID) -> Void
    var toggleFold: (UUID) -> Void
    var toggleDone: (UUID) -> Void
    var openNote: (UUID) -> Void
    var openLink: (MapLink) -> Void
    var menu: (UUID, TopicMenu.Choice) -> Void
    var dragChanged: (UUID, CGSize, CGPoint) -> Void
    var dragEnded: (UUID, CGPoint) -> Void
}

struct DragState: Equatable { var id: UUID; var offset: CGSize }

/// Draws edges (one Canvas pass) and topics (SwiftUI views) at laid-out positions.
struct MapCanvas: View {
    let layout: MindLayout
    let theme: Theme
    var selection: UUID? = nil
    /// More topics that are selected together with `selection`.
    var alsoSelected: Set<UUID> = []
    var editing: UUID? = nil
    var dropTarget: UUID? = nil
    /// On the board, the line that shows where a card would land.
    var slot: CGRect? = nil
    var drag: DragState? = nil
    var actions: MapActions? = nil
    /// Topics to show at full strength while focusing or filtering. `nil` = all of them.
    var bright: Set<UUID>? = nil
    /// Colors from saved filters.
    var tints: [UUID: Color] = [:]
    /// Topics an AI app changed, or suggests changing.
    var marks: [UUID: Review.Mark] = [:]

    private func opacity(_ id: UUID) -> Double { bright?.contains(id) == false ? 0.15 : 1 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in drawEdges(ctx) }
                .frame(width: layout.size.width, height: layout.size.height)
                .allowsHitTesting(false)

            Canvas { ctx, _ in drawLines(ctx) }
                .frame(width: layout.size.width, height: layout.size.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            ForEach(layout.nodes) { node in
                NodeView(node: node, theme: theme,
                         selected: (node.id == selection || alsoSelected.contains(node.id)) && editing == nil,
                         isDropTarget: node.id == dropTarget, tint: tints[node.id], mark: marks[node.id],
                         hideText: node.id == editing,
                         toggleDone: actions.map { a in { a.toggleDone(node.id) } },
                         openNote: actions.map { a in { a.openNote(node.id) } }, openLink: actions?.openLink,
                         askDue: actions.map { a in { a.menu(node.id, .askDue) } })
                    .frame(width: node.frame.width, height: node.frame.height)
                    .modifier(NodeInteraction(node: node, actions: actions))
                    .offset(drag?.id == node.id ? drag!.offset : .zero)
                    .opacity(drag?.id == node.id ? 0.75 : opacity(node.id))
                    .zIndex(drag?.id == node.id ? 10 : 0)
                    .position(x: node.frame.midX, y: node.frame.midY)
            }

            ForEach(layout.nodes.filter(showsDot)) { node in
                FoldDot(color: theme.lineColor(node.branch), fill: theme.background[0])
                    .onTapGesture { actions?.toggleFold(node.id) }
                    .allowsHitTesting(actions != nil)
                    .opacity(opacity(node.id))
                    .position(x: node.farX + node.side * (node.underlined ? 0 : 4), y: node.anchorY)
            }

            ForEach(layout.nodes.filter(showsBadge)) { node in
                FoldBadge(node: node, color: node.depth == 0 ? theme.accent : theme.branch(node.branch),
                          textColor: node.depth == 0 ? theme.rootText : theme.branchText)
                    .onTapGesture { actions?.toggleFold(node.id) }
                    .opacity(opacity(node.id))
                    .position(x: node.side < 0 ? node.frame.minX - 13 : node.frame.maxX + 13,
                              y: node.anchorY)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    private func showsBadge(_ n: LaidOutNode) -> Bool {
        n.hiddenCount > 0 || (actions != nil && n.id == selection && n.childCount > 0 && editing == nil)
    }

    /// The badge takes the dot's place on a folded or selected topic.
    private func showsDot(_ n: LaidOutNode) -> Bool {
        theme.look.file.foldDots == true && !layout.style.isColumns && n.depth > 0 && n.childCount > 0 && !showsBadge(n)
    }

    /// Dashed arrows between topics that belong together but sit on different branches.
    private func drawLines(_ ctx: GraphicsContext) {
        for line in layout.lines {
            guard let from = layout[line.from], let a = layout[line.from]?.frame, let b = layout[line.to]?.frame else { continue }
            let color = theme.muted.opacity(min(opacity(line.from), opacity(line.to)))
            let middle = CGPoint(x: (a.midX + b.midX) / 2, y: (a.midY + b.midY) / 2)
            let dx = b.midX - a.midX, dy = b.midY - a.midY, length = max(hypot(dx, dy), 1)
            // Bow to one side, so the line doesn't lie on top of the branches.
            let bow = min(90, length * 0.22)
            var control = CGPoint(x: middle.x - dy / length * bow, y: middle.y + dx / length * bow)
            var start = Self.edge(of: a.insetBy(dx: -5, dy: -4), toward: control), end = Self.edge(of: b.insetBy(dx: -6, dy: -5), toward: control)
            // Between neighbors there's no room for a line, so it loops around the outer side.
            if abs(dy) < 100, a.minX < b.maxX, b.minX < a.maxX {
                let out: CGFloat = from.side < 0 ? -1 : 1
                start = CGPoint(x: (out < 0 ? a.minX : a.maxX) + out * 8, y: a.midY)
                end = CGPoint(x: (out < 0 ? b.minX : b.maxX) + out * 9, y: b.midY)
                control = CGPoint(x: (out < 0 ? min(a.minX, b.minX) : max(a.maxX, b.maxX)) + out * 64, y: (a.midY + b.midY) / 2)
            }
            ctx.stroke(Path { $0.move(to: start); $0.addQuadCurve(to: end, control: control) },
                       with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [5, 5]))
            let angle = atan2(end.y - control.y, end.x - control.x)
            ctx.stroke(Path { p in
                p.move(to: CGPoint(x: end.x - 9 * cos(angle - 0.45), y: end.y - 9 * sin(angle - 0.45)))
                p.addLine(to: end)
                p.addLine(to: CGPoint(x: end.x - 9 * cos(angle + 0.45), y: end.y - 9 * sin(angle + 0.45)))
            }, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            guard !line.label.isEmpty else { continue }
            let text = ctx.resolve(Text(line.label).font(Font(theme.look.progressFont as CTFont)).foregroundColor(color))
            let size = text.measure(in: CGSize(width: 180, height: 60))
            let at = CGPoint(x: start.x / 4 + control.x / 2 + end.x / 4, y: start.y / 4 + control.y / 2 + end.y / 4)
            let box = CGRect(x: at.x - size.width / 2 - 5, y: at.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
            ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(theme.background[0]))
            ctx.draw(text, in: box.insetBy(dx: 5, dy: 2))
        }
    }

    /// Where a line from the middle of a box toward a point leaves the box.
    static func edge(of box: CGRect, toward p: CGPoint) -> CGPoint {
        let dx = p.x - box.midX, dy = p.y - box.midY
        guard dx != 0 || dy != 0 else { return CGPoint(x: box.midX, y: box.midY) }
        let t = min(dx == 0 ? .infinity : box.width / 2 / abs(dx), dy == 0 ? .infinity : box.height / 2 / abs(dy), 1)
        return CGPoint(x: box.midX + dx * t, y: box.midY + dy * t)
    }

    /// Top-down and outline: a vertical line under each parent with a turn to each child.
    private func drawListEdges(_ ctx: GraphicsContext) {
        let look = theme.look
        func stroke(_ points: [CGPoint], _ color: Color, _ width: CGFloat) {
            ctx.stroke(Path { $0.addLines(points) }, with: .color(color), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        }
        guard let root = layout.nodes.first else { return }
        let columns = layout.nodes.filter { $0.depth == 1 }
        if layout.style == .topDown, let first = columns.first, let last = columns.last {
            let bar = root.frame.maxY + 28
            stroke([CGPoint(x: root.frame.midX, y: root.frame.midY), CGPoint(x: root.frame.midX, y: bar)], theme.trunk, 2)
            stroke([CGPoint(x: min(first.frame.midX, root.frame.midX), y: bar),
                    CGPoint(x: max(last.frame.midX, root.frame.midX), y: bar)], theme.trunk, 2)
        }
        // Later siblings first, so a faded line never covers a bright one on the shared stretch.
        for node in layout.nodes.sorted(by: { opacity($0.id) < opacity($1.id) }) {
            guard let parent = layout[node.parent] else { continue }
            let color = theme.lineColor(node.branch).opacity(opacity(node.id)), width = look.thickness(node.depth)
            if layout.style == .topDown && node.depth == 1 {
                stroke([CGPoint(x: node.frame.midX, y: root.frame.maxY + 28), CGPoint(x: node.frame.midX, y: node.frame.midY)], color, width)
            } else {
                let x = parent.frame.minX + 12
                stroke([CGPoint(x: x, y: parent.frame.maxY), CGPoint(x: x, y: node.frame.midY),
                        CGPoint(x: node.frame.minX, y: node.frame.midY)], node.depth == 1 ? theme.trunk.opacity(opacity(node.id)) : color,
                       node.depth == 1 ? look.thickness(2) : width)
            }
        }
    }

    private func drawBoard(_ ctx: GraphicsContext) {
        for column in layout.columns {
            ctx.fill(Path(roundedRect: column.frame, cornerRadius: 12), with: .color(theme.line.opacity((theme.isDark ? 0.5 : 0.35) * opacity(column.id))))
        }
        for card in layout.cards {
            let shape = Path(roundedRect: card.frame, cornerRadius: 8), o = opacity(card.id)
            ctx.fill(shape, with: .color(theme.background[0].opacity(o)))
            ctx.stroke(shape, with: .color(theme.line.opacity(o)), lineWidth: 1)
        }
        // Where a dragged card would go.
        if let slot { ctx.fill(Path(roundedRect: slot, cornerRadius: 2), with: .color(theme.accent)) }
    }

    private func drawEdges(_ ctx: GraphicsContext) {
        if layout.style == .board { drawBoard(ctx); return }
        if layout.style.isColumns { drawListEdges(ctx); return }
        if let root = layout.nodes.first, root.underlined {
            underline(root, theme.text.opacity(opacity(root.id)), theme.look.file.lines.root)
        }
        for node in layout.nodes {
            guard let parent = layout[node.parent] else { continue }
            let color = theme.lineColor(node.branch).opacity(opacity(node.id))
            let start: CGPoint, w0: CGFloat
            if parent.depth == 0 && !theme.look.file.fillsRoot {
                // Nothing hides a line behind the words, so it starts beside them.
                start = CGPoint(x: node.side < 0 ? parent.frame.minX : parent.frame.maxX, y: parent.anchorY)
                w0 = theme.look.file.lines.root
            } else if parent.depth == 0 {
                // Branches grow out from inside the root pill; the root is drawn on top.
                start = CGPoint(x: parent.frame.midX + node.side * parent.frame.width * 0.25, y: parent.frame.midY)
                w0 = theme.look.file.lines.root
            } else {
                start = CGPoint(x: parent.farX, y: parent.anchorY)
                w0 = theme.look.thickness(parent.depth)
            }
            let w1 = theme.look.thickness(node.depth)
            let end = CGPoint(x: node.nearX, y: node.anchorY)
            switch theme.look.file.lines.shape {
            case .curve:
                ctx.fill(Self.taperedCurve(from: start, to: end, w0: w0, w1: w1), with: .color(color))
            case .even:
                let middle = (start.x + end.x) / 2
                ctx.stroke(Path { p in
                    p.move(to: start)
                    p.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
                }, with: .color(color), style: StrokeStyle(lineWidth: w1, lineCap: .round))
            case .elbow:
                // Turn at a fixed distance from the child, so siblings share one vertical line.
                let turn = end.x - node.side * 20
                ctx.stroke(Path { p in
                    p.move(to: start)
                    p.addLine(to: CGPoint(x: turn, y: start.y))
                    p.addLine(to: CGPoint(x: turn, y: end.y))
                    p.addLine(to: end)
                }, with: .color(color), style: StrokeStyle(lineWidth: w1, lineJoin: .round))
            }

            if node.underlined { underline(node, color, w1) }
        }
        func underline(_ node: LaidOutNode, _ color: Color, _ width: CGFloat) {
            let r = CGRect(x: node.frame.minX, y: node.frame.maxY - width / 2, width: node.frame.width, height: width)
            ctx.fill(Path(roundedRect: r, cornerRadius: width / 2), with: .color(color))
        }
    }

    /// An S-curve drawn as a filled ribbon so it can taper from parent to child.
    static func taperedCurve(from a: CGPoint, to b: CGPoint, w0: CGFloat, w1: CGFloat) -> Path {
        let midX = a.x + (b.x - a.x) * 0.5
        let c1 = CGPoint(x: midX, y: a.y), c2 = CGPoint(x: midX, y: b.y)
        func up(_ p: CGPoint, _ w: CGFloat) -> CGPoint { CGPoint(x: p.x, y: p.y - w / 2) }
        func down(_ p: CGPoint, _ w: CGFloat) -> CGPoint { CGPoint(x: p.x, y: p.y + w / 2) }
        var p = Path()
        p.move(to: up(a, w0))
        p.addCurve(to: up(b, w1), control1: up(c1, w0), control2: up(c2, w1))
        p.addLine(to: down(b, w1))
        p.addCurve(to: down(a, w0), control1: down(c2, w1), control2: down(c1, w0))
        p.closeSubpath()
        return p
    }
}

struct NodeView: View {
    let node: LaidOutNode
    let theme: Theme
    let selected: Bool
    let isDropTarget: Bool
    var tint: Color? = nil
    var mark: Review.Mark? = nil
    let hideText: Bool
    var toggleDone: (() -> Void)? = nil
    var openNote: (() -> Void)? = nil
    var openLink: ((MapLink) -> Void)? = nil
    var askDue: (() -> Void)? = nil

    private var textColor: Color {
        switch node.depth {
        case 0: return theme.look.file.fillsRoot ? theme.rootText : theme.text
        case 1:
            switch theme.look.file.branchStyle {
            case .gradient, .solid: return theme.branchText
            case .text: return theme.branch(node.branch)
            case .underline: return node.isDone == true ? theme.muted : theme.text
            }
        default: return node.isDone == true ? theme.muted : theme.text
        }
    }

    private var dueColor: Color { node.depth == 1 ? textColor : node.isOverdue ? theme.text : theme.muted }

    /// Tags are quieter than the words around them.
    private var text: AttributedString {
        var s = AttributedString(node.label)
        if mark == .removed { s.strikethroughStyle = .single }
        guard node.depth >= 2 else { return s }
        for range in MindNode.tagRanges(in: node.label) {
            if let r = Range(range, in: s) { s[r].foregroundColor = theme.muted }
        }
        return s
    }

    private func checkbox(_ done: Bool) -> some View {
        // On a filled branch the box takes the text color, so it stays visible.
        let filled = node.depth == 1 && theme.look.file.fillsBranches
        let color = filled ? theme.branchText : theme.branch(node.branch)
        let tick = filled ? theme.branch(node.branch) : theme.branchText
        return RoundedRectangle(cornerRadius: min(4, theme.look.file.corners.topic))
            .fill(done ? color : .clear)
            .overlay { RoundedRectangle(cornerRadius: min(4, theme.look.file.corners.topic)).strokeBorder(color, lineWidth: 1.6) }
            .overlay {
                if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(tick) }
            }
            .frame(width: NodeStyle.checkbox, height: NodeStyle.checkbox)
            .contentShape(Rectangle().inset(by: -4))
            .highPriorityGesture(TapGesture().onEnded { toggleDone?() }, including: toggleDone == nil ? .none : .all)
    }

    private var spoken: String {
        [node.label, node.isDone.map { $0 ? "done" : "to do" },
         node.due.map { (node.isOverdue ? "overdue, " : "due ") + $0 },
         node.progress.map { $0.replacingOccurrences(of: "/", with: " of ") + " tasks done" },
         mark.map { $0 == .removed ? "suggested for deletion by an AI app" : "changed by an AI app" }, node.note.isEmpty ? nil : "has a note",
         node.links.isEmpty ? nil : "links to " + node.links.map(\.shown).joined(separator: " and ")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        let color = theme.branch(node.branch)
        let glows = theme.look.file.branchStyle == .gradient
        let shape = RoundedRectangle(cornerRadius: theme.look.corner(node.depth, height: node.frame.height), style: .continuous)
        HStack(spacing: NodeStyle.gap) {
            if let done = node.isDone { checkbox(done) }
            Text(text)
                .font(Font(theme.look.font(node.depth) as CTFont))
            .foregroundStyle(textColor)
            .multilineTextAlignment(node.depth <= 1 ? .center : .leading)
            .frame(width: node.textSize.width, height: node.textSize.height,
                   alignment: node.depth <= 1 ? .center : .leading)
            if let due = node.due {
                HStack(spacing: NodeStyle.dueGap) {
                    Image(systemName: node.isOverdue ? "exclamationmark.circle.fill" : "calendar").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(node.isOverdue && !(node.depth == 1 && theme.look.file.fillsBranches) ? SavedFilter.Tint.red.color(dark: theme.isDark) : dueColor)
                        .frame(width: NodeStyle.checkbox, height: NodeStyle.checkbox)
                    Text(due).font(Font(theme.look.progressFont as CTFont)).fixedSize().foregroundStyle(dueColor)
                }
                .contentShape(Rectangle().inset(by: -4))
                .highPriorityGesture(TapGesture().onEnded { askDue?() }, including: askDue == nil ? .none : .all)
                .help(node.isOverdue ? "Overdue. Click to change the date." : "Due date. Click to change it.")
            }
            if let link = node.links.first {
                Image(systemName: "arrow.up.right.square").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(node.depth <= 1 ? textColor : theme.branch(node.branch))
                    .frame(width: NodeStyle.checkbox, height: NodeStyle.checkbox)
                    .contentShape(Rectangle().inset(by: -4))
                    .highPriorityGesture(TapGesture().onEnded { openLink?(link) }, including: openLink == nil ? .none : .all)
                    .help("Open “\(link.shown)”")
            }
            if !node.note.isEmpty {
                Image(systemName: "text.alignleft").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(node.depth <= 1 ? textColor : theme.muted)
                    .frame(width: NodeStyle.checkbox, height: NodeStyle.checkbox)
                    .contentShape(Rectangle().inset(by: -4))
                    .highPriorityGesture(TapGesture().onEnded { openNote?() }, including: openNote == nil ? .none : .all)
                    .help(node.note)
            }
            if let progress = node.progress {
                Text(progress).font(Font(theme.look.progressFont as CTFont)).fixedSize()
                    .foregroundStyle(node.depth == 1 ? textColor : theme.muted)
            }
        }
            .opacity(hideText ? 0 : mark == .removed ? 0.5 : 1)
            .padding(.leading, node.fills ? theme.look.padding(node.depth).width : 0)
            .frame(width: node.frame.width, height: node.frame.height, alignment: node.fills ? .leading : .center)
            .background {
                switch node.depth {
                case 0 where !theme.look.file.fillsRoot, 1 where !theme.look.file.fillsBranches:
                    // Hides the lines that pass behind the words. An underline is drawn there, so it stays clear.
                    shape.fill(node.underlined ? .clear : theme.background[0])
                case 0:
                    shape.fill(LinearGradient(colors: theme.root, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: theme.root[0].opacity(glows ? 0.4 : 0), radius: 16, y: 7)
                case 1 where theme.look.file.branchStyle == .solid:
                    shape.fill(color)
                case 1:
                    shape.fill(LinearGradient(colors: [color, color.opacity(0.82)], startPoint: .top, endPoint: .bottom))
                        .shadow(color: color.opacity(0.3), radius: 7, y: 3)
                default:
                    if let tint { shape.fill(tint.opacity(theme.isDark ? 0.34 : 0.22)) }
                    if theme.look.file.topicStyle == .boxed { shape.stroke(tint ?? theme.line, lineWidth: 1.2) }
                    shape.fill(selected ? theme.accent.opacity(0.12) : .clear)
                }
            }
            .overlay {
                // The center and main branches have a color of their own, so theirs goes around them.
                if let tint, node.depth < 2 { shape.inset(by: -3).stroke(tint, lineWidth: 3) }
            }
            .overlay {
                if selected {
                    shape.inset(by: -4).stroke(theme.accent, lineWidth: 2.5)
                } else if isDropTarget {
                    shape.inset(by: -5).stroke(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                } else if mark != nil {
                    shape.inset(by: -3).stroke(theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: "Toggle Done") { if node.isDone != nil { toggleDone?() } }
    }
}

/// Marks where a topic's branches start, in themes that ask for it.
struct FoldDot: View {
    let color, fill: Color

    var body: some View {
        Circle().fill(fill)
            .overlay { Circle().strokeBorder(color, lineWidth: 1.5) }
            .frame(width: 9, height: 9)
            .contentShape(Circle().inset(by: -4))
            .help("Collapse (Space)")
            .accessibilityHidden(true)
    }
}

struct FoldBadge: View {
    let node: LaidOutNode
    let color: Color
    let textColor: Color

    var body: some View {
        let label = node.hiddenCount > 0 ? "\(node.hiddenCount)" : "−"
        Text(label)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(textColor)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(color))
            .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1.5))
            .contentShape(Capsule())
            .help(node.hiddenCount > 0 ? "Expand (Space)" : "Collapse (Space)")
    }
}

/// What a right-click on a topic offers.
struct TopicMenu: View {
    enum Choice: Equatable { case setTask(Bool), setDone(Bool), setDue(DueDate?), askDue, rename, note, move, delete }

    let node: LaidOutNode
    let choose: (Choice) -> Void

    var body: some View {
        if node.depth > 0 {
            Button(node.isDone == nil ? "Make Task" : "Remove Checkbox") { choose(.setTask(node.isDone == nil)) }
            // On a topic that isn't a task yet, this makes it one that's done.
            Button(node.isDone == true ? "Mark as Not Done" : "Mark as Done") { choose(.setDone(node.isDone != true)) }
            Menu("Due Date") { DueMenu(hasDate: node.due != nil, set: { choose(.setDue($0)) }, ask: { choose(.askDue) }) }
            Divider()
        }
        Button("Rename") { choose(.rename) }
        Button(node.note.isEmpty ? "Add Note" : "Edit Note") { choose(.note) }
        if node.depth > 0 {
            Button("Move to…") { choose(.move) }
            Divider()
            Button("Delete", role: .destructive) { choose(.delete) }
        }
    }
}

/// Days to choose from, for one or more tasks.
struct DueMenu: View {
    let hasDate: Bool
    let set: (DueDate?) -> Void
    let ask: () -> Void

    var body: some View {
        Button("Today") { set(.today) }
        Button("Tomorrow") { set(DueDate.today.adding(.day, 1)) }
        Button("Next Week") { set(DueDate.today.nextWeek) }
        Button("Other Date…", action: ask)
        if hasDate { Divider(); Button("No Date") { set(nil) } }
    }
}

/// Click = select, double-click = edit, drag = re-parent.
struct NodeInteraction: ViewModifier {
    let node: LaidOutNode
    let actions: MapActions?

    func body(content: Content) -> some View {
        if let actions {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { actions.edit(node.id) }
                .simultaneousGesture(TapGesture().onEnded { actions.select(node.id) })
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("map"))
                        .onChanged { actions.dragChanged(node.id, $0.translation, $0.location) }
                        .onEnded { actions.dragEnded(node.id, $0.location) },
                    including: node.depth == 0 ? .subviews : .all)
                .contextMenu { TopicMenu(node: node) { actions.menu(node.id, $0) } }
        } else {
            content
        }
    }
}
