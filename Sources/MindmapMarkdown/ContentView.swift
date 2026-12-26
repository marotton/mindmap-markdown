import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var document: MindMapDocument
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("theme") private var themeID = ThemeLibrary.defaultID
    @AppStorage("layoutStyle") private var styleRaw = LayoutStyle.balanced.rawValue
    @AppStorage("outlineBeside") private var outlineBeside = false
    @AppStorage("outlineWidth") private var outlineWidth = 360.0
    @AppStorage("showHints") private var showHints = true
    @AppStorage("nameFileAfterRoot") private var nameFileAfterRoot = true
    @AppStorage("autoHideToolbar") private var autoHideToolbar = true
    @AppStorage("startWithBrainDump") private var startWithBrainDump = true

    @StateObject private var ui: EditorUIState
    @StateObject private var index = MapIndex()
    @ObservedObject private var filters: FilterStore
    @FocusState private var canvasFocused: Bool

    /// Tests pass in their own state to drive the editor.
    init(document: MindMapDocument, ui: @autoclosure @escaping () -> EditorUIState = EditorUIState(), filters: FilterStore? = nil) {
        self.document = document
        self.filters = filters ?? .shared
        _ui = StateObject(wrappedValue: ui())
    }

    private var theme: Theme { Theme(ThemeLibrary.named(themeID), dark: colorScheme == .dark) }
    private var style: LayoutStyle { LayoutStyle(rawValue: styleRaw) ?? .balanced }
    private var root: MindNode { document.root }

    /// Next to the outline view itself, a second outline would say nothing new.
    private var showsOutline: Bool { outlineBeside && style != .outline }
    /// The part of the window that was used last. Keys and zooming are for that one.
    private var pane: EditorUIState.Pane { showsOutline ? ui.pane : .map }
    private var paneStyle: LayoutStyle { pane == .outline ? .outline : style }
    private func currentLayout() -> MindLayout { layout(of: pane) }
    private func layout(of pane: EditorUIState.Pane) -> MindLayout {
        MindLayout(root: drawn, style: pane == .outline ? .outline : style, look: theme.look, counting: ui.hidesOthers ? shown.arranged : nil,
                   beside: pane == .outline ? ui.viewports[.outline]?.width ?? outlineWidth : nil)
    }

    /// The map with the changes AI apps suggest. Reading for the screen uses this. Changing and
    /// saving use `root`.
    private var shown: MindNode { document.review.display }
    private var suggestions: [Suggestion] { document.review.suggestions }

    /// The part of the map that's drawn. The selected topic stays, or a new one would vanish
    /// before it has the words the filter looks for.
    private var drawn: MindNode {
        guard let filter = ui.filter, ui.hidesOthers else { return shown.arranged }
        return shown.arranged.keeping(Set(shown.matches(filter) + [ui.selection, ui.editing].compactMap { $0 }))
    }

    /// Call before the person changes topics: working on a suggested topic keeps it.
    private func own(_ topics: UUID?...) { document.adopt(topics, undo: undoManager) }

    /// Topics to keep bright, or `nil` when nothing is focused or filtered.
    private var bright: Set<UUID>? {
        var sets: [Set<UUID>] = []
        if ui.focusMode, let id = ui.selection { sets.append(shown.focusSet(on: id)) }
        if let filter = ui.filter { sets.append(shown.withParents(Set(shown.matches(filter)))) }
        if ui.find != nil, !found.isEmpty { sets.append(shown.withParents(Set(found.map(\.topic)))) }
        guard let first = sets.first else { return nil }
        return sets.dropFirst().reduce(first) { $0.intersection($1) }
    }

    var body: some View {
        // The top inset grows when the tab bar is showing.
        GeometryReader { window in editor(topBar: window.safeAreaInsets.top) }
    }

    private func editor(topBar: CGFloat) -> some View {
        HStack(spacing: 0) {
            if ui.showInbox {
                InboxPanel(items: shown.inbox, found: ui.foundThought, target: fileTarget.shown, theme: theme, topBar: topBar, draft: $ui.thought,
                           focusRequest: ui.inboxFocus, add: addThought, file: { file($0, under: fileTarget.id) },
                           delete: deleteThought, leave: { canvasFocused = true })
            }
            // A bar that hides may cover the map for a moment. One that stays must not.
            panes.padding(.top, autoHideToolbar ? 0 : topBar)
        }
        .ignoresSafeArea(.container, edges: .top)   // map runs under the (auto-hiding) top bar
        .background(LinearGradient(colors: theme.background, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if !ui.showPalette {
                VStack(alignment: .trailing, spacing: 10) {
                    if ui.find != nil { findBar }
                    if let filter = ui.filter { filterBar(filter) }
                }
                .padding(.top, 14).padding(.trailing, 18)
            }
        }
        .sheet(isPresented: Binding(get: { ui.filterDraft != nil }, set: { if !$0 { ui.filterDraft = nil } })) { filterEditor }
        .overlay { if let show = ui.presentation { PresentationView(show: show, theme: theme, tints: tints, end: endPresentation).ignoresSafeArea() } }
        .toolbar(ui.presentation == nil ? .automatic : .hidden, for: .windowToolbar)
        .overlay(alignment: .top) { if ui.showPalette { palette.padding(.top, topBar + 32).onAppear { index.refresh(for: fileURL) } } }
        .focusedSceneValue(\.mapCommands, MapCommands(list: commands, print: printMap, openPalette: openPalette))
        .toolbar { toolbar }
        .inspector(isPresented: Binding(get: { ui.side != nil }, set: { if !$0 { closeSide() } })) {
            Group {
                if ui.side == .note {
                    NotePanel(title: ui.selection.flatMap { shown.find($0)?.shown },
                              text: Binding(get: { ui.noteDraft }, set: typeNote), focusRequest: ui.noteFocus, close: closeSide)
                } else {
                    SourcePanel(markdown: MarkdownCodec.serialize(root, frontMatter: document.frontMatter))
                }
            }
            .inspectorColumnWidth(min: 240, ideal: 320, max: 560)
        }
        .sheet(isPresented: Binding(get: { ui.versions != nil }, set: { if !$0 { ui.versions = nil } })) {
            HistoryView(versions: ui.versions ?? [], name: root.label, current: root, theme: theme, style: style, aiChanges: aiChanges,
                        restore: { map in
                            ui.versions = nil
                            document.replace(with: map, actionName: "Restore Version", undo: undoManager)
                            ui.selection = map.id
                        }, close: { ui.versions = nil })
        }
        .onChange(of: ui.selection) { _, _ in loadNote(); ui.foundThought = nil
            if ui.keepsExtra { ui.keepsExtra = false } else if !ui.extra.isEmpty { ui.extra = [] }
            if !ui.marked.isEmpty { ui.marked = [] }
            if let id = ui.selection, let s = document.review.about(id) { ui.reviewing = s.id }
        }
        .onChange(of: showsOutline) { _, shows in
            guard !shows else { return }
            ui.pane = .map
            ui.editingPane = .map
        }
        .onChange(of: ui.revealRequest) { _, id in
            guard let id else { return }
            ui.revealRequest = nil
            reveal(id)
        }
        .onChange(of: suggestions.map(\.id)) { old, new in
            if let current = ui.reviewing, new.contains(current) { return }
            ui.whyDiscard = nil         // it was about one that's gone
            if new.count < 2 { ui.showsReviewList = false }
            let at = ui.reviewing.flatMap { old.firstIndex(of: $0) } ?? 0
            ui.reviewing = new.isEmpty ? nil : new[min(at, new.count - 1)]
            // Show the first of a new batch, but don't take someone away from their work.
            if old.isEmpty, let id = ui.reviewing, ui.editing == nil, ui.selection == nil || ui.selection == root.id { go(to: id) }
        }
        // An undo or any other change to the note replaces the draft. Storing the draft itself
        // must not, or the line break just typed would disappear.
        .onChange(of: ui.selection.flatMap { shown.find($0)?.note }) { _, note in
            if note != NoteText.tidy(ui.noteDraft) { ui.noteTimer?.invalidate(); ui.noteTimer = nil; loadNote() }
        }
        .onAppear {
            document.commitPendingEdits = { [weak ui] in ui?.commitNote?() }
            document.onKept = { [weak ui] client, count in
                guard let window = ui?.window, let file = NSDocumentController.shared.document(for: window)?.fileURL else { return }
                AIChangeLog.shared.record(file, client: client, count: count)
            }
        }
        .onDisappear {
            commitNote(); ui.commitNote = nil; endPresentation()
            NotificationCenter.default.post(name: OpenMaps.changed, object: nil)
        }
        .onChange(of: root) { _, _ in NotificationCenter.default.post(name: OpenMaps.changed, object: nil) }
        .background(WindowReader { window in
            ui.window = window
            if let window {
                ui.chrome.enabled = autoHideToolbar
                ui.chrome.attach(to: window)
                OpenMaps.register(document, window, ui)
            }
            let isNew = NSDocumentController.shared.document(for: window ?? NSWindow())?.fileURL == nil
            if nameFileAfterRoot, isNew {
                FileNameSync.sync(window: window, title: root.label)   // new map: title it after the root
            }
            guard window != nil, !ui.didOpen else { return }
            ui.didOpen = true
            if let path = MapOpener.takeTopic(for: fileURL) { reveal(path) }
            if isNew && startWithBrainDump { showInbox() } else if !shown.inbox.isEmpty { ui.showInbox = true }
        })
        .onReceive(NotificationCenter.default.publisher(for: MapOpener.reveal)) { note in
            guard let url = note.object as? URL, url == fileURL?.standardizedFileURL else { return }
            if let path = MapOpener.takeTopic(for: url) { reveal(path) }
        }
        // "Today" and "Tomorrow" mean other days after midnight.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in ui.objectWillChange.send() }
        .onChange(of: autoHideToolbar) { _, on in ui.chrome.enabled = on }
        .onChange(of: root.label) { _, title in
            if nameFileAfterRoot { FileNameSync.sync(window: ui.window, title: title) }
        }
        // The panel is the only place inbox thoughts show, so it opens when the first one appears.
        .onChange(of: shown.inbox.isEmpty) { _, isEmpty in if !isEmpty { ui.showInbox = true } }
        // When the last topic with a tag is gone, so is the reason to filter by it.
        .onChange(of: shown.tagCounts.map(\.tag)) { _, tags in
            if let tag = ui.filter?.onlyTag, !tags.contains(where: { TopicFilter.has([$0], tag) }) { ui.filter = nil }
        }
    }

    /// The map, and the outline next to it when that's on. Both show the same selection.
    private var panes: some View {
        GeometryReader { geo in
            // The map keeps some room, however wide the outline was in a bigger window.
            let width = min(max(outlineWidth, 220), max(geo.size.width - 260, 220))
            HStack(spacing: 0) {
                scroller(.map)
                if showsOutline {
                    outlineEdge(width, of: geo.size.width)
                    scroller(.outline).frame(width: width)
                }
            }
            .coordinateSpace(name: "panes")
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if let id = ui.connectFrom, let node = shown.find(id) { connectBar(node) }
                else if let s = reviewed { reviewBar(s) }
                else if showHints { hintBar }
            }
        }
        .overlay(alignment: .bottomLeading) { filterKey }
        .focusable()
        .focused($canvasFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        // SwiftUI's Edit ▸ Delete menu item owns the ⌫ key, so it never reaches onKeyPress.
        .onDeleteCommand { if ui.editing == nil { deleteSelected() } }
        .onCommand(#selector(NSText.copy(_:))) { copyTopics() }
        .onCommand(#selector(NSText.cut(_:))) { cutTopics() }
        .onCommand(#selector(NSText.paste(_:))) { pasteTopics() }
        .onCommand(#selector(NSResponder.selectAll(_:))) { selectAll() }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: root)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: styleRaw)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: bright)
    }

    /// The line between the map and the outline. Drag it to change how wide the outline is.
    private func outlineEdge(_ width: CGFloat, of total: CGFloat) -> some View {
        func set(_ new: CGFloat) { outlineWidth = min(max(new, 220), max(total - 260, 220)) }
        return Rectangle().fill(theme.line).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 11).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("panes")).onChanged { set(total - $0.location.x) })
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Outline width")
            .accessibilityValue("\(Int(width))")
            .accessibilityAdjustableAction { set(width + ($0 == .increment ? 40 : -40)) }
    }

    private func toggleOutline() {
        if showsOutline { outlineBeside = false; canvasFocused = true; return }
        if style == .outline { styleRaw = LayoutStyle.balanced.rawValue }
        outlineBeside = true
    }

    private func scroller(_ pane: EditorUIState.Pane) -> some View {
        let layout = layout(of: pane), zoom = ui.zooms[pane] ?? 1
        return GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    mapStack(layout, pane)
                        .frame(width: layout.size.width * zoom, height: layout.size.height * zoom,
                               alignment: .topLeading)
                        .background {
                            GeometryReader { g in
                                Color.clear.onChange(of: g.frame(in: .named(pane)).origin, initial: true) { _, at in ui.origins[pane] = at }
                            }
                        }
                        .overlay(alignment: .topLeading) { scrollAnchors(layout, pane) }
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: pane == .outline ? .topLeading : .center)
                        .background {
                            Color.clear.contentShape(Rectangle()).onTapGesture {
                                ui.pane = pane
                                ui.selection = nil
                                canvasFocused = true
                            }
                        }
                }
                .scrollIndicators(.automatic)
                .coordinateSpace(name: pane)
                .onAppear {
                    ui.viewports[pane] = geo.size
                    if pane == .outline {
                        DispatchQueue.main.async { if let id = ui.selection { proxy.scrollTo(anchorID(id)) } }
                        return
                    }
                    ui.selection = root.id
                    canvasFocused = true
                    DispatchQueue.main.async { proxy.scrollTo(anchorID(root.id), anchor: .center) }
                }
                .onChange(of: geo.size) { _, size in
                    ui.viewports[pane] = size
                    // Opening a side panel must not push the selected topic out of view.
                    // Wait for the scroll view to take its new size, or it scrolls to the old place.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if let id = ui.selection { proxy.scrollTo(anchorID(id), anchor: pane == .outline ? nil : .center) }
                    }
                }
                // Keep the rename box on screen while it grows.
                .onChange(of: ui.editText) { _, _ in
                    if ui.editing != nil, ui.editingPane == pane { proxy.scrollTo(editorAnchorID) }
                }
                .onChange(of: ui.editing) { _, id in
                    if id != nil, ui.editingPane == pane { DispatchQueue.main.async { proxy.scrollTo(editorAnchorID) } }
                }
                .onChange(of: ui.selection) { _, id in
                    guard let id, ui.drag == nil else { return }
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(anchorID(id)) }
                }
            }
        }
        .clipped()
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if ui.pinchBase == nil { ui.pinchBase = zoom }
                    ui.pane = pane
                    ui.zooms[pane] = clampZoom(ui.pinchBase! * value.magnification)
                }
                .onEnded { _ in ui.pinchBase = nil })
    }

    // MARK: Map

    private func mapStack(_ layout: MindLayout, _ pane: EditorUIState.Pane) -> some View {
        // Something being dragged moves only where it was picked up.
        let isActive = pane == self.pane
        return ZStack(alignment: .topLeading) {
            MapCanvas(layout: layout, theme: theme, selection: ui.selection, alsoSelected: ui.extra, editing: ui.editingPane == pane ? ui.editing : nil,
                      dropTarget: isActive ? ui.dropTarget : nil, slot: isActive ? ui.slot.flatMap { slotLine($0, layout) } : nil, drag: isActive ? ui.drag : nil,
                      actions: actions(layout, pane), bright: bright, tints: tints,
                      marks: document.review.marks.merging(ui.marked.map { ($0, .changed) }) { a, _ in a })
            if let id = ui.editing, ui.editingPane == pane, let node = layout[id] {
                editor(for: node, layout)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { ui.pane = pane; ui.selection = nil; canvasFocused = true }
        .dropDestination(for: String.self) { ids, point in
            guard let id = ids.first.flatMap(UUID.init), shown.inbox.contains(where: { $0.id == id }) else { return false }
            let hit = layout.nodes.first { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }
            file(id, under: hit?.id ?? fileTarget.id)
            return true
        }
        .coordinateSpace(name: "map")
        .scaleEffect(ui.zooms[pane] ?? 1, anchor: .topLeading)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)   // editor matches the canvas
    }

    /// Invisible views at *scaled* positions so ScrollViewReader can keep the selection on screen.
    private func scrollAnchors(_ layout: MindLayout, _ pane: EditorUIState.Pane) -> some View {
        let zoom = ui.zooms[pane] ?? 1
        func scaled(_ r: CGRect) -> CGRect { CGRect(x: r.minX * zoom, y: r.minY * zoom, width: r.width * zoom, height: r.height * zoom) }
        // `position` would make every anchor as big as the map, and scrolling to it would do nothing.
        return PlacedLayout {
            ForEach(layout.nodes) { n in
                Color.clear.id(anchorID(n.id)).layoutValue(key: PlacedLayout.Place.self, value: scaled(n.frame).insetBy(dx: -30, dy: -30))
            }
            if let id = ui.editing, ui.editingPane == pane, let node = layout[id] {
                let f = editorGeometry(for: node, layout).frame.insetBy(dx: -24, dy: -24)
                Color.clear.id(editorAnchorID).layoutValue(key: PlacedLayout.Place.self, value: scaled(f))
            }
        }
        .frame(width: layout.size.width * zoom, height: layout.size.height * zoom, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func anchorID(_ id: UUID) -> String { "anchor-\(id.uuidString)" }
    private let editorAnchorID = "editor-anchor"

    /// The rename box wraps at the same width the topic wraps at once committed, and grows
    /// downward line by line instead of running sideways off the canvas.
    private func editorGeometry(for node: LaidOutNode, _ layout: MindLayout) -> (frame: CGRect, field: CGSize) {
        let natural = TextMeasure.size(ui.editText, font: theme.look.font(node.depth), maxWidth: 4000).width
        let wrapWidth = max(min(natural, layout.maxTextWidth), 90)
        let textHeight = TextMeasure.size(ui.editText.isEmpty ? "Ag" : ui.editText,
                                          font: theme.look.font(node.depth), maxWidth: wrapWidth).height
        let field = CGSize(width: wrapWidth + 8,          // + NSTextField's line-fragment padding
                           height: textHeight + 2)
        let width = max(field.width + 20, node.frame.width + 8)
        let height = max(field.height + 14, node.frame.height + 6)
        let x: CGFloat = node.side > 0 ? node.frame.minX - 4
            : node.side < 0 ? node.frame.maxX + 4 - width : node.frame.midX - width / 2
        return (CGRect(x: x, y: node.frame.midY - height / 2, width: width, height: height), field)
    }

    private func editor(for node: LaidOutNode, _ layout: MindLayout) -> some View {
        let g = editorGeometry(for: node, layout)
        return EditorField(text: $ui.editText, font: theme.look.font(node.depth),
                           alignment: node.depth <= 1 ? .center : .left,
                           selectAll: ui.editSelectAll, onFinish: finishEditing)
            .frame(width: g.field.width, height: g.field.height)
            .frame(width: g.frame.width, height: g.frame.height)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.accent, lineWidth: 2))
            .position(x: g.frame.midX, y: g.frame.midY)
            .id(node.id)   // fresh field (and focus) per edited node
    }

    private func actions(_ layout: MindLayout, _ pane: EditorUIState.Pane) -> MapActions {
        func use() { if ui.pane != pane { ui.pane = pane } }
        return MapActions(
            select: { id in
                use()
                if ui.connectFrom != nil { connect(to: id) } else { pick(id, NSEvent.modifierFlags, in: layout) }
                canvasFocused = true
            },
            edit: { id in use(); startEditing(id) },
            toggleFold: { id in use(); ui.selection = id; toggleFold(id); canvasFocused = true },
            toggleDone: { id in use(); toggleDone(id); canvasFocused = true },
            openNote: { id in use(); ui.selection = id; editNote() },
            openLink: follow,
            menu: { id, choice in use(); chosen(id, choice) },
            dragChanged: { id, offset, location in
                use()
                ui.drag = DragState(id: id, offset: offset)
                guard isVisible(location, in: pane) else { ui.slot = nil; ui.dropTarget = nil; return }
                if layout.style == .board {
                    ui.slot = boardSlot(at: location, dragging: id, layout)
                    return
                }
                ui.dropTarget = dropCandidate(at: location, dragging: id, layout: layout)
            },
            dragEnded: { id, location in
                let isVisible = isVisible(location, in: pane)
                if layout.style == .board {
                    if isVisible, let slot = boardSlot(at: location, dragging: id, layout) { drop(id, in: slot) }
                    ui.drag = nil
                    ui.slot = nil
                    ui.selection = id
                    return
                }
                if isVisible, let target = dropCandidate(at: location, dragging: id, layout: layout) {
                    let ids = picked.contains(id) ? picked : [id]
                    document.adopt(ids + [target], undo: undoManager)
                    document.apply(ids.count == 1 ? "Move Topic" : "Move Topics", undo: undoManager) { map in
                        ids.forEach { _ = map.reparent($0, under: target) }
                    }
                }
                ui.drag = nil
                ui.dropTarget = nil
                ui.selection = id
            })
    }

    /// Whether a place on the map can be seen. Next to the outline, a topic let go of outside its
    /// own side must not land on one that's scrolled out of view there.
    private func isVisible(_ p: CGPoint, in pane: EditorUIState.Pane) -> Bool {
        guard showsOutline, let origin = ui.origins[pane], let size = ui.viewports[pane] else { return true }
        let zoom = ui.zooms[pane] ?? 1
        return CGRect(origin: .zero, size: size).contains(CGPoint(x: origin.x + p.x * zoom, y: origin.y + p.y * zoom))
    }

    /// Something from the right-click menu. On one of several selected topics it's for all of
    /// them, and otherwise only for the one that was clicked.
    private func chosen(_ id: UUID, _ choice: TopicMenu.Choice) {
        let isForAll = ui.selection == id || ui.extra.contains(id)
        if !isForAll || choice == .rename || choice == .note { ui.extra = []; ui.selection = id }
        switch choice {
        // Each does what it says to all of them, whatever each one was before.
        case .setTask(let isTask): changePicked("Change Task") { $0.setDone(isTask ? $0.isDone ?? false : nil) }
        case .setDone(let done): changePicked(done ? "Mark as Done" : "Mark as Not Done") { $0.setDone(done) }
        case .setDue(let due): setDue(due)
        case .askDue: askDue()
        case .move: openMove(); return
        case .rename: startEditing(id); return
        case .note: editNote(); return
        case .delete: deleteSelected()
        }
        canvasFocused = true
    }

    private func changePicked(_ name: String, _ change: (inout MindNode) -> Void) {
        let ids = picked
        document.adopt(ids, undo: undoManager)
        document.apply(name, undo: undoManager) { map in for id in ids { map.update(id, change) } }
    }

    // MARK: The board

    struct Slot: Equatable { let parent: UUID; let before: UUID? }

    private func boardSlot(at p: CGPoint, dragging id: UUID, _ layout: MindLayout) -> Slot? {
        guard let (parent, before) = layout.slot(at: p, for: id, in: shown) else { return nil }
        let ids = picked.contains(id) ? picked : [id]
        return ids.allSatisfy { shown.find($0)?.find(parent) == nil } ? Slot(parent: parent, before: before) : nil
    }

    private func slotLine(_ slot: Slot, _ layout: MindLayout) -> CGRect? {
        if slot.parent == shown.id {
            if let next = layout.columns.first(where: { $0.id == slot.before })?.frame { return CGRect(x: next.minX - 10, y: next.minY, width: 4, height: next.height) }
            return layout.columns.last.map { CGRect(x: $0.frame.maxX + 6, y: $0.frame.minY, width: 4, height: $0.frame.height) }
        }
        guard let column = layout.columns.first(where: { $0.id == slot.parent })?.frame else { return nil }
        let mine = Set(shown.find(slot.parent)?.children.map(\.id) ?? []), cards = layout.cards.filter { mine.contains($0.id) }
        let y = cards.first { $0.id == slot.before }.map { $0.frame.minY - 6.5 } ?? cards.last.map { $0.frame.maxY + 2.5 } ?? (layout[slot.parent]?.frame.maxY ?? column.minY) + 6
        return CGRect(x: column.minX + 10, y: y, width: column.width - 20, height: 4)
    }

    private func drop(_ id: UUID, in slot: Slot) {
        let ids = picked.contains(id) ? picked : [id]
        document.adopt(ids + [slot.parent, slot.before], undo: undoManager)
        document.apply(ids.count == 1 ? "Move Topic" : "Move Topics", undo: undoManager) { map in
            map.move(ids, under: slot.parent, before: slot.before)
        }
    }

    /// ⌘ with an arrow takes the selected cards to the next column.
    private func moveAcross(_ step: Int) {
        let columns = shown.arranged.children.map(\.id), ids = picked
        guard let first = ids.first, let path = shown.arranged.indexPath(of: first), let column = path.first else { return }
        if path.count == 1 { moveSelected(step); return }
        guard columns.indices.contains(column + step) else { NSSound.beep(); return }
        drop(first, in: Slot(parent: columns[column + step], before: nil))
    }

    private func dropCandidate(at p: CGPoint, dragging id: UUID, layout: MindLayout) -> UUID? {
        // Everything that moves together has to fit, or only part of it would move.
        let ids = picked.contains(id) ? picked : [id]
        return layout.nodes.first { n in n.frame.insetBy(dx: -8, dy: -8).contains(p) && shown.canMove(ids, under: n.id) }?.id
    }

    // MARK: Editing

    private func startEditing(_ id: UUID, text: String? = nil, isNew: Bool = false) {
        own(id)
        guard let node = root.find(id) else { return }
        ui.selection = id
        ui.editText = text ?? node.label
        ui.editSelectAll = text == nil
        ui.editIsNew = isNew
        ui.rootWithNew = isNew ? root : nil
        ui.editingPane = pane
        ui.editing = id
        canvasFocused = false          // hand first responder to the text field
    }

    private func finishEditing(_ how: EditorField.Finish) {
        guard let id = ui.editing else { return }
        let text = ui.editText.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasNew = ui.editIsNew
        ui.editing = nil
        ui.editIsNew = false
        defer { canvasFocused = true }

        // Splitting keeps what's before the cursor and starts a new topic with the rest.
        var parts = (first: text, rest: "")
        if case .split(let at) = how, id != root.id {
            let whole = ui.editText as NSString, cut = min(at, whole.length)
            let first = whole.substring(to: cut).trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = whole.substring(from: cut).trimmingCharacters(in: .whitespacesAndNewlines)
            if !first.isEmpty && !rest.isEmpty { parts = (first, rest) }
        }
        var next: UUID?
        func write(_ map: inout MindNode) {
            // The center is the map's name, not a task, so "@friday" stays part of it.
            let isPlain = id == map.id || !parts.rest.isEmpty
            map.update(id) { if isPlain { $0.setLabel(parts.first) } else { $0.setTyped(parts.first) } }
            if !parts.rest.isEmpty { next = map.split(id, first: parts.first, rest: parts.rest) }
        }
        defer { if let next { ui.selection = next } }

        if wasNew {
            // Fold "add topic" and "name it" into one undo step: roll back the add,
            // then re-apply the finished result (or nothing, if it was cancelled/left empty).
            var final = root
            write(&final)
            let parent = root.parentID(of: id)
            // Only when adding it was the last thing that happened. If a capture or an AI app
            // changed the map meanwhile, undoing would take that back instead.
            if undoManager?.canUndo == true, root == ui.rootWithNew { undoManager?.undo() }
            if how == .cancel || text.isEmpty {
                if root.find(id) != nil {   // no undo manager: remove by hand
                    document.apply("Delete Topic", undo: undoManager) { _ = $0.remove(id) }
                } else if let before = ui.rootBeforeNew, root != before {
                    // Undoing also took back keeping the suggestion it was added to.
                    document.replace(with: before, actionName: "Keep Suggestion", undo: undoManager)
                }
                ui.selection = parent ?? root.id
                return
            }
            document.replace(with: final, actionName: "Add Topic", undo: undoManager)
        } else if how != .cancel, !text.isEmpty {
            document.apply(parts.rest.isEmpty ? "Rename Topic" : "Split Topic", undo: undoManager) { write(&$0) }
        }
        // Next run-loop turn, so the new child's undo isn't grouped with this commit.
        if how == .commitAndAddChild { DispatchQueue.main.async { addChild() } }
    }

    private func addChild() {
        // A topic added to a main branch called Inbox belongs in the brain dump panel.
        if let id = ui.selection, let node = root.find(id), node.title == MindNode.inboxTitle, root.parentID(of: id) == root.id {
            showInbox()
            return
        }
        addTopic { $0.addChild(to: ui.selection ?? $0.id) }
    }

    private func addTopic(_ add: (inout MindNode) -> UUID?) {
        own(ui.selection)
        let before = root
        var newID: UUID?
        document.apply("Add Topic", undo: undoManager) { newID = add(&$0) }
        guard let newID else { return }
        startEditing(newID, text: "", isNew: true)
        ui.rootBeforeNew = before
    }

    private func addSibling() {
        addTopic { $0.addSibling(after: ui.selection ?? $0.id) }
    }

    private func deleteSelected() {
        if picked.count > 1 { removePicked("Delete Topics"); return }
        guard let id = ui.selection, id != root.id else { NSSound.beep(); return }
        // Deleting a topic that's only suggested means not wanting it.
        if root.find(id) == nil, let s = document.review.about(id) {
            if s.edit.topic == id { discard(s.id); return }
            own(id)
        }
        var next: UUID?
        document.apply("Delete Topic", undo: undoManager) { next = $0.remove(id) }
        ui.selection = next
    }

    private func toggleFold(_ id: UUID?) {
        guard let id, let node = root.find(id) ?? shown.find(id), !node.children.isEmpty else { return }
        document.apply(node.collapsed ? "Expand" : "Collapse", undo: undoManager) { $0.update(id) { $0.collapsed.toggle() } }
    }

    private func moveSelected(_ offset: Int) {
        guard let id = ui.selection else { return }
        own(id)
        document.apply("Move Topic", undo: undoManager) { $0.move(id, by: offset) }
    }

    // MARK: Several topics at once

    /// The selected topics, without the center or any that are under another one.
    private var picked: [UUID] {
        guard let id = ui.selection else { return [] }
        return shown.children.flatMap { $0.tops(of: ui.extra.union([id])) }.map(\.id)
    }

    /// ⌘-click adds or removes one topic, and ⇧-click adds everything in between.
    private func pick(_ id: UUID, _ keys: NSEvent.ModifierFlags, in layout: MindLayout) {
        guard let current = ui.selection, keys.contains(.command) || keys.contains(.shift) else {
            ui.extra = []
            ui.selection = id
            return
        }
        if keys.contains(.shift) {
            let order = layout[current]?.parent == layout[id]?.parent ? layout.nodes.filter { $0.parent == layout[id]?.parent } : layout.nodes
            guard let a = order.firstIndex(where: { $0.id == current }), let b = order.firstIndex(where: { $0.id == id }) else { return }
            select(id, with: ui.extra.union(order[min(a, b)...max(a, b)].map(\.id)))
        } else if id == current {
            if let other = ui.extra.first { select(other, with: ui.extra) }
        } else if ui.extra.contains(id) {
            ui.extra.remove(id)
        } else {
            select(id, with: ui.extra.union([current]))
        }
    }

    private func select(_ id: UUID, with others: Set<UUID>) {
        ui.keepsExtra = ui.selection != id
        ui.extra = others.subtracting([id])
        ui.selection = id
    }

    /// ⇧ with an arrow key takes along the topic it leaves, or lets go of it on the way back.
    private func extend(_ move: () -> Void) {
        guard let old = ui.selection else { move(); return }
        let others = ui.extra
        move()
        guard let new = ui.selection, new != old else { return }
        let set = others.contains(new) ? others : others.union([old])
        ui.selection = old
        select(new, with: set)
    }

    private func selectAll() {
        guard ui.editing == nil else { return }
        let ids = currentLayout().nodes.map(\.id).filter { $0 != root.id }
        guard let first = ids.first else { return }
        select(ui.selection.flatMap { ids.contains($0) ? $0 : nil } ?? first, with: Set(ids))
    }

    private func removePicked(_ name: String) {
        let ids = picked
        // Deleting a topic that's only suggested means not wanting it.
        for id in ids where root.find(id) == nil {
            if let s = document.review.about(id), s.edit.topic == id { document.discard(s.id) }
        }
        let real = ids.filter { shown.find($0) != nil }
        let next = ids.first.flatMap { shown.parentID(of: $0) }
        document.adopt(real, undo: undoManager)
        document.apply(name, undo: undoManager) { map in real.forEach { _ = map.remove($0) } }
        ui.extra = []
        ui.selection = next.flatMap { root.find($0)?.id } ?? root.id
    }

    // MARK: Copy and paste

    private func copyTopics() {
        guard ui.editing == nil else { return }
        commitNote()
        let topics = picked.compactMap { shown.find($0) }
        if topics.isEmpty, ui.selection == root.id { TopicClipboard.write([shown]) } else { TopicClipboard.write(topics) }
    }

    private func cutTopics() {
        guard ui.editing == nil, !picked.isEmpty else { NSSound.beep(); return }
        copyTopics()
        removePicked(picked.count == 1 ? "Cut Topic" : "Cut Topics")
    }

    private func pasteTopics() { paste(TopicClipboard.read()) }

    private func paste(_ topics: [MindNode], as name: String? = nil) {
        guard ui.editing == nil else { return }
        guard !topics.isEmpty else { NSSound.beep(); return }
        let parent = ui.selection.flatMap { shown.find($0)?.id } ?? root.id
        own(parent)
        let new = root.copies(of: topics)
        document.apply(name ?? (new.count == 1 ? "Paste Topic" : "Paste Topics"), undo: undoManager) { map in
            map.update(parent) { $0.collapsed = false; $0.children += new }
        }
        selectNew(new)
    }

    private func duplicate() {
        commitNote()
        let ids = picked
        document.adopt(ids, undo: undoManager)
        var new: [MindNode] = []
        document.apply(ids.count == 1 ? "Duplicate Topic" : "Duplicate Topics", undo: undoManager) { map in
            new = map.duplicate(ids)
        }
        selectNew(new)
    }

    private func selectNew(_ topics: [MindNode]) {
        guard let first = topics.first, shown.arranged.find(first.id) != nil else { return }
        select(first.id, with: Set(topics.map(\.id)))
    }

    // MARK: Find and replace

    /// Topics only suggested by an AI app are left out, because they aren't in the map yet.
    private var found: [TextFinder.Match] { ui.find?.finder.matches(in: root) ?? [] }

    private var findBar: some View {
        FindBar(state: Binding(get: { ui.find ?? FindState() }, set: { if ui.find != nil { ui.find = $0 } }), matches: found,
                focusRequest: ui.findFocus, step: findNext, replace: replaceOne, replaceAll: replaceAll, close: closeFind)
    }

    private func openFind(replacing: Bool) {
        commitNote()
        if ui.find == nil { ui.find = FindState() }
        if replacing { ui.find?.showsReplace = true }
        ui.findFocus += 1
    }

    private func closeFind() {
        ui.find = nil
        canvasFocused = true
    }

    private func findNext(_ step: Int) {
        commitNote()
        let matches = found
        guard !matches.isEmpty else { NSSound.beep(); return }
        ui.find?.move(step, of: matches.count)
        showMatch()
    }

    private func showMatch() {
        let matches = found
        guard let place = ui.find?.place, matches.indices.contains(place), let path = root.indexPath(of: matches[place].topic) else { return }
        reveal(path)
    }

    private func replaceOne() {
        commitNote()
        let matches = found
        guard let state = ui.find, matches.indices.contains(state.place), !matches[state.place].isInLink else { NSSound.beep(); return }
        document.apply("Replace", undo: undoManager) { state.finder.replace([matches[state.place]], with: state.replacement, in: &$0) }
        loadNote()
        // The next match has taken this one's place, unless the new words match too.
        let now = found
        if now.count == matches.count { ui.find?.place = (state.place + 1) % now.count } else { ui.find?.place = now.isEmpty ? 0 : min(state.place, now.count - 1) }
        showMatch()
    }

    private func replaceAll() {
        commitNote()
        guard let state = ui.find else { return }
        let matches = found
        var count = 0
        document.apply("Replace All", undo: undoManager) { count = state.finder.replace(matches, with: state.replacement, in: &$0) }
        loadNote()
        ui.find?.place = 0
        ui.find?.isShown = false
        ui.find?.result = "Replaced \(count)" + (count < matches.count ? ", left \(matches.count - count) in links or as the only word" : "")
    }

    // MARK: Presenting

    private func present(from start: UUID?) {
        commitNote()
        let show = Presentation(Slide.all(root, from: start))
        ui.presentation = show
        ui.stage.open(show, in: ui.window)
    }

    private func endPresentation() {
        guard let show = ui.presentation else { return }
        ui.presentation = nil
        ui.stage.close(ui.window)
        // Go on where the talk ended.
        if root.arranged.find(show.slide.id) != nil { reveal(show.slide.id) }
        canvasFocused = true
    }

    // MARK: Links to a topic

    /// The first link to a topic gives it an ID in the file, so the link still works after the
    /// topic is renamed or moved.
    private func copyLink(forObsidian: Bool) {
        guard let id = ui.selection, let file = fileURL else { return }
        commitNote()
        own(id)
        if id != root.id { document.apply("Add Link ID", undo: undoManager) { $0.addLinkID(id) } }
        guard let node = root.find(id) else { return }
        let map = file.deletingPathExtension().lastPathComponent
        if forObsidian {
            let words = String(node.shown.map { "[]|".contains($0) ? " " : $0 })
            TopicClipboard.write(text: node.blockID.map { id == root.id ? "[[\(map)]]" : "[[\(map)#^\($0)|\(words)]]" } ?? "[[\(map)]]")
        } else {
            TopicClipboard.write(text: TopicLink(file: file, topic: id == root.id ? nil : node, at: root.indexPath(of: id) ?? []).url.absoluteString)
        }
    }

    // MARK: Filters

    private var tints: [UUID: Color] {
        shown.tints(filters.filters).compactMapValues { $0.tint?.color(dark: theme.isDark) }
    }

    @ViewBuilder private var filterKey: some View {
        let used = Set(shown.arranged.tints(filters.filters).values.map(\.id))
        if !used.isEmpty {
            FilterKey(filters: filters.filters.filter { used.contains($0.id) }, isDark: theme.isDark, text: theme.muted) { ui.filter = $0.filter }
        }
    }

    private func filterBar(_ filter: TopicFilter) -> some View {
        let saved = filters.filters.first { $0.filter == filter }
        return FilterBar(title: saved?.name ?? filter.summary, count: shown.matches(filter).count, hidesOthers: $ui.hidesOthers, canSave: saved == nil,
                         select: selectFiltered, save: { edit(SavedFilter(filter: filter)) }, clear: { ui.filter = nil; canvasFocused = true })
    }

    private func edit(_ filter: SavedFilter) {
        ui.filterTags = filter.filter.tags.joined(separator: ", ")
        ui.filterDraft = filter
    }

    @ViewBuilder private var filterEditor: some View {
        if let draft = ui.filterDraft {
            let old = filters.filters.first { $0.id == draft.id }
            FilterEditor(draft: Binding(get: { ui.filterDraft ?? draft }, set: { if ui.filterDraft != nil { ui.filterDraft = $0 } }), tagText: $ui.filterTags,
                         isNew: old == nil, count: shown.matches(draft.filter).count, save: {
                // A filter that's on changes along with its new version.
                if old == nil || ui.filter == old?.filter { ui.filter = draft.filter }
                filters.save(draft)
                ui.filterDraft = nil
            }, delete: {
                if ui.filter == old?.filter { ui.filter = nil }
                filters.remove(draft.id)
                ui.filterDraft = nil
            }, cancel: { ui.filterDraft = nil })
        }
    }

    private func selectFiltered() {
        guard let filter = ui.filter else { return }
        // Only what can be seen on the map. Folded branches open first.
        let ids = shown.arranged.matches(filter).filter { $0 != root.id }
        guard let first = ids.first else {
            // The center can't be changed together with others, but it can be what was looked for.
            if filter.matches(root) { ui.extra = []; ui.selection = root.id; canvasFocused = true } else { NSSound.beep() }
            return
        }
        let folded = shown.foldedAbove(ids)
        if !folded.isEmpty { document.apply("Expand", undo: undoManager) { map in folded.forEach { map.update($0) { $0.collapsed = false } } } }
        select(first, with: Set(ids))
        canvasFocused = true
    }

    // MARK: Notes

    private func editNote() {
        loadNote()
        ui.side = .note
        ui.noteFocus += 1
    }

    private func closeSide() {
        commitNote()
        ui.side = nil
        canvasFocused = true
    }

    /// Shows the selected topic's note, after storing what was typed for the last one.
    private func loadNote() {
        commitNote()
        ui.noteTopic = ui.selection
        ui.noteDraft = ui.selection.flatMap { shown.find($0)?.note } ?? ""
        ui.commitNote = commitNote
    }

    /// The first key is stored at once, so the file counts as changed right away. The rest is
    /// stored after a short pause, so undo steps back a phrase at a time.
    private func typeNote(_ text: String) {
        guard text != ui.noteDraft else { return }
        ui.noteDraft = text
        if !ui.noteIsPending { storeNote() }
        ui.noteTimer?.invalidate()
        ui.noteTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in commitNote() }
    }

    private func commitNote() {
        guard ui.noteIsPending else { return }
        ui.noteTimer?.invalidate()
        ui.noteTimer = nil
        storeNote()
    }

    private func storeNote() {
        guard let id = ui.noteTopic else { return }
        let note = NoteText.tidy(ui.noteDraft)
        guard note != shown.find(id)?.note else { return }
        own(id)
        document.apply("Edit Note", undo: undoManager) { $0.update(id) { $0.note = note } }
    }

    // MARK: Suggestions from AI apps

    private var reviewed: Suggestion? { suggestions.first { $0.id == ui.reviewing } ?? suggestions.first }

    private func reviewBar(_ s: Suggestion) -> some View {
        let at = suggestions.firstIndex { $0.id == s.id } ?? 0, count = suggestions.count
        let group = suggestions.filter { $0.group == s.group }.map(\.id)
        let list = ReviewList(groups: ReviewList.groups(suggestions, in: shown, old: root), current: s.id, show: go, keep: keep, discard: { discard($0) })
        return ReviewBar(suggestion: s, summary: s.edit.summary(in: shown, old: root), place: at + 1, count: count, groupCount: group.count,
                         showsList: $ui.showsReviewList, why: $ui.whyDiscard, list: AnyView(list),
                         step: { go(to: suggestions[(at + $0 + count) % count].id) },
                         keep: { keep([s.id]) }, discard: { ui.whyDiscard = nil; discard(s.id, reason: $0) },
                         keepGroup: { keep(group) }, discardGroup: { discard(group) },
                         keepAll: { keep(suggestions.map(\.id)) }, discardAll: { discard(nil) })
            .padding(.bottom, 12)
    }

    private func go(to id: UUID) {
        ui.reviewing = id
        guard let s = suggestions.first(where: { $0.id == id }) else { return }
        reveal(s.edit.topic)
    }

    private func keep(_ ids: [UUID]) {
        commitNote()
        let at = place(ids.first)
        document.keep(ids, undo: undoManager)
        moveOn(from: at)
    }

    private func discard(_ id: UUID?, reason: String = "") { discard(id.map { [$0] } ?? suggestions.map(\.id), reason: reason) }

    private func discard(_ ids: [UUID], reason: String = "") {
        let at = place(ids.first)
        document.discard(ids, reason: reason.trimmingCharacters(in: .whitespaces))
        if let id = ui.selection, shown.find(id) == nil { ui.selection = root.id }
        moveOn(from: at)
    }

    private func place(_ id: UUID?) -> Int { suggestions.firstIndex { $0.id == id } ?? 0 }

    /// After one is decided, the next one is shown.
    private func moveOn(from at: Int) {
        if !suggestions.isEmpty { go(to: suggestions[min(at, suggestions.count - 1)].id) }
        canvasFocused = true
    }

    // MARK: Lines between topics

    private func connect(to id: UUID) {
        guard let from = ui.connectFrom else { return }
        guard from != id else { return }          // still choosing
        ui.connectFrom = nil
        own(from, id)
        document.apply("Connect Topics", undo: undoManager) { $0.connect(from, to: id) }
        ui.selection = from
    }

    private func nameLine(_ from: UUID, to: UUID, _ old: String) {
        let alert = NSAlert(), field = NSTextField(string: old)
        alert.messageText = "Words on the line"
        alert.informativeText = "Say how the two topics are related, or leave it empty."
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        own(from, to)
        document.apply("Name Line", undo: undoManager) { $0.connect(from, to: to, label: field.stringValue) }
    }

    private func connectBar(_ node: MindNode) -> some View {
        HStack(spacing: 12) {
            Text("Click the topic to connect to “\(node.shown)”").lineLimit(1)
            Button("Cancel") { ui.connectFrom = nil; canvasFocused = true }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
    }

    // MARK: A branch as its own map

    private func moveToNewMap() {
        guard let id = ui.selection, id != root.id, let branch = root.find(id), let here = fileURL else { return }
        commitNote()
        let library = MapLibrary.folder(for: here)
        let panel = NSSavePanel()
        panel.message = "Make a new map from this branch. A link to it stays here."
        panel.allowedContentTypes = [.markdownText]
        panel.directoryURL = here.deletingLastPathComponent()
        panel.nameFieldStringValue = MindNode.fileName(for: branch.label) + ".md"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try move(branch.id, to: file, from: here, library: library) }
        catch { NSLog("Mindmap Markdown: couldn't move the branch: \(error.localizedDescription)"); NSAlert(error: error).runModal() }
    }

    /// The new file is written and checked first, so the branch never exists in neither place.
    private func move(_ id: UUID, to file: URL, from here: URL, library: URL) throws {
        try BranchMover.move(id, in: document, undo: undoManager, to: file, from: here, library: library)
    }

    // MARK: Tasks

    private func toggleTask() {
        let ids = picked
        guard !ids.isEmpty else { return }
        document.adopt(ids, undo: undoManager)
        // Together they all become tasks, unless they all are.
        let makes = ids.contains { root.find($0)?.isDone == nil }
        document.apply("Change Task", undo: undoManager) { map in
            for id in ids { map.update(id) { $0.setDone(makes ? $0.isDone ?? false : nil) } }
        }
    }

    /// With several selected, all are marked done, unless they all are.
    private func toggleDonePicked() {
        guard picked.count > 1 else { toggleDone(ui.selection); return }
        let ids = picked
        document.adopt(ids, undo: undoManager)
        let tasks = ids.filter { root.find($0)?.isDone != nil }, done = tasks.contains { root.find($0)?.isDone == false }
        document.apply(done ? "Complete Tasks" : "Reopen Tasks", undo: undoManager) { map in
            for id in tasks { map.update(id) { $0.setDone(done) } }
        }
    }

    private func toggleDone(_ id: UUID?) {
        own(id)
        guard let id, let done = root.find(id)?.isDone else { return }
        document.apply(done ? "Reopen Task" : "Complete Task", undo: undoManager) { $0.update(id) { $0.setDone(!done) } }
    }

    private func setDue(_ due: DueDate?) {
        changePicked(due == nil ? "Remove Due Date" : "Set Due Date") { $0.setDue(due) }
    }

    /// Asks again until it's a day or the person gives up.
    private func askDue() {
        let topics = picked.compactMap { shown.find($0) }.filter { !$0.label.isEmpty }
        guard let first = topics.first else { NSSound.beep(); return }
        var text = first.due?.iso ?? "", wrong = false
        while true {
            let alert = NSAlert(), field = NSTextField(string: text)
            alert.messageText = wrong ? "“\(text)” isn’t a date." : topics.count == 1 ? "When is “\(first.shown)” due?" : "When are these \(topics.count) topics due?"
            alert.informativeText = "Type a day, such as friday, dec 31 or in 2 weeks. Leave it empty for no date."
            field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
            alert.accessoryView = field
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { setDue(nil); return }
            if let due = DueDate(typed: text) { setDue(due); return }
            wrong = true
        }
    }

    // MARK: Moving to another place

    private func openMove() {
        guard !picked.isEmpty else { NSSound.beep(); return }
        commitNote()
        openPalette()
        ui.moving = picked
    }

    private func move(_ ids: [UUID], under parent: UUID) {
        document.adopt(ids + [parent], undo: undoManager)
        guard root.find(parent) != nil, root.canMove(ids, under: parent) else { NSSound.beep(); return }
        document.apply(ids.count == 1 ? "Move Topic" : "Move Topics", undo: undoManager) { $0.move(ids, under: parent, before: nil) }
        ui.extra = []
        if let first = ids.first { reveal(first) }
    }

    private func move(_ ids: [UUID], to place: BranchMover.Place) {
        commitNote()
        let next = ids.first.flatMap { shown.parentID(of: $0) }
        document.adopt(ids, undo: undoManager)
        do {
            try BranchMover.move(ids, in: document, undo: undoManager, to: place)
            ui.extra = []
            ui.selection = next.flatMap { root.find($0)?.id } ?? root.id
        } catch {
            NSLog("Mindmap Markdown: couldn't move to \(place.file.lastPathComponent): \(error.localizedDescription)")
            NSAlert(error: error).runModal()
        }
    }

    /// Everywhere the topics can go: in this map first, then in the others.
    private func movePalette(_ ids: [UUID]) -> some View {
        let map = shown.arranged, query = ui.paletteQuery, isSearching = !query.allSatisfy(\.isWhitespace)
        let parents = Set(ids.compactMap { map.parentID(of: $0) })
        var here: [CommandPalette.Entry] = []
        func visit(_ n: MindNode, _ above: String, _ depth: Int) {
            guard !ids.contains(n.id), isSearching || depth < 2 else { return }
            if !n.shown.isEmpty, parents != [n.id] {
                here.append(.init(id: n.id.uuidString, title: n.shown, detail: above) { move(ids, under: n.id) })
            }
            n.children.forEach { visit($0, n.shown, depth + 1) }
        }
        visit(map, "Center of this map", 0)
        let live = OpenMaps.roots, own = fileURL.map(OpenMaps.key)
        let maps = index.maps.filter { OpenMaps.key($0.file) != own }.map { (file: $0.file, root: live[OpenMaps.key($0.file)] ?? $0.root) }
        let places = BranchMover.places(in: maps, matching: query).map { place in
            CommandPalette.Entry(id: place.id, title: place.title, detail: place.detail) { move(ids, to: place) }
        }
        let what = ids.count == 1 ? "“\(String((map.find(ids[0])?.shown ?? "").prefix(30)))”" : "\(ids.count) topics"
        return CommandPalette(entries: here, found: places, placeholder: "Move \(what) to a topic or another map", query: $ui.paletteQuery, highlighted: $ui.paletteRow, close: closePalette)
    }

    private func closePalette() {
        ui.showPalette = false
        ui.moving = nil
        canvasFocused = true
    }

    // MARK: Brain dump

    /// Where a filed thought goes: the selected topic, or the center.
    private var fileTarget: MindNode { ui.selection.flatMap { shown.arranged.find($0) } ?? root }

    private func showInbox() {
        ui.showInbox = true
        ui.inboxFocus += 1
    }

    private func addThought() {
        let text = ui.thought.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        document.apply("Add Thought", undo: undoManager) { $0.addToInbox(MindNode(typed: text)) }
        ui.thought = ""
    }

    private func file(_ id: UUID, under parent: UUID) {
        own(id, parent)
        document.apply("File Thought", undo: undoManager) { _ = $0.reparent(id, under: parent) }
    }

    private func deleteThought(_ id: UUID) {
        if root.find(id) == nil, let s = document.review.about(id) { discard(s.id); return }
        document.apply("Delete Thought", undo: undoManager) { _ = $0.remove(id) }
    }

    private func moveToInbox() {
        if picked.count > 1 {
            let ids = picked
            document.adopt(ids, undo: undoManager)
            let next = shown.parentID(of: ids[0])
            document.apply("Move to Brain Dump", undo: undoManager) { map in
                for id in ids { if let node = map.find(id) { _ = map.remove(id); map.addToInbox(node) } }
            }
            ui.selection = next.flatMap { root.find($0)?.id } ?? root.id
            return
        }
        own(ui.selection)
        guard let id = ui.selection, id != root.id, let node = root.find(id) else { return }
        let parent = root.parentID(of: id)
        document.apply("Move to Brain Dump", undo: undoManager) { _ = $0.remove(id); $0.addToInbox(node) }
        ui.selection = parent
    }

    // MARK: Commands

    /// What AI apps changed between the version before this one and this one. A version is
    /// written a moment after the change, when the map is saved.
    private func aiChanges(_ version: MapVersion) -> String? {
        guard let file = fileURL, let all = ui.versions, let i = all.firstIndex(where: { $0.id == version.id }) else { return nil }
        return AIChangeLog.shared.summary(file, after: i + 1 < all.count ? all[i + 1].date : .distantPast, through: version.date)
    }

    private var fileURL: URL? {
        ui.window.flatMap { NSDocumentController.shared.document(for: $0)?.fileURL }
    }

    private func follow(_ link: MapLink) {
        commitNote()
        MapOpener.follow(link, from: fileURL)
    }

    /// Selects a topic by its place in the file. Search only finds arranged topics and the inbox.
    private func reveal(_ path: [Int]) {
        var node = root
        for i in path {
            guard node.children.indices.contains(i) else { return }
            node = node.children[i]
        }
        if root.arranged.find(node.id) != nil { reveal(node.id); return }
        ui.showInbox = true
        // The panel lists whole thoughts, so a match inside one points to the thought it's in.
        ui.foundThought = root.inbox.first { $0.find(node.id) != nil }?.id
    }

    /// The visible topic right after this one, in the same list.
    private func next(after id: UUID) -> UUID? {
        let map = shown.arranged
        guard let p = map.indexPath(of: id), let last = p.last else { return nil }
        let siblings = map[path: Array(p.dropLast())].children
        return siblings.indices.contains(last + 1) ? siblings[last + 1].id : nil
    }

    private func splitAtCursor() {
        // The field editor asks its delegate, which finishes the edit as a split.
        guard let view = ui.window?.firstResponder as? NSTextView else { return }
        _ = view.delegate?.textView?(view, doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
    }

    private func fold(to level: Int?) {
        document.apply(level == nil ? "Unfold All" : "Fold", undo: undoManager) { $0.fold(toLevel: level) }
        if let id = ui.selection, currentLayout()[id] == nil { ui.selection = root.id }
    }

    private var commands: [MapCommand] {
        let node = ui.editing == nil ? ui.selection.flatMap { shown.find($0) } : nil
        let topic = node.flatMap { $0.id == root.id ? nil : $0 }
        let many = ui.editing == nil && picked.count > 1
        func key(_ k: KeyEquivalent, _ m: EventModifiers = .command) -> KeyboardShortcut { KeyboardShortcut(k, modifiers: m) }
        var list = [
            MapCommand(title: topic?.isDone == nil ? "Make Task" : "Remove Checkbox", group: .edit, key: key("l"),
                       enabled: topic != nil, run: toggleTask),
            MapCommand(title: topic?.isDone == true ? "Mark as Not Done" : "Mark as Done", group: .edit, key: key(.return),
                       enabled: topic?.isDone != nil || many, run: toggleDonePicked),
            MapCommand(title: "Set Due Date…", group: .edit, key: key("l", [.command, .shift]), enabled: topic?.label.isEmpty == false || many, run: askDue),
            MapCommand(title: "Remove Due Date", group: .edit, enabled: topic?.due != nil) { setDue(nil) },
            MapCommand(title: "Move to…", group: .edit, key: key("k", [.command, .shift]), enabled: topic != nil || many, run: openMove),
            MapCommand(title: "Rename Topic", group: .edit, enabled: node != nil) { if let id = ui.selection { startEditing(id) } },
            MapCommand(title: node?.note.isEmpty == false ? "Edit Note" : "Add Note", group: .edit, key: key("n", [.command, .shift]),
                       enabled: node != nil, run: editNote),
            MapCommand(title: "Split Topic at Cursor", group: .branch, key: key(.return, .option),
                       enabled: ui.editing != nil && ui.editing != root.id, run: splitAtCursor),
            MapCommand(title: "Merge with Next Topic", group: .branch, key: key("j"),
                       enabled: topic.flatMap { next(after: $0.id) } != nil) {
                commitNote()
                guard let id = ui.selection else { return }
                own(id, next(after: id))
                document.apply("Merge Topics", undo: undoManager) { $0.mergeWithNext(id) }
            },
            MapCommand(title: "Move Branch to New Map…", group: .branch, enabled: topic != nil && fileURL != nil && suggestions.isEmpty, run: moveToNewMap),
            MapCommand(title: "Connect to Another Topic", group: .connect, key: key("c", [.command, .option]), enabled: node?.label.isEmpty == false) {
                ui.connectFrom = ui.selection
                canvasFocused = true
            },
            MapCommand(title: "Move Topic to Brain Dump", group: .edit, key: key("i", [.command, .shift]),
                       enabled: topic != nil, run: moveToInbox),
            MapCommand(title: "Add Thought", group: .edit, key: key("d", [.command, .shift]), run: showInbox),
            MapCommand(title: ui.showInbox ? "Hide Brain Dump" : "Show Brain Dump", group: .view, key: key("b")) {
                if ui.showInbox { ui.showInbox = false; canvasFocused = true } else { showInbox() }
            },
            MapCommand(title: ui.focusMode ? "Turn Off Focus" : "Focus on Selected Branch", group: .view,
                       key: key("f", [.command, .shift])) { ui.focusMode.toggle() },
        ]
        list += [
            // Copy, Cut and Paste are in the Edit menu, where every app has them.
            MapCommand(title: many ? "Duplicate Topics" : "Duplicate Topic", group: .clipboard, key: key("d"), enabled: topic != nil || many, run: duplicate),
            MapCommand(title: "Paste as List", group: .clipboard, key: key("v", [.command, .shift]), enabled: ui.editing == nil) { paste(TopicClipboard.readList(), as: "Paste as List") },
            MapCommand(title: "Copy Link to Topic", group: .clipboard, key: key("c", [.command, .control]), enabled: node?.label.isEmpty == false && fileURL != nil) { copyLink(forObsidian: false) },
            MapCommand(title: "Copy Obsidian Link to Topic", group: .clipboard, enabled: node?.label.isEmpty == false && fileURL != nil) { copyLink(forObsidian: true) },
            MapCommand(title: "Present Map", group: .present, key: key("p", [.command, .option])) { present(from: nil) },
            MapCommand(title: "Present Selected Branch", group: .present, enabled: topic?.children.isEmpty == false && root.arranged.find(topic!.id) != nil) { present(from: ui.selection) },
            MapCommand(title: "Copy Map as Markdown", group: .clipboard) {
                commitNote()
                TopicClipboard.write(text: MarkdownCodec.serialize(root, frontMatter: document.frontMatter))
            },
            MapCommand(title: "Copy Map as Mermaid", group: .clipboard) { commitNote(); TopicClipboard.write(text: MermaidMap.write(root)) },
            MapCommand(title: "Tasks in All Maps…", group: .find, key: key("t", [.command, .control]), enabled: fileURL != nil) {
                commitNote()
                if let file = fileURL { OpenTasksWindow.shared.show(near: file) }
            },
            MapCommand(title: "Find…", group: .find, key: key("f")) { openFind(replacing: false) },
            MapCommand(title: "Find and Replace…", group: .find, key: key("f", [.command, .option])) { openFind(replacing: true) },
            MapCommand(title: "Find Next", group: .find, key: key("g"), enabled: ui.find != nil) { findNext(1) },
            MapCommand(title: "Find Previous", group: .find, key: key("g", [.command, .shift]), enabled: ui.find != nil) { findNext(-1) },
        ]
        if let node, !node.connections.isEmpty {
            let ids = shown.blockIDs
            for c in node.connections {
                guard let to = ids[c.target], let other = shown.find(to) else { continue }
                // Two topics can share a name. Commands can't.
                let twins = list.filter { $0.title.hasPrefix("Remove Line to “\(other.shown)”") }.count
                let name = twins == 0 ? "“\(other.shown)”" : "“\(other.shown)” (\(twins + 1))"
                list.append(MapCommand(title: "Words on Line to \(name)…", group: .connect) { nameLine(node.id, to: to, c.label) })
                list.append(MapCommand(title: "Remove Line to \(name)", group: .connect) {
                    own(node.id)
                    document.apply("Remove Line", undo: undoManager) { $0.disconnect(node.id, c.target) }
                })
            }
        }
        for (i, (name, link)) in MapLink.names(node?.links ?? []).enumerated() {
            list.append(MapCommand(title: "Open “\(name)”", group: .link,
                                   key: i == 0 ? key("l", [.command, .option]) : nil) { follow(link) })
        }
        for (i, s) in LayoutStyle.allCases.enumerated() {
            list.append(MapCommand(title: "\(s.label) View", group: .view, key: key(KeyEquivalent(Character("\(i + 1)")))) { styleRaw = s.rawValue })
        }
        list.append(MapCommand(title: showsOutline ? "Hide Outline Beside Map" : "Show Outline Beside Map", group: .view, key: key("o", [.command, .option]), run: toggleOutline))
        if let s = reviewed {
            list += [
                MapCommand(title: "Keep Suggestion", group: .review, key: key(.return, [.command, .option])) { keep([s.id]) },
                MapCommand(title: "Discard Suggestion", group: .review, key: key(.delete, [.command, .option])) { discard(s.id) },
                MapCommand(title: "Discard and Say Why…", group: .review) { ui.whyDiscard = "" },
                MapCommand(title: "Show All Suggestions", group: .review, enabled: suggestions.count > 1) { ui.showsReviewList = true },
                MapCommand(title: "Keep All Suggestions", group: .review) { keep(suggestions.map(\.id)) },
                MapCommand(title: "Discard All Suggestions", group: .review) { discard(nil) },
            ]
        }
        list.append(MapCommand(title: "Zoom to Fit", group: .view, run: zoomToFit))
        for level in 1...3 {
            list.append(MapCommand(title: level == 1 ? "Show 1 Level" : "Show \(level) Levels", group: .fold,
                                   key: key(KeyEquivalent(Character("\(level)")), [.command, .option])) { fold(to: level) })
        }
        list.append(MapCommand(title: "Show All Levels", group: .fold, key: key("0", [.command, .option])) { fold(to: nil) })
        for (tag, _) in shown.tagCounts where tag != ui.filter?.onlyTag {
            list.append(MapCommand(title: "Show Only #\(tag)", group: .filter) { ui.filter = TopicFilter(tags: [tag]) })
        }
        for f in filters.filters {
            if f.filter != ui.filter { list.append(MapCommand(title: "Filter: \(f.name)", group: .filter) { ui.filter = f.filter }) }
            list.append(MapCommand(title: "Edit Filter: \(f.name)…", group: .filter) { edit(f) })
        }
        list.append(MapCommand(title: "New Filter…", group: .find) { edit(SavedFilter(filter: ui.filter.flatMap { f in filters.filters.contains { $0.filter == f } ? nil : f } ?? TopicFilter())) })
        list.append(MapCommand(title: "Select Filtered Topics", group: .find, enabled: ui.filter != nil, run: selectFiltered))
        list.append(MapCommand(title: "Turn Off Filter", group: .find, enabled: ui.filter != nil) { ui.filter = nil })
        for t in ThemeLibrary.all where t.id != themeID {
            list.append(MapCommand(title: "Theme: \(t.name)", group: .filter) { themeID = t.id })
        }
        list.append(MapCommand(title: "Version History…", group: .history, enabled: fileURL != nil) {
            commitNote()
            if let file = fileURL { ui.versions = MapVersion.all(of: file) }
        })
        list.append(MapCommand(title: "Print…", group: .print, key: key("p"), run: printMap))
        for f in Exporter.Format.allCases {
            list.append(MapCommand(title: "Export as \(f.label)…", group: .export) { export(f) })
        }
        return list
    }

    private func openPalette() {
        ui.paletteQuery = ""
        ui.paletteRow = 0
        ui.moving = nil
        ui.showPalette = true
    }

    @ViewBuilder private var palette: some View {
        if let ids = ui.moving { movePalette(ids) } else { commandPalette }
    }

    private var commandPalette: some View {
        let actions = commands.filter(\.enabled).map {
            CommandPalette.Entry(id: $0.title, title: $0.title, detail: $0.shortcutText, run: $0.run)
        }
        var topics: [CommandPalette.Entry] = []
        func visit(_ n: MindNode) {
            topics.append(.init(id: n.id.uuidString, title: n.shown, detail: "Go to topic") { reveal(n.id) })
            n.children.forEach(visit)
        }
        if !ui.paletteQuery.isEmpty { visit(shown.arranged) }
        var others: [CommandPalette.Entry] = []
        if ui.paletteQuery.count > 1 {
            let here = fileURL?.standardizedFileURL
            others = MapLibrary.search(ui.paletteQuery, in: index.maps.filter { $0.file.standardizedFileURL != here }).map { hit in
                .init(id: hit.file.path + "\(hit.path)", title: hit.title, detail: hit.file.deletingPathExtension().lastPathComponent) {
                    commitNote()
                    MapOpener.open(hit.file, topic: hit.path)
                }
            }
        }
        return CommandPalette(entries: actions + topics, found: others, query: $ui.paletteQuery, highlighted: $ui.paletteRow, close: closePalette)
    }

    /// Selects a topic, unfolding whatever hides it. A loose thought isn't on the map, so it's
    /// marked in its panel instead.
    private func reveal(_ id: UUID) {
        guard let path = shown.indexPath(of: id) else { return }
        guard shown.arranged.find(id) != nil else {
            ui.showInbox = true
            let thought = shown.inbox.first { $0.find(id) != nil } ?? shown.inbox.first
            DispatchQueue.main.async { ui.foundThought = thought?.id }
            return
        }
        let folded = path.indices.map { shown[path: Array(path.prefix($0))] }.filter(\.collapsed)
        if !folded.isEmpty {
            document.apply("Expand", undo: undoManager) { map in folded.forEach { f in map.update(f.id) { $0.collapsed = false } } }
        }
        DispatchQueue.main.async { ui.selection = id }
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard ui.editing == nil, !ui.showPalette, ui.presentation == nil else { return .ignored }
        let mods = press.modifiers
        let cmd = mods.contains(.command)

        if ui.connectFrom != nil {
            if press.key == .escape { ui.connectFrom = nil; return .handled }
            if press.key == .return, let id = ui.selection { connect(to: id); return .handled }
            // Arrow keys still move the selection. Anything else would change the map.
            guard [.upArrow, .downArrow, .leftArrow, .rightArrow].contains(press.key), mods.isDisjoint(with: [.command]) else { return .handled }
        }

        switch press.key {
        case .tab where mods.isEmpty: addChild(); return .handled
        case .return where mods.isEmpty: addSibling(); return .handled
        case .delete, .deleteForward: deleteSelected(); return .handled
        case .space where mods.isEmpty: toggleFold(ui.selection); return .handled
        case .escape:
            if ui.find != nil { closeFind() } else if ui.filter != nil { ui.filter = nil } else { ui.extra = []; ui.selection = nil }
            return .handled
        case .upArrow where mods.contains(.shift) && !cmd: extend { navigateVertical(-1) }; return .handled
        case .downArrow where mods.contains(.shift) && !cmd: extend { navigateVertical(1) }; return .handled
        case .upArrow: cmd ? moveSelected(-1) : navigateVertical(-1); return .handled
        case .downArrow: cmd ? moveSelected(1) : navigateVertical(1); return .handled
        case .leftArrow: cmd && paneStyle == .board ? moveAcross(-1) : navigateHorizontal(-1); return .handled
        case .rightArrow: cmd && paneStyle == .board ? moveAcross(1) : navigateHorizontal(1); return .handled
        default: break
        }

        if cmd {
            switch press.characters {
            case "=", "+": ui.zoom = clampZoom(ui.zoom * 1.2)
            case "-": ui.zoom = clampZoom(ui.zoom / 1.2)
            case "0": ui.zoom = 1
            case "9": zoomToFit()
            default: return .ignored
            }
            return .handled
        }

        if press.characters == "\u{F705}", let id = ui.selection { startEditing(id); return .handled } // F2

        // Typing a printable character starts editing and replaces the title, like a spreadsheet cell.
        if let id = ui.selection, mods.isDisjoint(with: [.control, .option]),
           let scalar = press.characters.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(scalar),
           !(0xF700...0xF8FF).contains(scalar.value) {
            startEditing(id, text: press.characters)
            return .handled
        }
        return .ignored
    }

    private func navigateHorizontal(_ dir: CGFloat) {
        let layout = currentLayout()
        guard let cur = layout[ui.selection] else { ui.selection = root.id; return }
        if paneStyle.isColumns {
            if dir > 0, cur.hiddenCount > 0 { toggleFold(cur.id) }
            if let next = currentLayout().neighbor(of: cur.id, dir > 0 ? .right : .left) { ui.selection = next }
            return
        }
        func nearestChild(of id: UUID, in l: MindLayout) -> UUID? {
            l.nodes.filter { $0.parent == id && (cur.depth != 0 || $0.side == dir) }
                .min { abs($0.frame.midY - cur.frame.midY) < abs($1.frame.midY - cur.frame.midY) }?.id
        }
        if cur.depth == 0 || cur.side == dir {
            if cur.hiddenCount > 0 {           // stepping into a folded branch unfolds it
                toggleFold(cur.id)
                ui.selection = nearestChild(of: cur.id, in: currentLayout()) ?? cur.id
            } else if let next = nearestChild(of: cur.id, in: layout) {
                ui.selection = next
            }
        } else {
            ui.selection = cur.parent
        }
    }

    private func navigateVertical(_ dir: CGFloat) {
        let layout = currentLayout()
        guard let cur = layout[ui.selection] else { ui.selection = root.id; return }
        if paneStyle.isColumns {
            if let next = layout.neighbor(of: cur.id, dir > 0 ? .down : .up) { ui.selection = next }
            return
        }
        guard cur.depth > 0 else { return }
        let siblings = layout.nodes.filter { $0.parent == cur.parent && $0.side == cur.side }
            .sorted { $0.frame.midY < $1.frame.midY }
        if let i = siblings.firstIndex(where: { $0.id == cur.id }), siblings.indices.contains(i + Int(dir)) {
            ui.selection = siblings[i + Int(dir)].id
            return
        }
        // No sibling that way: jump to the visually nearest topic on the same side.
        let candidates = layout.nodes.filter {
            $0.side == cur.side && $0.id != cur.id && ($0.frame.midY - cur.frame.midY) * dir > 1
        }
        if let best = candidates.min(by: { score($0, cur) < score($1, cur) }) { ui.selection = best.id }
    }

    private func score(_ n: LaidOutNode, _ cur: LaidOutNode) -> CGFloat {
        abs(n.frame.midY - cur.frame.midY) + 2 * abs(n.frame.midX - cur.frame.midX)
    }

    // MARK: Zoom & export

    private func clampZoom(_ z: CGFloat) -> CGFloat { min(max(z, 0.25), 3) }

    private func zoomToFit() {
        let size = currentLayout().size
        guard size.width > 0, ui.viewport.width > 0 else { return }
        ui.zoom = clampZoom(min((ui.viewport.width - 20) / size.width, (ui.viewport.height - 20) / size.height, 1.5))
    }

    private func printMap() {
        commitNote()
        guard let page = Exporter.printout(root.arranged, style: style, themeID: themeID, filters: filters.filters),
              let job = Exporter.printOperation(page) else {
            NSLog("Mindmap Markdown: couldn't prepare the map for printing")
            NSSound.beep()
            return
        }
        job.jobTitle = root.shown
        if let window = ui.window { job.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { job.run() }
    }

    private func export(_ format: Exporter.Format) {
        guard let data = Exporter.data(format, document: root,
                                       layout: MindLayout(root: root.arranged, style: style, look: theme.look), theme: theme, tints: tints) else {
            NSLog("Mindmap Markdown: couldn't export as \(format.rawValue)")
            NSSound.beep()
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        let name = FileNameSync.sanitized(root.shown)
        panel.nameFieldStringValue = "\(name.isEmpty ? "Mind Map" : name).\(format.rawValue)"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url) } catch { NSAlert(error: error).runModal() }
        }
    }

    // MARK: Chrome

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { ui.showInbox ? (ui.showInbox = false) : showInbox() } label: { Label("Brain Dump", systemImage: "tray") }
                .help(root.inbox.isEmpty ? "Brain dump (⌘B)" : "Brain dump, \(root.inbox.count) to arrange (⌘B)")
            Button(action: addChild) { Label("Add Child", systemImage: "arrow.turn.down.right") }
                .help("Add child topic (Tab)")
            Button(action: addSibling) { Label("Add Sibling", systemImage: "plus") }
                .help("Add sibling topic (Return)")
            Button(action: deleteSelected) { Label("Delete", systemImage: "trash") }
                .help("Delete topic (⌫)")
                .disabled(ui.selection == nil || ui.selection == root.id)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $ui.focusMode) { Label("Focus", systemImage: "scope") }
                .help("Fade everything outside the selected branch (⇧⌘F)")
            Menu {
                Picker("Filter", selection: $ui.filter) {
                    Text("All topics").tag(TopicFilter?.none)
                    ForEach(filters.filters) { Text($0.name).tag(Optional($0.filter)) }
                }
                .pickerStyle(.inline).labelsHidden()
                Button("New Filter…") { edit(SavedFilter()) }
                if !filters.filters.isEmpty {
                    Menu("Edit") { ForEach(filters.filters) { f in Button(f.name + "…") { edit(f) } } }
                    if filters.filters.filter({ $0.tint != nil }).count > 1 {
                        Menu("Color First") { ForEach(filters.filters.dropFirst()) { f in Button(f.name) { filters.move(f.id, by: -1) } } }
                    }
                }
                Divider()
                let tags = shown.tagCounts
                if tags.isEmpty { Text("Type #tag in a topic to filter by it") }
                Picker("Tag", selection: $ui.filter) {
                    ForEach(tags, id: \.tag) { Text("#\($0.tag) (\($0.count))").tag(Optional(TopicFilter(tags: [$0.tag]))) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                Label("Filter", systemImage: ui.filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .help("Show only some topics, by tag, task or words")

            Menu {
                Picker("Theme", selection: $themeID) {
                    ForEach(ThemeLibrary.all) { t in Text(t.name).tag(t.id) }
                }
                .pickerStyle(.inline)
                Picker("View", selection: $styleRaw) {
                    ForEach(LayoutStyle.allCases) { s in Label(s.label, systemImage: s.icon).tag(s.rawValue) }
                }
                .pickerStyle(.inline)
                Toggle("Outline Beside Map", isOn: Binding(get: { showsOutline }, set: { if $0 != showsOutline { toggleOutline() } }))
                Divider()
                Toggle("Name File After Central Topic", isOn: $nameFileAfterRoot)
                TopBarToggle()
                Toggle("Show Shortcut Hints", isOn: $showHints)
            } label: {
                Label("Style", systemImage: "paintpalette")
            }
            .help("Theme and view")

            ControlGroup {
                Button { ui.zoom = clampZoom(ui.zoom / 1.2) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                Button { zoomToFit() } label: { Text("\(Int((ui.zoom * 100).rounded()))%").monospacedDigit() }
                    .help("Zoom to fit (⌘9) · ⌘0 for 100%")
                Button { ui.zoom = clampZoom(ui.zoom * 1.2) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
            }

            Menu {
                ForEach(Exporter.Format.allCases, id: \.self) { f in Button("\(f.label)…") { export(f) } }
            } label: { Label("Export", systemImage: "square.and.arrow.up") }
                .help("Export as an image, PDF or OPML outline")
            Button { ui.side == .note ? closeSide() : editNote() } label: { Label("Note", systemImage: "note.text") }
                .help("Show the note for the selected topic (⇧⌘N)")
            Button { if ui.side == .source { closeSide() } else { commitNote(); ui.side = .source } } label: { Label("Markdown", systemImage: "doc.plaintext") }
                .help("Show the Markdown that gets saved")
        }
    }

    private var hintBar: some View {
        HStack(spacing: 14) {
            hint("Tab", "child"); hint("↩", "sibling"); hint("type", "rename")
            hint("Space", "fold"); hint("⌘↑↓", "reorder"); hint("⌘L", "task"); hint("⌘K", "commands")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
        .allowsHitTesting(false)
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            Text(what).foregroundStyle(.secondary)
        }
    }
}

/// Puts each view at the place it asks for.
private struct PlacedLayout: Layout {
    struct Place: LayoutValueKey { static let defaultValue = CGRect.zero }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let place = view[Place.self]
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}

struct SourcePanel: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Markdown").font(.headline)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown, forType: .string)
                }
            }
            .padding(12)
            Divider()
            ScrollView {
                Text(markdown)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
    }
}

/// Transient editor state. (A class instead of `@State` vars: the macOS 27 SDK implements
/// `@State` as a macro whose plugin ships only with full Xcode, not the Command Line Tools.)
final class EditorUIState: ObservableObject {
    @Published var selection: UUID?
    /// More topics selected together with `selection`.
    @Published var extra: Set<UUID> = []
    /// The next change of `selection` keeps `extra`.
    var keepsExtra = false
    /// The find bar, while it's open.
    @Published var find: FindState?
    @Published var findFocus = 0
    @Published var editing: UUID?
    @Published var editText = ""
    @Published var editSelectAll = true
    @Published var editIsNew = false
    var rootWithNew: MindNode?
    var rootBeforeNew: MindNode?
    /// Topics an AI app just changed.
    @Published var marked: Set<UUID> = []
    /// A topic to select.
    @Published var revealRequest: UUID?
    @Published var showsReviewList = false
    @Published var whyDiscard: String?
    /// The suggestion the review bar shows.
    @Published var reviewing: UUID?
    /// The parts of the window that show the map: the map itself, and the outline next to it.
    enum Pane { case map, outline }
    /// The one used last.
    @Published var pane = Pane.map
    /// The one with the rename box.
    @Published var editingPane = Pane.map
    @Published var zooms: [Pane: CGFloat] = [:]
    var zoom: CGFloat { get { zooms[pane] ?? 1 } set { zooms[pane] = newValue } }
    @Published var pinchBase: CGFloat?
    @Published var drag: DragState?
    @Published var dropTarget: UUID?
    enum Side { case note, source }
    @Published var side: Side?
    @Published var noteDraft = ""
    /// Earlier versions, while the history window is open.
    @Published var versions: [MapVersion]?
    @Published var noteFocus = 0
    var noteTopic: UUID?
    /// Runs while typed text is waiting to be stored.
    var noteTimer: Timer?
    var noteIsPending: Bool { noteTimer != nil }
    var commitNote: (() -> Void)?
    @Published var showInbox = false
    @Published var inboxFocus = 0
    @Published var thought = ""
    /// A thought that search led to, marked in the panel.
    @Published var foundThought: UUID?
    /// The topic a new line starts from, while the person picks the other end.
    @Published var connectFrom: UUID?
    @Published var focusMode = false
    @Published var presentation: Presentation?
    let stage = Stage()
    /// Where a dragged card would land on the board.
    @Published var slot: ContentView.Slot?
    @Published var filter: TopicFilter?
    /// Leaves topics the filter doesn't find off the map, instead of fading them.
    @Published var hidesOthers = false
    /// The filter being made or changed.
    @Published var filterDraft: SavedFilter?
    @Published var filterTags = ""
    @Published var showPalette = false
    @Published var paletteQuery = ""
    @Published var paletteRow = 0
    /// The topics to move, while the palette asks where to.
    @Published var moving: [UUID]?
    var didOpen = false
    @Published var viewports: [Pane: CGSize] = [:]
    var viewport: CGSize { viewports[pane] ?? .zero }
    /// Where the map's corner is in each pane, which changes with scrolling.
    var origins: [Pane: CGPoint] = [:]
    weak var window: NSWindow?
    let chrome = ChromeAutoHider()
}
