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
    private var hidesMaps = false
    /// The same as `listeners`, for the list of maps.
    private var mapListeners: [String: Any] = [:]
    /// Nil until the AI app wants to know which maps there are.
    private var lastMaps: [String]?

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
        /// What the current version wants to know about lists.
        func list(_ result: JSON) -> JSON { isModern ? result.merging(["resultType": "complete", "ttlMs": 0, "cacheScope": "private"]) { $1 } : result }

        switch method {
        case "initialize":
            isLegacy = true
            let wanted = params["protocolVersion"] as? String ?? ""
            answer(id, ["protocolVersion": Self.legacy.contains(wanted) ? wanted : Self.legacy[0],
                        "capabilities": Self.capabilities, "serverInfo": Self.info, "instructions": instructions])
        case "server/discover":
            answer(id, ["resultType": "complete", "supportedVersions": [Self.modern] + Self.legacy,
                        "capabilities": Self.capabilities, "instructions": instructions,
                        "_meta": [Self.meta + "serverInfo": Self.info], "ttlMs": 0, "cacheScope": "private"])
        case "ping": answer(id, [:])
        case "tools/list":
            if params["cursor"] is String { fail(id, -32602, "Invalid cursor"); return }
            lastTools = tools.available.map(\.name)
            answer(id, list(["tools": tools.available.map(\.definition)]))
        case "prompts/list": answer(id, list(["prompts": AIPrompt.all.map(\.definition)]))
        case "prompts/get":
            guard let prompt = AIPrompt.all.first(where: { $0.name == params["name"] as? String }) else {
                fail(id, -32602, "Unknown prompt: \(params["name"] as? String ?? "none")"); return
            }
            var result: JSON = ["description": prompt.description, "messages": [
                ["role": "user", "content": ["type": "text", "text": prompt.message(params["arguments"] as? JSON ?? [:])]] as JSON]]
            if isModern { result["resultType"] = "complete" }
            answer(id, result)
        case "resources/list":
            if !hidesMaps { lastMaps = tools.mapNames }
            answer(id, list(["resources": hidesMaps ? [] : tools.resources()]))
        case "resources/templates/list":
            answer(id, list(["resourceTemplates": [["uriTemplate": "mindmap://map/{+map}", "name": "Mind map", "mimeType": "text/markdown",
                                                    "description": "A map's Markdown, by its name from list_maps."]]]))
        case "resources/read":
            let uri = params["uri"] as? String ?? ""
            guard let text = tools.resource(uri) else { fail(id, -32602, "Resource not found", ["uri": uri]); return }
            answer(id, list(["contents": [["uri": uri, "mimeType": "text/markdown", "text": text]]]))
        case "tools/call":
            guard let name = params["name"] as? String, let tool = AITools.all.first(where: { $0.name == name }) else {
                fail(id, -32602, "Unknown tool: \(params["name"] as? String ?? "none")"); return
            }
            let arguments = params["arguments"] as? JSON ?? [:], key = Self.key(id)
            running[key] = Task { [weak self] in
                guard let self else { return }
                var result: JSON
                do {
                    var value = try await tools.call(tool, arguments, client: clientName)
                    let picture = value.removeValue(forKey: AITools.pictureKey) as? String
                    var content: [JSON] = [["type": "text", "text": Self.text(value)]]
                    if let picture { content.append(["type": "image", "data": picture, "mimeType": "image/png"]) }
                    result = ["content": content, "structuredContent": value, "isError": false]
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
            let wanted = params["notifications"] as? JSON ?? [:]
            let accepted = wanted.filter { ["toolsListChanged", "resourcesListChanged"].contains($0.key) && $0.value as? Bool == true }
            if accepted["toolsListChanged"] != nil { listeners[Self.key(id)] = id }
            if accepted["resourcesListChanged"] != nil {
                mapListeners[Self.key(id)] = id
                if lastMaps == nil { lastMaps = tools.mapNames }
            }
            post(["jsonrpc": "2.0", "method": "notifications/subscriptions/acknowledged",
                  "params": ["_meta": [Self.meta + "subscriptionId": id], "notifications": accepted] as JSON])
        default: fail(id, -32601, "Method not found: \(method)")
        }
    }

    /// Call after Settings change. Tells the AI app only if its list of tools is different now.
    func settingsChanged() {
        checkMaps()
        let now = tools.available.map(\.name)
        guard now != lastTools else { return }
        lastTools = now
        tell("tools", listeners)
    }

    /// Tells an AI app that asked which maps there are if that's different now.
    func checkMaps() {
        guard let lastMaps else { return }
        let now = tools.mapNames
        guard now != lastMaps else { return }
        self.lastMaps = now
        tell("resources", mapListeners)
    }

    private func tell(_ list: String, _ listeners: [String: Any]) {
        let method = "notifications/\(list)/list_changed"
        if isLegacy { post(["jsonrpc": "2.0", "method": method]) }
        for id in listeners.values { post(["jsonrpc": "2.0", "method": method, "params": ["_meta": [Self.meta + "subscriptionId": id]]]) }
    }

    func close() {
        running.values.forEach { $0.cancel() }
        running = [:]
        listeners = [:]
        mapListeners = [:]
        lastMaps = nil
    }

    private func cancel(_ id: Any) {
        let key = Self.key(id)
        running.removeValue(forKey: key)?.cancel()
        listeners[key] = nil
        mapListeners[key] = nil
    }

    /// The name comes from the other side, so it's only ever shown, and kept short.
    private func remember(_ client: JSON) {
        let name = (client["title"] as? String ?? client["name"] as? String ?? "").filter { !$0.isNewline }.prefix(40)
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { clientName = String(name) }
    }

    // MARK: Answers for when the app isn't open

    /// What the helper needs to greet an AI app without opening this one, as it would be answered
    /// now: `legacy` and `modern` hold the result for each method. No map is named in it.
    static func startAnswers(tools: AITools) -> JSON {
        func results(_ methods: [String], _ params: JSON) -> JSON {
            var results: JSON = [:]
            for method in methods {
                let session = MCPSession(tools: tools) { data in
                    results[method] = ((try? JSONSerialization.jsonObject(with: data)) as? JSON)?["result"]
                }
                // Which maps there are is only known, and only told, while the app is open.
                session.hidesMaps = true
                let message: JSON = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
                if let line = try? JSONSerialization.data(withJSONObject: message) { session.receive(line) }
            }
            return results
        }
        let lists = ["ping", "tools/list", "prompts/list", "resources/list", "resources/templates/list"]
        return ["legacyVersions": legacy, "modernVersion": modern,
                "legacy": results(["initialize"] + lists, [:]),
                "modern": results(["server/discover"] + lists, ["_meta": [meta + "protocolVersion": modern]])]
    }

    // MARK: Messages

    // Some AI apps only use the first 512 characters, so what matters most comes first.
    static let instructions = """
    Mind maps the person has open or shares. Call read_map before changing one: it gives each topic an id and the map a revision. \
    Send the revision with every change, and use the ids from the latest answer, because they shift. Make related changes with one \
    change_map call. The person may review changes: those show on the map but aren't saved until kept. get_decisions says what was \
    kept or discarded, and why. If a change is refused, tell the person why instead of trying another way. \
    Titles are short; put longer text, and links to sources, in a topic's note. [[Name]] in a title links to another map. \
    Unsorted thoughts are under Inbox. Topics the person marked private aren't shown to you.
    """

    private var instructions: String {
        let notes = tools.access().notes
        return Self.instructions + (notes.isEmpty ? "" : "\n\nThe person's own wishes for their maps:\n" + notes)
    }

    private static let capabilities: JSON = ["tools": ["listChanged": true], "prompts": JSON(), "resources": ["listChanged": true]]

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
