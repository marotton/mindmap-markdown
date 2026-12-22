import Foundation

typealias JSON = [String: Any]

/// One AI app's connection, speaking the Model Context Protocol over lines of JSON. It serves
/// the 2026-07-28 version, where every request stands alone, and the older ones that start with
/// `initialize`.
@MainActor final class MCPSession {
    static let modern = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let meta = "io.modelcontextprotocol/"

    private let tools: AITools
    private let send: (Data) -> Void
    private var isLegacy = false
    private(set) var clientName = "An AI app"
    /// Open `subscriptions/listen` requests that want to hear about tool changes, by id.
    private var listeners: [String: Any] = [:]
    private var running: [String: Task<Void, Never>] = [:]
    private var lastTools: [String] = []

    init(tools: AITools, send: @escaping (Data) -> Void) {
        self.tools = tools
        self.send = send
        lastTools = tools.available.map(\.name)
    }

    func receive(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed]) else {
            fail(NSNull(), -32700, "The message isn't valid JSON."); return
        }
        guard let message = object as? JSON, message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
            // Answers to requests we never send, and batches, which current versions don't have.
            if (object as? JSON)?["method"] == nil, (object as? JSON)?["id"] != nil { return }
            fail(NSNull(), -32600, "The message isn't a valid request."); return
        }
        let params = message["params"] as? JSON ?? [:]
        guard let id = message["id"], id is String || id is NSNumber else {
            if method == "notifications/cancelled", let target = params["requestId"] { cancel(target) }
            return
        }
        let meta = params["_meta"] as? JSON ?? [:]
        let version = meta[Self.meta + "protocolVersion"] as? String
        if let version, version != Self.modern, !Self.legacy.contains(version) {
            fail(id, -32022, "Unsupported protocol version", ["supported": [Self.modern] + Self.legacy, "requested": version]); return
        }
        if let client = (meta[Self.meta + "clientInfo"] ?? params["clientInfo"]) as? JSON { remember(client) }
        let isModern = version == Self.modern

        switch method {
        case "initialize":
            isLegacy = true
            let wanted = params["protocolVersion"] as? String ?? ""
            answer(id, ["protocolVersion": Self.legacy.contains(wanted) ? wanted : Self.legacy[0],
                        "capabilities": ["tools": ["listChanged": true]], "serverInfo": Self.info, "instructions": Self.instructions])
        case "server/discover":
            answer(id, ["resultType": "complete", "supportedVersions": [Self.modern] + Self.legacy,
                        "capabilities": ["tools": ["listChanged": true]], "instructions": Self.instructions,
                        "_meta": [Self.meta + "serverInfo": Self.info], "ttlMs": 0, "cacheScope": "private"])
        case "ping": answer(id, [:])
        case "tools/list":
            if params["cursor"] is String { fail(id, -32602, "Invalid cursor"); return }
            lastTools = tools.available.map(\.name)
            var result: JSON = ["tools": tools.available.map(\.definition)]
            if isModern { result.merge(["resultType": "complete", "ttlMs": 0, "cacheScope": "private"]) { $1 } }
            answer(id, result)
        case "tools/call":
            guard let name = params["name"] as? String, let tool = AITools.all.first(where: { $0.name == name }) else {
                fail(id, -32602, "Unknown tool: \(params["name"] as? String ?? "none")"); return
            }
            let arguments = params["arguments"] as? JSON ?? [:], key = Self.key(id)
            running[key] = Task { [weak self] in
                guard let self else { return }
                var result: JSON
                do {
                    let value = try await tools.call(tool, arguments, client: clientName)
                    result = ["content": [["type": "text", "text": Self.text(value)]], "structuredContent": value, "isError": false]
                } catch {
                    let words = (error as? AITools.Problem)?.message ?? error.localizedDescription
                    NSLog("Mindmap Markdown: AI tool \(name) failed: \(words)")
                    result = ["content": [["type": "text", "text": words]], "isError": true]
                }
                if isModern { result["resultType"] = "complete" }
                if !Task.isCancelled { answer(id, result) }
                running[key] = nil
            }
        case "subscriptions/listen":
            let wants = (params["notifications"] as? JSON)?["toolsListChanged"] as? Bool ?? false
            if wants { listeners[Self.key(id)] = id }
            post(["jsonrpc": "2.0", "method": "notifications/subscriptions/acknowledged",
                  "params": ["_meta": [Self.meta + "subscriptionId": id], "notifications": wants ? ["toolsListChanged": true] : [:]] as JSON])
        default: fail(id, -32601, "Method not found: \(method)")
        }
    }

    /// Call after Settings change. Tells the AI app only if its list of tools is different now.
    func settingsChanged() {
        let now = tools.available.map(\.name)
        guard now != lastTools else { return }
        lastTools = now
        if isLegacy { post(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"]) }
        for id in listeners.values {
            post(["jsonrpc": "2.0", "method": "notifications/tools/list_changed", "params": ["_meta": [Self.meta + "subscriptionId": id]]])
        }
    }

    func close() {
        running.values.forEach { $0.cancel() }
        running = [:]
        listeners = [:]
    }

    private func cancel(_ id: Any) {
        let key = Self.key(id)
        running.removeValue(forKey: key)?.cancel()
        listeners[key] = nil
    }

    /// The name comes from the other side, so it's only ever shown, and kept short.
    private func remember(_ client: JSON) {
        let name = (client["title"] as? String ?? client["name"] as? String ?? "").filter { !$0.isNewline }.prefix(40)
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { clientName = String(name) }
    }

    // MARK: Messages

    static let instructions = """
    Mind maps are Markdown files that the person has open or keeps in one folder. Call read_map before changing a map: it gives \
    each topic an id and the map a revision. Send that revision with every change. Ids shift when topics are added, moved or \
    removed, so use the ids and revision from the latest answer. Titles are short; put longer text in a topic's note. \
    [[Name]] in a title links to another map. The person may review your changes: then they show on the map, and in what you read, but aren't in the file until kept. \
    If a change is refused, tell the person why instead of trying another way.
    """

    private static var info: JSON {
        ["name": "mindmap-markdown", "title": "Mindmap Markdown",
         "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"]
    }

    private static func key(_ id: Any) -> String { id is String ? "s\(id)" : "n\(id)" }

    static func text(_ value: JSON) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private func answer(_ id: Any, _ result: JSON) { post(["jsonrpc": "2.0", "id": id, "result": result]) }

    private func fail(_ id: Any, _ code: Int, _ message: String, _ data: JSON? = nil) {
        var error: JSON = ["code": code, "message": message]
        error["data"] = data
        post(["jsonrpc": "2.0", "id": id, "error": error])
    }

    private func post(_ message: JSON) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        send(data + Data("\n".utf8))
    }
}
