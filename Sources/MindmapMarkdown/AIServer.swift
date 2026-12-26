import AppKit
import SwiftUI

/// Accepts the helper program's connections on a private socket, only while AI access is on.
@MainActor final class AIServer: ObservableObject {
    static let shared = AIServer(path: NSHomeDirectory() + "/Library/Application Support/Mindmap Markdown/ai.sock")

    /// Names of the AI apps connected now, for Settings.
    @Published private(set) var clients: [String] = []
    @Published private(set) var problem: String?
    private(set) var tools: AITools
    private let path: String
    private var listener: SocketListener?
    private var sessions: [ObjectIdentifier: MCPSession] = [:]
    private var mapCheck: Timer?

    init(path: String, tools: AITools? = nil) {
        self.path = path
        self.tools = tools ?? AITools()
    }

    /// Call at launch and after any AI setting changes.
    func update() {
        if tools.access().isEnabled {
            saveStartAnswers()          // first, so a helper that connects can see what's different
            start()
        } else {
            stop()
            unlink(startAnswersPath)
        }
        sessions.values.forEach { $0.settingsChanged() }
    }

    /// Beside the socket. The helper answers from it while the app isn't open.
    private var startAnswersPath: String { (path as NSString).deletingLastPathComponent + "/ai-start.json" }

    /// Only the same person may read it: it has their instructions for AI apps.
    private func saveStartAnswers() {
        let new = startAnswersPath + ".new", files = FileManager.default
        do {
            let data = try JSONSerialization.data(withJSONObject: MCPSession.startAnswers(tools: tools), options: [.sortedKeys, .withoutEscapingSlashes])
            guard data != files.contents(atPath: startAnswersPath) else { return }
            try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            unlink(new)
            guard files.createFile(atPath: new, contents: data, attributes: [.posixPermissions: 0o600]), rename(new, startAnswersPath) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            // Without it the helper opens the app to answer, so old answers must not stay.
            unlink(startAnswersPath)
            NSLog("Mindmap Markdown: the answers for AI apps couldn't be saved: \(error.localizedDescription)")
        }
    }

    private func start() {
        guard listener == nil else { return }
        do {
            let new = try SocketListener(path: path)
            new.onOpen = { [weak self] connection in
                guard let self else { return }
                sessions[ObjectIdentifier(connection)] = MCPSession(tools: tools) { connection.send($0) }
                refreshClients()
            }
            new.onLine = { [weak self] connection, line in
                self?.sessions[ObjectIdentifier(connection)]?.receive(line)
                self?.refreshClients()
            }
            new.onClose = { [weak self] connection in
                self?.sessions.removeValue(forKey: ObjectIdentifier(connection))?.close()
                self?.refreshClients()
            }
            listener = new
            // Maps come and go in Finder and through sync too, so nothing else says when to look.
            mapCheck = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sessions.values.forEach { $0.checkMaps() } }
            }
            mapCheck?.tolerance = 5
            problem = nil
            NSLog("Mindmap Markdown: AI access is on")
        } catch {
            problem = error.localizedDescription
            NSLog("Mindmap Markdown: AI access couldn't start: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard let listener else { return }
        listener.close()
        self.listener = nil
        mapCheck?.invalidate()
        mapCheck = nil
        sessions.values.forEach { $0.close() }
        sessions = [:]
        refreshClients()
        NSLog("Mindmap Markdown: AI access is off")
    }

    private func refreshClients() {
        let now = sessions.values.map(\.clientName).sorted()
        if now != clients { clients = now }
    }

    // MARK: Setup

    /// The helper program that AI apps start.
    static var helper: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/mindmap-mcp").path }

    static var claudeCommand: String { "claude mcp add --scope user mindmap -- '\(helper.replacingOccurrences(of: "'", with: "'\\''"))'" }

    static var codexCommand: String { "codex mcp add mindmap -- '\(helper.replacingOccurrences(of: "'", with: "'\\''"))'" }

    static var settingsJSON: String {
        let json: JSON = ["mcpServers": ["mindmap": ["command": helper]]]
        let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// A Unix socket that only the same person's programs can use.
final class SocketListener: @unchecked Sendable {
    enum Failure: LocalizedError {
        case pathTooLong, inUse, system(String)
        var errorDescription: String? {
            switch self {
            case .pathTooLong: return "The path to the app's support folder is too long."
            case .inUse: return "Another copy of Mindmap Markdown is already connected to AI apps."
            case .system(let step): return "AI access couldn't start (\(step): \(String(cString: strerror(errno))))."
            }
        }
    }

    final class Connection: @unchecked Sendable {
        fileprivate let fd: Int32
        fileprivate var source: DispatchSourceRead?
        fileprivate var pending = Data()
        private let writer = DispatchQueue(label: "mindmap.ai.write")
        /// Used only on `writer`. The number can belong to another file as soon as it's closed.
        private var isClosed = false
        fileprivate init(_ fd: Int32) { self.fd = fd }

        func send(_ data: Data) {
            writer.async { [self] in
                guard !isClosed else { return }
                data.withUnsafeBytes { raw in
                    var sent = 0
                    while sent < raw.count {
                        let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                        if n < 0 && errno == EINTR { continue }
                        if n <= 0 { return }
                        sent += n
                    }
                }
            }
        }

        /// Lets answers that are already queued go out first.
        fileprivate func finish() {
            writer.async { [self] in
                guard !isClosed else { return }
                isClosed = true
                Darwin.close(fd)
            }
        }
    }

    /// Called on the main thread, in order.
    var onOpen: @MainActor (Connection) -> Void = { _ in }
    var onLine: @MainActor (Connection, Data) -> Void = { _, _ in }
    var onClose: @MainActor (Connection) -> Void = { _ in }

    private static let longestLine = 16 << 20
    private let queue = DispatchQueue(label: "mindmap.ai.socket")
    private let path: String
    private let fd: Int32
    private var source: DispatchSourceRead?
    private var connections: [Connection] = []

    init(path: String) throws {
        self.path = path
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        func with(_ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
            withUnsafePointer(to: &address) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
        }
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        // A socket left by a crash is replaced. One that answers belongs to another copy.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        let isLive = with { connect(probe, $0, $1) } == 0
        Darwin.close(probe)
        if isLive { throw Failure.inUse }
        unlink(path)

        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.system("socket") }
        // Nobody else may connect, not even in the moment before the permissions are set.
        let mask = umask(0o177)
        let bound = with { bind(fd, $0, $1) }
        umask(mask)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let failure = Failure.system("listen")
            Darwin.close(fd)
            throw failure
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.accept() }
        source.setCancelHandler { [fd] in Darwin.close(fd) }
        self.source = source
        source.resume()
    }

    private func accept() {
        let client = Darwin.accept(fd, nil, nil)
        guard client >= 0 else { return }
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(client, &user, &group) == 0, user == getuid(), connections.count < 20 else { Darwin.close(client); return }
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let connection = Connection(client)
        connections.append(connection)
        tell { self.onOpen(connection) }
        let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
        source.setEventHandler { [weak self] in self?.read(connection) }
        source.setCancelHandler { connection.finish() }        // not before it has stopped reading
        connection.source = source
        source.resume()
    }

    private func read(_ connection: Connection) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let n = Darwin.read(connection.fd, &buffer, buffer.count)
        if n < 0 && (errno == EINTR || errno == EAGAIN) { return }
        guard n > 0 else { drop(connection); return }
        connection.pending.append(contentsOf: buffer[0..<n])
        while let end = connection.pending.firstIndex(of: 10) {
            let line = Data(connection.pending[..<end])
            connection.pending = Data(connection.pending[(end + 1)...])
            if !line.isEmpty { tell { self.onLine(connection, line) } }
        }
        if connection.pending.count > Self.longestLine { drop(connection) }
    }

    private func drop(_ connection: Connection) {
        guard connection.source != nil else { return }
        connection.source?.cancel()
        connection.source = nil
        connections.removeAll { $0 === connection }
        tell { self.onClose(connection) }
    }

    private func tell(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    func close() {
        unlink(path)
        queue.async { [self] in
            connections.forEach(drop)
            source?.cancel()
            source = nil
        }
    }
}

/// Asks the person before an AI app changes something. It floats above other apps without
/// taking the keyboard, and no answer means no.
@MainActor final class ApprovalPanel: ObservableObject {
    static let shared = ApprovalPanel()

    struct Item: Identifiable { let id = UUID(); let question: AITools.Question; let answer: (Bool) -> Void }

    @Published private(set) var waiting: [Item] = []
    private var panel: NSPanel?
    /// Off in tests.
    var showsWindow = true
    /// How long a question waits. Codex stops waiting for an answer after 60 seconds, and a yes
    /// that comes later than that would make a change nobody expects anymore.
    static let patience: TimeInterval = 50

    func ask(_ question: AITools.Question) async -> Bool {
        let box = AnswerBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                let item = Item(question: question) { box.finish($0) }
                box.start(done) { [weak self] in self?.waiting.removeAll { $0.id == item.id }; self?.refresh() }
                waiting.append(item)
                refresh()
                DispatchQueue.main.asyncAfter(deadline: .now() + ApprovalPanel.patience) { MainActor.assumeIsolated { box.finish(false) } }
            }
        } onCancel: { Task { @MainActor in box.finish(false) } }
    }

    /// Makes sure each question is answered exactly once.
    @MainActor private final class AnswerBox {
        private var done: CheckedContinuation<Bool, Never>?
        private var cleanUp: () -> Void = {}
        private var early: Bool?
        func start(_ done: CheckedContinuation<Bool, Never>, cleanUp: @escaping () -> Void) {
            if let early { done.resume(returning: early); return }
            self.done = done
            self.cleanUp = cleanUp
        }
        func finish(_ answer: Bool) {
            guard let done else { if early == nil { early = false }; return }
            self.done = nil
            cleanUp()
            done.resume(returning: answer)
        }
    }

    private func refresh() {
        guard showsWindow else { return }
        guard !waiting.isEmpty else { panel?.orderOut(nil); return }
        if panel == nil {
            let p = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 420, height: 200), styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: true)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.contentViewController = NSHostingController(rootView: ApprovalView(state: self))
            panel = p
        }
        guard let panel else { return }
        panel.layoutIfNeeded()
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameTopLeftPoint(CGPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - 16))
        panel.orderFrontRegardless()
        NSApplication.shared.requestUserAttention(.informationalRequest)
    }
}

struct ApprovalView: View {
    @ObservedObject var state: ApprovalPanel

    var body: some View {
        if let item = state.waiting.first { ApprovalCard(question: item.question, more: state.waiting.count - 1, answer: item.answer) }
    }
}

struct ApprovalCard: View {
    let question: AITools.Question
    let more: Int
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("“\(question.client)” wants to \(question.summary)").font(.headline).fixedSize(horizontal: false, vertical: true)
            if !question.details.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(question.details.prefix(6).enumerated()), id: \.offset) { _, line in Text(line).lineLimit(2) }
                    if question.details.count > 6 { Text("and \(question.details.count - 6) more") }
                }
                .foregroundStyle(.secondary)
            }
            HStack {
                if more > 0 { Text("\(more) more waiting").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Don’t Allow") { answer(false) }
                Button("Allow") { answer(true) }
            }
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }
}

/// The AI Access tab in Settings.
struct AISettingsView: View {
    @AppStorage(AIAccess.enabledKey) private var isEnabled = false
    @AppStorage(AIAccess.askKey) private var ask = AIAccess.Ask.removing
    @AppStorage(AIAccess.folderKey) private var folder = ""
    @AppStorage(AIAccess.showChangesKey) private var showsChanges = true
    @AppStorage(AIAccess.Ability.show.key) private var canShow = true
    @AppStorage(AIAccess.reviewKey) private var reviews = true
    @AppStorage(AIAccess.privateKey) private var hidesPrivate = true
    @AppStorage(AIAccess.notesKey) private var notes = ""
    @ObservedObject private var server = AIServer.shared

    var body: some View {
        Form {
            Section {
                Toggle("Let AI apps use my maps", isOn: $isEnabled)
                if let problem = server.problem, isEnabled { Text(problem).font(.callout).foregroundStyle(.red) }
                if isEnabled {
                    LabeledContent("Connected now") { Text(server.clients.isEmpty ? "None" : server.clients.joined(separator: ", ")) }
                }
            } footer: {
                Text("Unless it runs entirely on your Mac, an AI app sends what it reads to the company behind it. While this is on, any app you run on this Mac can connect.")
            }
            Section("AI apps can") {
                ForEach(AIAccess.Ability.allCases) { AbilityToggle(ability: $0) }
            }
            .disabled(!isEnabled)
            Section {
                Toggle("Let me keep or discard each change", isOn: $reviews)
                Picker("Ask me first", selection: $ask) { ForEach(AIAccess.Ask.allCases) { Text($0.label).tag($0) } }
                Toggle("Open maps when AI apps change them", isOn: $showsChanges).disabled(!canShow || reviews)
            } header: {
                Text("Changes")
            } footer: {
                Text(reviews ? "Changes to topics wait on the map until you decide. “Ask me first” covers creating maps and moving them to the Trash."
                             : "Changes are made right away, after asking if you chose that. You can undo them, or go back in Version History.")
            }
            .disabled(!isEnabled)
            Section {
                LabeledContent("Shared folder") {
                    Text(folder.isEmpty ? "None" : URL(fileURLWithPath: folder).lastPathComponent).help(folder)
                }
                HStack {
                    Button("Choose Folder…", action: choose)
                    if !folder.isEmpty { Button("Stop Sharing") { folder = "" } }
                }
            } footer: {
                Text("AI apps can use maps in this folder and maps you have open. Other files are never shared. New maps are made here.")
            }
            .disabled(!isEnabled)
            Section {
                Toggle("Keep private topics from AI apps", isOn: $hidesPrivate)
            } footer: {
                Text("Tag a topic #private to hide it and everything under it. To hide a whole map, tag its center, or add “ai: false” to the lines at the top of the file.")
            }
            .disabled(!isEnabled)
            Section {
                TextField("Instructions", text: $notes, prompt: Text("For example: keep titles under five words"), axis: .vertical)
                    .labelsHidden().lineLimit(3...8)
            } header: {
                Text("Instructions for AI apps")
            } footer: {
                Text("Sent to every AI app when it connects.")
            }
            .disabled(!isEnabled)
            Section {
                LabeledContent("Claude Desktop") { Button("Connect", action: connectClaude) }
                LabeledContent("Claude Code") {
                    HStack {
                        Button("Copy Command") { copy(AIServer.claudeCommand) }
                        Button("Install Skill", action: installSkill)
                    }
                }
                LabeledContent("Codex") { Button("Copy Command") { copy(AIServer.codexCommand) } }
                LabeledContent("Other apps") { Button("Copy Settings") { copy(AIServer.settingsJSON) } }
            } header: {
                Text("Connect an AI app")
            } footer: {
                Text("Paste a command in Terminal, or the settings in the app’s MCP settings file. The skill teaches Claude Code what makes a good map.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: isEnabled) { _, _ in server.update() }
        .onChange(of: notes) { _, _ in server.update() }
    }

    private func connectClaude() {
        do {
            try AISetup.connectClaudeDesktop(helper: AIServer.helper)
            say("Claude Desktop is connected.", "Quit Claude and open it again to start using your maps.")
        } catch { NSAlert(error: error).runModal() }
    }

    private func installSkill() {
        do {
            if try !AISetup.installSkill() {
                let alert = NSAlert()
                alert.messageText = "Replace the skill that’s there?"
                alert.informativeText = "It’s different from the one in this version of the app. If you changed it, your changes will be lost."
                alert.addButton(withTitle: "Replace")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                _ = try AISetup.installSkill(replacing: true)
            }
            say("The skill is installed.", "Claude Code uses it in new sessions when you ask for a mind map.")
        } catch { NSAlert(error: error).runModal() }
    }

    private func say(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Share"
        panel.message = "Choose the folder of maps to share with AI apps."
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}

private struct AbilityToggle: View {
    let ability: AIAccess.Ability
    @AppStorage private var isOn: Bool

    init(ability: AIAccess.Ability) {
        self.ability = ability
        _isOn = AppStorage(wrappedValue: ability.isOnAtFirst, ability.key)
    }

    var body: some View {
        Toggle(ability.label, isOn: $isOn)
            .toggleStyle(.checkbox)
            .onChange(of: isOn) { _, _ in AIServer.shared.update() }
    }
}
