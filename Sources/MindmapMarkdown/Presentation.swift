import SwiftUI

/// A topic to show, with what's under it. Its note is for the person talking.
struct Slide: Equatable, Identifiable {
    let map: MindNode          // the topic as the center of its own small map
    let above: [String]
    /// The topic's own note, then those of the topics on this slide that have no slide of their own.
    let note: String
    var id: UUID { map.id }
    var title: String { map.shown }
    /// The map for people to look at: no signs of notes, and no checkbox on the title.
    var picture: MindNode {
        func clean(_ n: MindNode) -> MindNode { var out = n; out.note = ""; out.children = n.children.map(clean); return out }
        var out = clean(map)
        out.setDone(nil)
        return out
    }

    /// How many levels under its topic a slide shows.
    static let levels = 2

    /// The whole map first, then each main branch. A topic with more under it than fits on its
    /// parent's slide gets one of its own.
    static func all(_ root: MindNode, from start: UUID? = nil) -> [Slide] {
        func height(_ n: MindNode) -> Int { n.children.isEmpty ? 0 : 1 + (n.children.map(height).max() ?? 0) }
        func cut(_ n: MindNode, _ levels: Int) -> MindNode {
            var out = n
            out.collapsed = levels == 0 && !n.children.isEmpty        // shows how many are left out
            if levels > 0 { out.children = n.children.map { cut($0, levels - 1) } }
            return out
        }
        var slides: [Slide] = []
        func add(_ n: MindNode, _ above: [String], isTop: Bool) {
            func hasOwn(_ child: MindNode) -> Bool { (isTop && (!child.children.isEmpty || !child.note.isEmpty)) || height(child) >= levels }
            var notes = n.note.isEmpty ? [] : [n.note]
            func collect(_ t: MindNode) {
                if !t.note.isEmpty { notes.append("\(t.shown): \(t.note)") }
                t.children.forEach(collect)
            }
            n.children.filter { !hasOwn($0) }.forEach(collect)
            slides.append(Slide(map: cut(n, isTop && !n.children.isEmpty && height(n) > 1 ? 1 : levels), above: above, note: notes.joined(separator: "\n\n")))
            for child in n.children where hasOwn(child) {
                add(child, above + [n.shown], isTop: false)
            }
        }
        let map = root.arranged
        guard let start, start != map.id, let path = map.indexPath(of: start) else { add(map, [], isTop: true); return slides }
        add(map[path: path], path.indices.map { map[path: Array(path.prefix($0))].shown }, isTop: true)
        return slides
    }
}

@MainActor final class Presentation: ObservableObject {
    let slides: [Slide]
    let started = Date()
    @Published private(set) var place = 0
    @Published var showsNotes = false

    init(_ slides: [Slide]) { self.slides = slides }

    var slide: Slide { slides[place] }
    var next: Slide? { slides.indices.contains(place + 1) ? slides[place + 1] : nil }

    func go(to new: Int) { place = min(max(new, 0), slides.count - 1) }

    /// Returns false for keys that mean nothing here, and calls `end` for the one that ends it.
    func handle(_ key: KeyEquivalent, end: () -> Void) -> Bool {
        switch key {
        case .rightArrow, .downArrow, .space, .return, .pageDown: go(to: place + 1)
        case .leftArrow, .upArrow, .delete, .pageUp: go(to: place - 1)
        case .home: go(to: 0)
        case .end: go(to: slides.count - 1)
        case .escape: end()
        case "n", "N": showsNotes.toggle()
        default: return false
        }
        return true
    }
}

struct PresentationView: View {
    @ObservedObject var show: Presentation
    let theme: Theme
    var tints: [UUID: Color] = [:]
    let end: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            slide.id(show.slide.id).transition(.opacity)
            if show.showsNotes, !show.slide.note.isEmpty {
                ScrollView { Text(show.slide.note).font(.title3).foregroundStyle(theme.text).frame(maxWidth: 900, alignment: .leading).padding(20) }
                    .frame(maxWidth: .infinity, maxHeight: 170)
                    .background(theme.line.opacity(0.35))
            }
            HStack {
                Text(show.slide.above.joined(separator: " › ")).lineLimit(1)
                Spacer()
                Text("\(show.place + 1) of \(show.slides.count)").monospacedDigit()
            }
            .font(.callout).foregroundStyle(theme.muted).padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: theme.background, startPoint: .top, endPoint: .bottom))
        .contentShape(Rectangle())
        .onTapGesture { show.go(to: show.place + 1) }
        .focusable().focused($isFocused).focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { show.handle($0.key, end: end) ? .handled : .ignored }
        .onExitCommand(perform: end)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: show.place)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .accessibilityElement(children: .contain)
    }

    private var slide: some View {
        GeometryReader { space in
            let layout = MindLayout(root: show.slide.picture, style: show.slide.above.isEmpty ? .balanced : .right, look: theme.look)
            // The map's own margin is for scrolling. A slide needs less.
            let trim = MindLayout.padding - 40
            let scale = min((space.size.width) / (layout.size.width - trim * 2), (space.size.height) / (layout.size.height - trim * 2), 2.6)
            // Drawn at its final size, because enlarging the map would blur the words.
            if let picture = Self.picture(MapCanvas(layout: layout, theme: theme, tints: tints), layout.size, max(scale, 0.05)) {
                Image(decorative: picture, scale: 1).resizable()
                    .frame(width: layout.size.width * max(scale, 0.05), height: layout.size.height * max(scale, 0.05))
                    .frame(width: space.size.width, height: space.size.height)
            }
        }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(([show.slide.title] + show.slide.map.children.map(\.shown)).joined(separator: ", "))
    }

    private static func picture(_ canvas: MapCanvas, _ size: CGSize, _ scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: canvas.environment(\.colorScheme, canvas.theme.isDark ? .dark : .light))
        let screen = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        renderer.scale = min(scale * screen, 8000 / max(size.width, size.height))
        return renderer.cgImage
    }
}

/// For the person talking: the note, what comes next, and the time. Shown on the other display.
struct SpeakerView: View {
    @ObservedObject var show: Presentation

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(show.place + 1) of \(show.slides.count)")
                Spacer()
                TimelineView(.periodic(from: show.started, by: 1)) { now in
                    Text(Self.time(now.date.timeIntervalSince(show.started)))
                }
            }
            .font(.title2).monospacedDigit().foregroundStyle(.secondary)
            Text(show.slide.title).font(.largeTitle.weight(.semibold))
            ScrollView {
                Text(show.slide.note.isEmpty ? "No note" : show.slide.note).font(.title)
                    .foregroundStyle(show.slide.note.isEmpty ? .secondary : .primary).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(show.next.map { "Next: \($0.title)" } ?? "This is the last one").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Back") { show.go(to: show.place - 1) }.disabled(show.place == 0)
                Button("Next") { show.go(to: show.place + 1) }.disabled(show.next == nil)
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 320)
    }

    static func time(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

/// The window around a presentation: full screen while it runs, and notes on a second display.
@MainActor final class Stage {
    private var notes: NSWindow?
    private var wentFullScreen = false

    nonisolated init() {}

    func open(_ show: Presentation, in window: NSWindow?) {
        guard let window, window.isVisible else { return }
        if !window.styleMask.contains(.fullScreen) { wentFullScreen = true; window.toggleFullScreen(nil) }
        guard let other = NSScreen.screens.first(where: { $0 != window.screen }) else { return }
        let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Speaker Notes"
        panel.contentView = NSHostingView(rootView: SpeakerView(show: show))
        panel.setFrameOrigin(CGPoint(x: other.visibleFrame.midX - panel.frame.width / 2, y: other.visibleFrame.midY - panel.frame.height / 2))
        panel.orderFront(nil)
        notes = panel
    }

    func close(_ window: NSWindow?) {
        notes?.close()
        notes = nil
        if wentFullScreen, let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        wentFullScreen = false
    }
}
