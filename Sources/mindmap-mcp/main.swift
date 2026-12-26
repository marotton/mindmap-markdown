// The program AI apps start to use Mindmap Markdown. It passes MCP messages between the AI app
// (standard input and output) and the running app (a private socket). While the app
// isn't open, it answers an AI app's first questions with what the app saved for that, and starts
// the app only when there's something to do. It never reads or changes maps itself.
//
// It also works as a command: "mindmap-mcp tools" and "mindmap-mcp call read_map '{…}'".
import Darwin
import Foundation

let environment = ProcessInfo.processInfo.environment
let socketPath = environment["MINDMAP_SOCKET"]
    ?? NSHomeDirectory() + "/Library/Application Support/Mindmap Markdown/ai.sock"

func connect() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let ok = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if ok == 0 {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }
    close(fd)
    return nil
}

/// The app this program is inside of: …/Mindmap Markdown.app/Contents/MacOS/mindmap-mcp
/// Nil if there is none, or if AI access is off.
func appToStart() -> URL? {
    let program = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    let app = program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app", let id = Bundle(url: app)?.bundleIdentifier else { return nil }
    // With AI access off there's nothing to wait for, and no reason to open the app.
    // (UserDefaults can't be asked by name here, because this program is part of the app's bundle.)
    CFPreferencesAppSynchronize(id as CFString)
    guard CFPreferencesGetAppBooleanValue("ai.enabled" as CFString, id as CFString, nil) else { return nil }
    return app
}

func startApp() -> Bool {
    guard let app = appToStart() else { return false }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-a", app.path]
    try? open.run()
    open.waitUntilExit()
    return true
}

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        var sent = 0
        while sent < raw.count {
            let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return false }
            sent += n
        }
        return true
    }
}

typealias Message = [String: Any]
func parse(_ line: Data) -> Message? { try? JSONSerialization.jsonObject(with: line) as? Message }
func key(_ id: Any) -> String { id is String ? "s\(id)" : "n\(id)" }

/// Held while something goes out. Take it before `state`, never after.
let output = NSRecursiveLock()
func write(_ data: Data) { output.lock(); defer { output.unlock() }; _ = writeAll(STDOUT_FILENO, data) }

let state = NSLock()
var app: Int32?
/// Requests that haven't been answered yet, and the connection each went to.
var unanswered: [String: (id: Any, fd: Int32)] = [:]

/// Passes on what the app sends. An answer nobody waits for is left out: the AI app has been
/// told something else already, or never asked.
func pass(_ data: Data) {
    output.lock()
    defer { output.unlock() }
    var out = Data()
    for line in data.split(separator: 10) {
        let message = parse(line)
        if message?["method"] as? String == "notifications/subscriptions/acknowledged",
           let id = ((message?["params"] as? Message)?["_meta"] as? Message)?[meta + "subscriptionId"] {
            state.lock()
            let isKnown = subscriptions[key(id)] != nil
            state.unlock()
            if isKnown { continue }                     // this program said so already
        }
        if let message, message["method"] == nil, let id = message["id"], !(id is NSNull) {
            state.lock()
            let isWanted = unanswered.removeValue(forKey: key(id)) != nil
            state.unlock()
            if !isWanted { continue }
        }
        out += line + Data("\n".utf8)
    }
    if !out.isEmpty { write(out) }
}

/// Tells the AI app why there's no answer, in the answer it's waiting for.
func explain(_ id: Any, _ text: String) {
    let answer: Message = ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": text]]
    if let data = try? JSONSerialization.data(withJSONObject: answer) { write(data + Data("\n".utf8)) }
}
let isOff = "Mindmap Markdown isn't accepting AI apps. Open it and turn on Settings > AI Access."
let wasClosed = "Mindmap Markdown closed the connection before it answered. If this was a change, read the map again to see whether it was made."

func current() -> Int32? { state.lock(); defer { state.unlock() }; return app }

/// Copies everything the app sends to the AI app, until the app goes away.
func listen(_ fd: Int32) {
    Thread.detachNewThread {
        var buffer = [UInt8](repeating: 0, count: 65536), pending = Data()
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            pending.append(contentsOf: buffer[0..<n])
            // Only whole messages go out, so an app that quits midway can't break the stream.
            if let end = pending.lastIndex(of: 10) {
                pass(Data(pending[...end]))
                pending = Data(pending[(end + 1)...])
            }
        }
        output.lock()
        state.lock()
        if app == fd { app = nil }
        let lost = unanswered.filter { $0.value.fd == fd }
        lost.keys.forEach { unanswered[$0] = nil }
        state.unlock()
        lost.values.forEach { explain($0.id, wasClosed) }
        output.unlock()
        close(fd)
    }
}

var lastFailure = Date.distantPast
func openConnection() -> Int32? {
    var fd = connect()
    // After a failure, don't make every message wait for the app again.
    if fd == nil, environment["MINDMAP_SOCKET"] == nil, Date().timeIntervalSince(lastFailure) > 5 {
        if startApp() { for _ in 0..<50 where fd == nil { usleep(200_000); fd = connect() } }
        if fd == nil { lastFailure = Date() }
    }
    return fd
}

/// How the AI app introduced itself. A new connection hears it first, or the app wouldn't know
/// whose suggestions are waiting.
var hello: Message?
/// The same for the current version, which may give its name only in `server/discover`.
var discovery: Message?

/// With `starting` off, only an app that's already open will do.
func connected(starting: Bool = true) -> Int32? {
    if let fd = current() { return fd }
    guard let fd = starting ? openConnection() : connect() else { return nil }
    for var again in [discovery, hello].compactMap({ $0 }) {
        again["id"] = "mindmap-mcp-hello"           // nobody waits for this answer
        if let data = try? JSONSerialization.data(withJSONObject: again) { _ = writeAll(fd, data + Data("\n".utf8)) }
    }
    state.lock()
    let waiting = subscriptions.values.map { $0 }
    app = fd
    state.unlock()
    waiting.forEach { _ = writeAll(fd, $0 + Data("\n".utf8)) }
    listen(fd)
    correct()
    return fd
}

// MARK: While the app isn't open

let meta = "io.modelcontextprotocol/"
let answersPath = (socketPath as NSString).deletingLastPathComponent + "/ai-start.json"
/// `subscriptions/listen` requests that were accepted without the app, which hears of them later.
var subscriptions: [String: Data] = [:]
/// What the AI app was told without the app, until the app is there to compare it with.
var toldTools: NSDictionary?
var toldNoMaps = false

func savedAnswers() -> Message? {
    guard environment["MINDMAP_SOCKET"] != nil || appToStart() != nil else { return nil }
    return FileManager.default.contents(atPath: answersPath).flatMap(parse)
}

/// Answers without the app. False if only the app can.
func answerAlone(_ message: Message, _ line: Data) -> Bool {
    guard let method = message["method"] as? String, let saved = savedAnswers() else { return false }
    let params = message["params"] as? Message ?? [:]
    guard let id = message["id"], !(id is NSNull) else { return true }     // nothing the app would act on
    let version = (params["_meta"] as? Message)?[meta + "protocolVersion"] as? String
    let older = saved["legacyVersions"] as? [String] ?? []
    let isModern = version != nil && version == saved["modernVersion"] as? String
    guard isModern || version == nil || older.contains(version!), params["cursor"] == nil else { return false }

    func send(_ message: Message) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return false }
        write(data + Data("\n".utf8))
        return true
    }
    if method == "subscriptions/listen" {
        let wanted = params["notifications"] as? Message ?? [:]
        let accepted = wanted.filter { ["toolsListChanged", "resourcesListChanged"].contains($0.key) && $0.value as? Bool == true }
        state.lock(); subscriptions[key(id)] = line; state.unlock()
        return send(["jsonrpc": "2.0", "method": "notifications/subscriptions/acknowledged",
                     "params": ["_meta": [meta + "subscriptionId": id], "notifications": accepted] as Message])
    }
    guard var result = (saved[isModern ? "modern" : "legacy"] as? Message)?[method] as? Message else { return false }
    if method == "initialize", let wanted = params["protocolVersion"] as? String, older.contains(wanted) { result["protocolVersion"] = wanted }
    if method == "tools/list" { toldTools = result as NSDictionary }
    if method == "resources/list" { toldNoMaps = true }
    return send(["jsonrpc": "2.0", "id": id, "result": result])
}

/// The app is open now. Says so if what the AI app was told before isn't right anymore.
func correct() {
    func changed(_ list: String, _ more: Message? = nil) {
        var message: Message = ["jsonrpc": "2.0", "method": "notifications/\(list)/list_changed"]
        message["params"] = more
        if let data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) { write(data + Data("\n".utf8)) }
    }
    /// Older versions always hear it, the current one if it subscribed.
    func tell(_ list: String) {
        if hello != nil { changed(list) }
        state.lock()
        let listeners = subscriptions.values.compactMap(parse)
        state.unlock()
        for listener in listeners {
            let wants = ((listener["params"] as? Message)?["notifications"] as? Message)?[list + "ListChanged"] as? Bool ?? false
            if wants, let id = listener["id"] { changed(list, ["_meta": [meta + "subscriptionId": id]]) }
        }
    }
    if let told = toldTools, let saved = savedAnswers() {
        let isSame = ["legacy", "modern"].contains { ((saved[$0] as? Message)?["tools/list"] as? NSDictionary) == told }
        if !isSame {
            tell("tools")
        }
    }
    if toldNoMaps { tell("resources") }
    toldTools = nil
    toldNoMaps = false
}

// MARK: As a command

func runCommand(_ arguments: [String]) -> Int32 {
    func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
    let usage = """
    Usage:
      mindmap-mcp                       speak MCP over standard input and output
      mindmap-mcp tools                 list what you can do, as JSON
      mindmap-mcp call <tool> ['{…}']   use a tool, with its arguments as JSON. "-" reads them from standard input.
    """
    var params: [String: Any] = ["_meta": [
        "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [String: Any](),
        "io.modelcontextprotocol/clientInfo": ["name": "Command line", "version": "1"],
    ] as [String: Any]]
    let method: String
    switch (arguments[0], arguments.count) {
    case ("tools", 1): method = "tools/list"
    case ("call", 2...3):
        method = "tools/call"
        params["name"] = arguments[1]
        var json = arguments.count == 3 ? arguments[2] : "{}"
        if json == "-" { json = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self) }
        guard let values = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            say("The arguments must be a JSON object."); return 2
        }
        params["arguments"] = values
    case ("help", _), ("--help", _), ("-h", _): print(usage); return 0
    default: say(usage); return 2
    }
    guard let fd = openConnection() else {
        say("Mindmap Markdown isn't accepting AI apps. Open it and turn on Settings > AI Access."); return 1
    }
    let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
    guard let data = try? JSONSerialization.data(withJSONObject: request), writeAll(fd, data + Data("\n".utf8)) else { return 1 }
    var answer = Data(), buffer = [UInt8](repeating: 0, count: 65536)
    while !answer.contains(10) {
        let n = read(fd, &buffer, buffer.count)
        if n < 0 && errno == EINTR { continue }
        if n <= 0 { say("Mindmap Markdown closed the connection."); return 1 }
        answer.append(contentsOf: buffer[0..<n])
    }
    guard let message = try? JSONSerialization.jsonObject(with: answer.prefix { $0 != 10 }) as? [String: Any] else { return 1 }
    if let error = message["error"] as? [String: Any] { say(error["message"] as? String ?? "It didn't work."); return 1 }
    let result = message["result"] as? [String: Any] ?? [:]
    if let tools = result["tools"] {
        let text = try? JSONSerialization.data(withJSONObject: tools, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        print(String(decoding: text ?? Data(), as: UTF8.self)); return 0
    }
    let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    if result["isError"] as? Bool == true { say(text); return 1 }
    print(text)
    return 0
}

if CommandLine.arguments.count > 1 { exit(runCommand(Array(CommandLine.arguments.dropFirst()))) }

// MARK: As an MCP server

func remember(_ message: Message?, _ method: String?) {
    if method == "initialize" { hello = message }
    if method == "server/discover" { discovery = message }
}

while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty else { continue }
    let data = Data(line.utf8), message = parse(data), method = message?["method"] as? String
    let id = method == nil ? nil : message?["id"]
    if method == "notifications/cancelled", let target = (message?["params"] as? Message)?["requestId"] {
        state.lock(); unanswered[key(target)] = nil; subscriptions[key(target)] = nil; state.unlock()
    }
    var isSent = false
    if let message, connected(starting: false) == nil, answerAlone(message, data) {
        remember(message, method)
        continue
    }
    for _ in 0..<2 where !isSent {
        guard let fd = connected() else { break }
        // From here on, the thread that listens says so if the app goes away. A subscription has no answer.
        state.lock()
        let isOpen = app == fd
        if isOpen, let id, method != "subscriptions/listen" { unanswered[key(id)] = (id, fd) }
        state.unlock()
        guard isOpen else { continue }
        isSent = writeAll(fd, data + Data("\n".utf8))
        guard !isSent, let id else { continue }
        state.lock()
        let isMine = unanswered.removeValue(forKey: key(id)) != nil || method == "subscriptions/listen"
        if app == fd { app = nil }
        state.unlock()
        if !isMine { isSent = true }            // the other thread has answered
    }
    if !isSent, let id { explain(id, isOff) }
    remember(message, method)
}
// The AI app closed the connection. Let answers that are on their way finish.
for _ in 0..<100 {
    output.lock(); state.lock()
    let isDone = unanswered.isEmpty || app == nil
    state.unlock(); output.unlock()
    if isDone { break }
    usleep(50_000)
}
