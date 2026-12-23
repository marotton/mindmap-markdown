import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Adds a thought to the brain dump of one chosen map, from any app.
enum Capture {
    static let fileKey = "captureFile"
    static let hotKeyKey = "captureHotKey"

    static var file: URL? {
        UserDefaults.standard.string(forKey: fileKey).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    /// Adds to a map that isn't open.
    static func add(_ thought: String, toFile file: URL) throws {
        do { try MapStore.update(file) { $0.addToInbox(MindNode(typed: oneLine(thought))) } }
        catch MapStore.Failure.missing(let name) { throw Missing(name: name) }
    }

    struct Missing: LocalizedError {
        let name: String
        var errorDescription: String? { "“\(name)” can’t be found. Choose another map in Settings." }
    }

    /// Adds to the map's window if it's open, so the two can't overwrite each other.
    @MainActor static func add(_ thought: String, to file: URL) async throws {
        if let open = OpenMaps.find(file) {
            open.document.apply("Add Thought", undo: open.undo) { $0.addToInbox(MindNode(typed: oneLine(thought))) }
            return
        }
        try await Task.detached(priority: .userInitiated) { try add(thought, toFile: file) }.value
        // The map may have been opened from the old file while this was being written. Look now,
        // and once more after a window that was still opening has had time to appear.
        Task {
            for wait in [0, 1.5] {
                try? await Task.sleep(for: .seconds(wait))
                if let open = OpenMaps.find(file) { addIfMissing(thought, to: open.document, undo: open.undo) }
            }
        }
    }

    @MainActor static func addIfMissing(_ thought: String, to document: MindMapDocument, undo: UndoManager?) {
        let title = MindNode(typed: oneLine(thought)).title
        func has(_ n: MindNode) -> Bool { n.title == title || n.children.contains(where: has) }
        guard !has(document.root) else { return }
        document.apply("Add Thought", undo: undo) { $0.addToInbox(MindNode(title: title)) }
    }

    static func oneLine(_ s: String) -> String { s.split(whereSeparator: \.isNewline).joined(separator: " ") }

    // MARK: Choosing the map

    @MainActor static func chooseExisting() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.message = "Choose the map that collects your thoughts."
        panel.prompt = "Use This Map"
        panel.allowedContentTypes = [.markdownText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard MapLibrary.isMap(url) else {
            let alert = NSAlert()
            alert.messageText = "“\(url.lastPathComponent)” isn’t a mind map."
            alert.informativeText = "Choose a file marked “type: mindmap”, or make a new map."
            alert.runModal()
            return
        }
        UserDefaults.standard.set(url.path, forKey: fileKey)
    }

    @MainActor static func chooseNew() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.message = "Make a map that collects your thoughts."
        panel.allowedContentTypes = [.markdownText]
        panel.nameFieldStringValue = "Thoughts.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !MapOpener.isOpen(url) else { return }
        do {
            // The panel has already asked before replacing a file.
            let map = MindNode(title: url.deletingPathExtension().lastPathComponent)
            try Data(MarkdownCodec.serialize(map).utf8).write(to: url, options: .atomic)
            UserDefaults.standard.set(url.path, forKey: fileKey)
        } catch { NSAlert(error: error).runModal() }
    }
}

/// A shortcut that works while other apps are in front. It needs no special permission.
@MainActor final class CaptureHotKey: ObservableObject {
    enum Choice: String, CaseIterable, Identifiable {
        case space, t, off
        var id: String { rawValue }
        var label: String { self == .off ? "Off" : self == .t ? "⌃⌥⌘T" : "⌃⌥⌘Space" }
        fileprivate var code: UInt32? { self == .off ? nil : UInt32(self == .t ? kVK_ANSI_T : kVK_Space) }
    }

    static let shared = CaptureHotKey()
    /// True when another app already uses the shortcut.
    @Published private(set) var isTaken = false
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func update() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        isTaken = false
        let choice = UserDefaults.standard.string(forKey: Capture.hotKeyKey).flatMap(Choice.init) ?? .space
        guard let code = choice.code else { return }
        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { CapturePanel.shared.toggle() } }
                return noErr
            }, 1, &pressed, nil, &handler)
        }
        let status = RegisterEventHotKey(code, UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x4D4D4150, id: 1),
                                         GetApplicationEventTarget(), 0, &hotKey)
        isTaken = status != noErr
        if isTaken { NSLog("Mindmap Markdown: capture shortcut \(choice.label) is not available (\(status))") }
    }
}

/// The small window that takes a thought. It gets the keyboard without bringing the app forward.
@MainActor final class CapturePanel: ObservableObject {
    static let shared = CapturePanel()

    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

    @Published var text = ""
    @Published var problem: String?
    @Published var focus = 0
    private var panel: NSPanel?

    func toggle() { panel?.isVisible == true ? close() : show() }

    private func show() {
        problem = nil
        if panel == nil {
            let p = Panel(contentRect: CGRect(x: 0, y: 0, width: 520, height: 100), styleMask: [.nonactivatingPanel, .borderless],
                          backing: .buffered, defer: true)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.contentViewController = NSHostingController(rootView: CaptureView(state: self))
            panel = p
        }
        guard let panel else { return }
        panel.layoutIfNeeded()
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameTopLeftPoint(CGPoint(x: screen.midX - panel.frame.width / 2, y: screen.maxY - screen.height * 0.22))
        panel.makeKeyAndOrderFront(nil)
        focus += 1
    }

    func close() { panel?.orderOut(nil) }

    private var isSaving = false

    /// The text is cleared only once it's stored. Anything typed meanwhile stays, with the panel.
    func submit() async {
        let thought = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSaving, !thought.isEmpty, let file = Capture.file else { return }
        isSaving = true          // a second Return must not store it twice
        defer { isSaving = false }
        do {
            try await Capture.add(thought, to: file)
            problem = nil
            guard text.trimmingCharacters(in: .whitespacesAndNewlines) == thought else { return }
            text = ""
            close()
        } catch {
            NSLog("Mindmap Markdown: capture failed: \(error.localizedDescription)")
            problem = error.localizedDescription
        }
    }
}

struct CaptureView: View {
    @ObservedObject var state: CapturePanel
    @AppStorage(Capture.fileKey) private var path = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if path.isEmpty {
                Text("Choose the map that collects your thoughts.")
                CaptureMapButtons()
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down").foregroundStyle(.secondary)
                    CommandField(text: $state.text, placeholder: "Add a thought", focusRequest: state.focus,
                                 onSubmit: { Task { await state.submit() } }, onCancel: state.close)
                        .frame(height: 22)
                    Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 150, alignment: .trailing)
                }
                if let problem = state.problem {
                    Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(width: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }
}

struct CaptureMapButtons: View {
    var body: some View {
        HStack {
            Button("New Map…") { Capture.chooseNew() }
            Button("Choose Map…") { Capture.chooseExisting() }
        }
    }
}
