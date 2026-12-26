import XCTest
@testable import MindmapMarkdown

@MainActor final class AIAccessTests: XCTestCase {
    private var folder: URL!
    private var access = AIAccess()
    private var asked: [AITools.Question] = []
    private var allow = true
    private var opened: [URL] = []
    private var tools: AITools!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-" + UUID().uuidString.prefix(8)).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("maps/work"), withIntermediateDirectories: true)
        access = AIAccess(isEnabled: true, abilities: Set(AIAccess.Ability.allCases), ask: .never, folder: folder.appendingPathComponent("maps"), showsChanges: false)
        tools = AITools()
        tools.access = { [unowned self] in access }
        tools.ask = { [unowned self] in asked.append($0); return allow }
        tools.openMap = { [unowned self] in opened.append($0) }
        tools.openFiles = { [] }
        tools.record = { _, _, _ in }          // never the person's real list
        asked = []; opened = []; allow = true
        try file("maps/Trip.md", "---\ntype: mindmap\ntags: [x]\n---\n# Trip\n\n## Tokyo\n\ngo in spring\n\n- [ ] Museum #early\n- Shibuya\n\n## Food\n\n- Ramen\n")
        try file("maps/work/Plan.md", "---\ntype: mindmap\n---\n# Plan\n\n- ship it\n")
        try file("maps/note.md", "# Just a note\n")
        try file("secret.md", "---\ntype: mindmap\n---\n# Secret\n")
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ path: String, _ text: String) throws { try text.write(to: folder.appendingPathComponent(path), atomically: true, encoding: .utf8) }
    private func text(_ path: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8) }

    @discardableResult private func call(_ name: String, _ arguments: JSON = [:]) async throws -> JSON {
        try await tools.call(AITools.all.first { $0.name == name }!, arguments, client: "Test")
    }
    private func fails(_ name: String, _ arguments: JSON, _ words: String, line: UInt = #line) async {
        do { let r = try await call(name, arguments); XCTFail("should fail: \(r)", line: line) }
        catch { let m = (error as? AITools.Problem)?.message ?? error.localizedDescription; XCTAssertTrue(m.contains(words), m, line: line) }
    }
    private func revision(_ map: String = "Trip") async throws -> String { try await call("read_map", ["map": map])["revision"] as! String }

    // MARK: What's shared

    func testOnlySharedMapsCanBeReached() async throws {
        let list = try await call("list_maps")["maps"] as! [JSON]
        XCTAssertEqual(list.map { $0["map"] as! String }, ["Trip.md", "work/Plan.md"])
        for name in ["note", "secret", "../secret", "../secret.md", folder.appendingPathComponent("secret.md").path, "/etc/hosts", "maps/../../secret"] {
            await fails("read_map", ["map": name], "no map called")
        }
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("maps/link.md"), withDestinationURL: folder.appendingPathComponent("secret.md"))
        await fails("read_map", ["map": "link"], "no map called")
        // Open files count only if they're marked as maps.
        tools.openFiles = { [unowned self] in ["maps/note.md", "secret.md"].map { folder.appendingPathComponent($0) } }
        await fails("read_map", ["map": "note"], "no map called")
        let secret = try await call("read_map", ["map": "secret"])
        XCTAssertEqual((secret["topic"] as! JSON)["title"] as? String, "Secret", "the person has this map open")
        tools.openFiles = { [] }
        access.folder = nil
        await fails("read_map", ["map": "Trip"], "no map called")
        await fails("create_map", ["name": "X"], "shared folder")
    }

    func testEveryAbilityCanBeTurnedOff() async throws {
        for ability in AIAccess.Ability.allCases {
            access.abilities = Set(AIAccess.Ability.allCases).subtracting([ability])
            for tool in AITools.all where tool.ability == ability && tool.orElse.isEmpty {
                XCTAssertFalse(tools.available.contains { $0.name == tool.name })
                await fails(tool.name, [:], "turned off")
            }
        }
        access.abilities = Set(AIAccess.Ability.allCases); access.isEnabled = false
        XCTAssertTrue(tools.available.isEmpty)
        await fails("list_maps", [:], "turned off")
    }

    func testSettingsStartSafe() throws {
        let defaults = UserDefaults(suiteName: "ai-test-\(UUID().uuidString)")!
        let first = AIAccess.current(defaults)
        XCTAssertFalse(first.isEnabled); XCTAssertNil(first.folder); XCTAssertEqual(first.ask, .removing)
        XCTAssertFalse(first.abilities.contains(.delete)); XCTAssertFalse(first.abilities.contains(.trash)); XCTAssertEqual(first.abilities.count, 5)
        XCTAssertTrue(first.reviews); XCTAssertTrue(first.hidesPrivate); XCTAssertEqual(first.notes, "")
        XCTAssertTrue(AIAccess.Ability.allCases.allSatisfy { !first.allows($0) })
    }

    // MARK: Reading

    func testReading() async throws {
        let trip = try await call("read_map", ["map": "trip"])
        let topic = trip["topic"] as! JSON, tokyo = (topic["topics"] as! [JSON])[0]
        XCTAssertEqual(topic["id"] as? String, "0"); XCTAssertEqual(tokyo["note"] as? String, "go in spring")
        let museum = (tokyo["topics"] as! [JSON])[0]
        XCTAssertEqual(museum["id"] as? String, "1.1"); XCTAssertEqual(museum["title"] as? String, "Museum #early"); XCTAssertEqual(museum["done"] as? Bool, false)
        let shallow = try await call("read_map", ["map": "Trip", "topic": "1", "depth": 1])
        XCTAssertEqual(((shallow["topic"] as! JSON)["topics"] as! [JSON]).count, 2)
        let markdown = try await call("read_map", ["map": "Trip", "format": "markdown"])["markdown"] as! String
        XCTAssertTrue(markdown.contains("## Tokyo")); XCTAssertTrue(markdown.contains("tags: [x]"))
        let found = try await call("search_maps", ["query": "ship"])["matches"] as! [JSON]
        XCTAssertEqual(found.map { $0["map"] as! String }, ["work/Plan.md"])
        await fails("read_map", ["map": "Trip", "topic": "9"], "no topic")
        await fails("read_map", ["mpa": "Trip"], "no “mpa”")
        await fails("read_map", ["map": "Trip", "topic": 1], "in quotes")
        await fails("get_view", [:], "No map is open")
    }

    // MARK: Changing

    func testAddEditMoveDelete() async throws {
        let added = try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "2", "position": 1, "topics": [
            "Sushi", ["title": "Curry\nhouse", "note": "- closed Monday", "done": false, "topics": [["title": "Book", "done": true]]] as JSON]])
        XCTAssertEqual((added["changed"] as! [JSON]).map { $0["id"] as! String }, ["2.1", "2.2"])
        var saved = try text("maps/Trip.md")
        XCTAssertTrue(saved.contains("- Sushi\n- [ ] Curry house\n\n  \\- closed Monday\n\n  - [x] Book\n- Ramen"), saved)
        XCTAssertTrue(saved.contains("tags: [x]"))

        var now = added["revision"] as! String
        let edited = try await call("edit_topic", ["map": "Trip", "revision": now, "topic": "1.1", "title": "Ghibli Museum", "task": "done"])
        now = edited["revision"] as! String
        XCTAssertTrue(try text("maps/Trip.md").contains("- [x] Ghibli Museum\n"))
        now = try await call("edit_topic", ["map": "Trip", "revision": now, "topic": "1", "note": ""])["revision"] as! String
        XCTAssertFalse(try text("maps/Trip.md").contains("go in spring"))

        let moved = try await call("move_topic", ["map": "Trip", "revision": now, "topic": "1.2", "parent": "2", "position": 1])
        XCTAssertEqual((moved["changed"] as! [JSON])[0]["id"] as? String, "2.1")
        now = moved["revision"] as! String
        await fails("move_topic", ["map": "Trip", "revision": now, "topic": "2", "parent": "2.1"], "into itself")
        await fails("move_topic", ["map": "Trip", "revision": now, "topic": "0", "parent": "2"], "center")
        await fails("delete_topics", ["map": "Trip", "revision": now, "topics": ["0"]], "center")
        await fails("delete_topics", ["map": "Trip", "revision": now, "topics": ["2.1", "8"]], "no topic")

        now = try await call("delete_topics", ["map": "Trip", "revision": now, "topics": ["2", "2.1", "1.1"]])["revision"] as! String
        saved = try text("maps/Trip.md")
        XCTAssertTrue(saved.hasSuffix("# Trip\n\n- Tokyo\n"), saved)
        let after = try await revision(); XCTAssertEqual(now, after)
        XCTAssertTrue(asked.isEmpty); XCTAssertTrue(opened.isEmpty)
    }

    func testChangedMapsOpenOnlyWhenAllowed() async throws {
        access.showsChanges = true
        var now = try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "0", "topics": ["a"]])["revision"] as! String
        XCTAssertEqual(opened.map(\.lastPathComponent), ["Trip.md"])
        access.abilities.remove(.show)
        now = try await call("add_topics", ["map": "Trip", "revision": now, "parent": "0", "topics": ["b"]])["revision"] as! String
        try await call("create_map", ["name": "Quiet", "open": true])
        XCTAssertEqual(opened.count, 1)
        XCTAssertFalse(now.isEmpty)
    }

    func testChangesWaitForThePerson() async throws {
        access.reviews = true; access.ask = .always
        await fails("add_topics", ["map": "Trip", "revision": try! await revision(), "parent": "0", "topics": ["x"]], "couldn't be opened")
        XCTAssertEqual(opened.count, 1, "the map opens, so the person can decide")
        access.abilities.remove(.show)
        await fails("add_topics", ["map": "Trip", "revision": try! await revision(), "parent": "0", "topics": ["x"]], "opening maps is turned off")
        XCTAssertEqual(opened.count, 1, "but not when that's turned off")
        access.abilities.insert(.show)
        let url = folder.appendingPathComponent("maps/Trip.md").resolvingSymlinksInPath(), saved = try text("maps/Trip.md")
        let doc = MindMapDocument(root: try MapStore.read(url).root), undo = UndoManager()
        tools.document = { $0.resolvingSymlinksInPath().path == url.path ? (doc, undo) : nil }
        let before = doc.root
        let added = try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "2", "topics": ["Sushi", "Curry"]])
        XCTAssertTrue((added["status"] as! String).contains("keep or discard")); XCTAssertEqual(added["waiting_for_review"] as? Int, 2)
        XCTAssertEqual((added["changed"] as! [JSON]).map { $0["id"] as! String }, ["2.2", "2.3"])
        // The AI app sees its own changes and can build on them.
        let read = try await call("read_map", ["map": "Trip"])
        XCTAssertEqual(read["revision"] as? String, added["revision"] as? String); XCTAssertEqual(read["waiting_for_review"] as? Int, 2)
        let line = try await call("connect_topics", ["map": "Trip", "revision": read["revision"]!, "from": "1.1", "to": "2.2", "label": "nearby"])
        XCTAssertEqual(((line["changed"] as! [JSON])[0]["lines"] as! [JSON])[0]["to"] as? String, "2.2")
        XCTAssertEqual(doc.root, before); XCTAssertTrue(asked.isEmpty, "keeping or discarding is the question"); XCTAssertEqual(try text("maps/Trip.md"), saved)
        // Switching the setting off doesn't push through changes that build on ones still waiting.
        access.reviews = false; access.ask = .never
        await fails("edit_topic", ["map": "Trip", "revision": line["revision"]!, "topic": "2.2", "title": "x"], "hasn't kept")
        try await call("edit_topic", ["map": "Trip", "revision": line["revision"]!, "topic": "2", "title": "Eat"])
        XCTAssertEqual(doc.root.children[1].title, "Eat"); XCTAssertEqual(doc.review.suggestions.count, 3)
        undo.undo(); XCTAssertEqual(doc.root, before)
        // Files are still asked about.
        access.reviews = true; access.ask = .always; allow = false
        await fails("create_map", ["name": "New"], "didn't allow")
    }

    func testConnectingTopics() async throws {
        var now = try await call("connect_topics", ["map": "Trip", "revision": revision(), "from": "1.1", "to": "2", "label": "then"])["revision"] as! String
        XCTAssertNotNil(try text("maps/Trip.md").range(of: #"- \[ \] Museum #early \[\[#\^([a-z0-9]{6})\|then\]\][\s\S]*Food \^\1"#, options: .regularExpression))
        await fails("connect_topics", ["map": "Trip", "revision": now, "from": "2", "to": "2"], "two different")
        await fails("connect_topics", ["map": "Trip", "revision": now, "from": "2", "to": "1", "remove": true], "can't be made")
        now = try await call("connect_topics", ["map": "Trip", "revision": now, "from": "1.1", "to": "2", "remove": true])["revision"] as! String
        XCTAssertFalse(try text("maps/Trip.md").contains("^"))
    }

    func testAnOldRevisionIsRefused() async throws {
        let old = try await revision()
        try await call("add_topics", ["map": "Trip", "revision": old, "parent": "0", "topics": ["New"]])
        let saved = try text("maps/Trip.md")
        for (tool, more) in [("add_topics", ["parent": "0", "topics": ["Again"]]), ("delete_topics", ["topics": ["1"]]), ("edit_topic", ["topic": "1", "title": "x"])] as [(String, JSON)] {
            await fails(tool, more.merging(["map": "Trip", "revision": old]) { $1 }, "changed since")
        }
        await fails("add_topics", ["map": "Trip", "parent": "0", "topics": ["x"]], "“revision” is missing")
        XCTAssertEqual(try text("maps/Trip.md"), saved)
    }

    func testAskingFirst() async throws {
        access.ask = .removing
        var now = try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "0", "topics": ["A"]])["revision"] as! String
        XCTAssertTrue(asked.isEmpty)
        allow = false
        let saved = try text("maps/Trip.md")
        await fails("delete_topics", ["map": "Trip", "revision": now, "topics": ["1"]], "didn't allow")
        XCTAssertEqual(asked.last?.summary, "delete 3 topics in “Trip”"); XCTAssertEqual(asked.last?.details, ["Tokyo, and 2 topics under it"])
        await fails("trash_map", ["map": "work/Plan"], "didn't allow")
        XCTAssertEqual(try text("maps/Trip.md"), saved); XCTAssertNoThrow(try text("maps/work/Plan.md"))
        // A change that can't be made isn't asked about.
        let count = asked.count
        await fails("delete_topics", ["map": "Trip", "revision": now, "topics": ["99"]], "no topic")
        XCTAssertEqual(asked.count, count)
        access.ask = .always; allow = true
        now = try await call("edit_topic", ["map": "Trip", "revision": now, "topic": "2", "title": "Eat"])["revision"] as! String
        XCTAssertEqual(asked.last?.summary, "change “Food” in “Trip”"); XCTAssertEqual(asked.last?.details, ["rename it “Eat”"])
        // Turned off, or changed by someone else, while the question was open.
        tools.ask = { [unowned self] _ in access.abilities.remove(.edit); return true }
        await fails("edit_topic", ["map": "Trip", "revision": now, "topic": "2", "title": "No"], "turned off")
        access.abilities.insert(.edit)
        tools.ask = { [unowned self] _ in try? MapStore.update(folder.appendingPathComponent("maps/Trip.md")) { $0.children[0].title = "Osaka" }; return true }
        await fails("edit_topic", ["map": "Trip", "revision": now, "topic": "2", "title": "No"], "changed since")
        XCTAssertFalse(try text("maps/Trip.md").contains("No"))
    }

    func testSharingCanStopWhileAQuestionIsOpen() async throws {
        access.ask = .always
        let now = try await revision(), saved = try text("maps/Trip.md"), shared = access.folder
        for other in [nil, folder.appendingPathComponent("maps/work")] as [URL?] {
            tools.ask = { [unowned self] _ in access.folder = other; return true }
            access.folder = shared
            await fails("add_topics", ["map": "Trip", "revision": now, "parent": "0", "topics": ["x"]], "isn't shared anymore")
            access.folder = shared
            await fails("create_map", ["name": "New"], "folder has changed")
            access.folder = shared
            await fails("trash_map", ["map": "Trip"], "can't be moved")
        }
        XCTAssertEqual(try text("maps/Trip.md"), saved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("maps/New.md").path))
    }

    // MARK: Files

    func testCreatingAndTrashingMaps() async throws {
        let made = try await call("create_map", ["name": "Garage", "folder": "home/new", "note": "n", "topics": ["Bench", ["title": "Lights", "done": false] as JSON], "open": true])
        XCTAssertEqual(made["map"] as? String, "home/new/Garage.md")
        XCTAssertTrue(try text("maps/home/new/Garage.md").hasSuffix("# Garage\n\nn\n\n- Bench\n- [ ] Lights\n"))
        XCTAssertEqual(opened.count, 1)
        let same = try await call("read_map", ["map": "Garage"])["revision"] as! String
        XCTAssertEqual(same, made["revision"] as? String)
        let before = try text("maps/Trip.md")
        await fails("create_map", ["name": "Trip"], "already exists"); XCTAssertEqual(try text("maps/Trip.md"), before)
        for bad in ["a/b", "../x", ".hidden", "a:b"] { await fails("create_map", ["name": bad], "can't be used") }
        await fails("create_map", ["name": "x", "folder": "../out"], "can't be used")
        await fails("create_map", ["name": "Half", "open": "yes"], "true or false")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("maps/Half.md").path), "nothing is made when the request is wrong")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("outside"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("maps/door"), withDestinationURL: folder.appendingPathComponent("outside"))
        await fails("create_map", ["name": "x", "folder": "door"], "isn't shared"); await fails("create_map", ["name": "x", "folder": "door/deep"], "isn't shared")

        await fails("trash_map", [:], "Say which map")
        tools.openFiles = { [unowned self] in [folder.appendingPathComponent("maps/work/Plan.md")] }
        await fails("trash_map", ["map": "Plan"], "is open")
    }

    func testBadInputIsExplained() async throws {
        let now = try await revision(), base: JSON = ["map": "Trip", "revision": now, "parent": "0"]
        for (topics, words) in [([] as [Any], "must be a list"), ("x", "must be a list"), ([["note": "n"]], "“title” must be text"), ([" \n "], "is empty"),
                                ([["title": "a", "color": "red"]], "no “color”"), ([["title": "a", "done": "yes"]], "true or false"), ([5], "must be text"),
                                (Array(repeating: "x", count: 1001), "1,000"), ([String(repeating: "x", count: 2001)], "too long")] as [(Any, String)] {
            await fails("add_topics", base.merging(["topics": topics]) { $1 }, words)
        }
        await fails("add_topics", base.merging(["topics": ["a"], "position": 0]) { $1 }, "whole number")
        await fails("edit_topic", ["map": "Trip", "revision": now, "topic": "1"], "Give a new")
        await fails("edit_topic", ["map": "Trip", "revision": now, "topic": "0", "task": "done"], "center")
        await fails("open_map", ["map": "Trip", "view": "sideways"], "one of")
    }

    // MARK: Protocol

    private func session() -> (MCPSession, () -> [JSON]) {
        final class Sent { var lines: [JSON] = [] }
        let sent = Sent()
        let s = MCPSession(tools: tools) { data in
            XCTAssertEqual(data.last, 10); XCTAssertEqual(data.filter { $0 == 10 }.count, 1, "one line per message")
            sent.lines.append(try! JSONSerialization.jsonObject(with: data) as! JSON)
        }
        return (s, { sent.lines })
    }
    private func send(_ s: MCPSession, _ message: JSON) { s.receive(try! JSONSerialization.data(withJSONObject: message)) }
    private func modern(_ id: Any, _ method: String, _ params: JSON = [:]) -> JSON {
        ["jsonrpc": "2.0", "id": id, "method": method, "params": params.merging(["_meta": [
            "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": JSON(),
            "io.modelcontextprotocol/clientInfo": ["name": "new\nclient", "version": "1"]] as JSON]) { $1 }]
    }

    func testCurrentProtocol() async throws {
        let (s, sent) = session()
        send(s, modern("d", "server/discover"))
        XCTAssertEqual((sent()[0]["result"] as! JSON)["supportedVersions"] as? [String], ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"])
        send(s, modern(2, "tools/list"))
        let list = sent()[1]["result"] as! JSON
        XCTAssertEqual(list["resultType"] as? String, "complete"); XCTAssertEqual((list["tools"] as! [JSON]).count, AITools.all.count)
        send(s, modern(3, "tools/call", ["name": "list_maps", "arguments": JSON()]))
        for _ in 0..<100 where sent().count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        let result = sent()[2]["result"] as! JSON
        XCTAssertEqual(sent()[2]["id"] as? Int, 3); XCTAssertEqual(result["isError"] as? Bool, false); XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertNotNil((result["structuredContent"] as! JSON)["maps"]); XCTAssertEqual(s.clientName, "newclient")

        send(s, modern("L", "subscriptions/listen", ["notifications": ["toolsListChanged": true]]))
        XCTAssertEqual(sent()[3]["method"] as? String, "notifications/subscriptions/acknowledged")
        s.settingsChanged(); XCTAssertEqual(sent().count, 4, "nothing changed")
        access.abilities.remove(.add); s.settingsChanged()
        XCTAssertEqual(sent()[4]["method"] as? String, "notifications/tools/list_changed")
        XCTAssertEqual(((sent()[4]["params"] as! JSON)["_meta"] as! JSON)["io.modelcontextprotocol/subscriptionId"] as? String, "L")
        send(s, ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": "L"]])
        access.abilities.insert(.add); s.settingsChanged(); XCTAssertEqual(sent().count, 5)
    }

    func testAIAppsHearWhichMapsThereAre() async throws {
        let (old, toOld) = session(), (new, toNew) = session(), (quiet, toQuiet) = session()
        send(old, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["protocolVersion": "2025-11-25"]])
        send(old, ["jsonrpc": "2.0", "id": 1, "method": "resources/list"])
        send(new, modern("L", "subscriptions/listen", ["notifications": ["resourcesListChanged": true]]))
        send(quiet, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["protocolVersion": "2025-11-25"]])
        func check() { [old, new, quiet].forEach { $0.checkMaps() } }
        check(); XCTAssertEqual([toOld().count, toNew().count, toQuiet().count], [2, 1, 1], "nothing changed")
        try file("maps/New.md", "---\ntype: mindmap\n---\n# New\n")
        check(); check(); XCTAssertEqual([toOld().count, toNew().count, toQuiet().count], [3, 2, 1], "once, and only if it asked")
        XCTAssertEqual(toOld()[2]["method"] as? String, "notifications/resources/list_changed")
        XCTAssertEqual(((toNew()[1]["params"] as! JSON)["_meta"] as! JSON)["io.modelcontextprotocol/subscriptionId"] as? String, "L")
        send(new, ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": "L"]])
        access.abilities.remove(.read); check(); XCTAssertEqual([toOld().count, toNew().count], [4, 2])
    }

    func testOlderProtocolAndErrors() async throws {
        let (s, sent) = session()
        send(s, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "capabilities": JSON(), "clientInfo": ["name": "Old"]]])
        let hello = sent()[0]["result"] as! JSON
        XCTAssertEqual(hello["protocolVersion"] as? String, "2025-06-18"); XCTAssertEqual((hello["serverInfo"] as! JSON)["name"] as? String, "mindmap-markdown")
        send(s, ["jsonrpc": "2.0", "method": "notifications/initialized"]); XCTAssertEqual(sent().count, 1)
        send(s, ["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        XCTAssertNil((sent()[1]["result"] as! JSON)["resultType"])
        access.abilities.remove(.trash); s.settingsChanged()
        XCTAssertEqual(sent()[2]["method"] as? String, "notifications/tools/list_changed"); XCTAssertNil(sent()[2]["params"])
        send(s, ["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "1999-01-01"]])
        XCTAssertEqual((sent()[3]["result"] as! JSON)["protocolVersion"] as? String, "2025-11-25")

        func code(_ i: Int) -> Int? { (sent()[i]["error"] as? JSON)?["code"] as? Int }
        s.receive(Data("{oops".utf8)); XCTAssertEqual(code(4), -32700)
        s.receive(Data("[]".utf8)); XCTAssertEqual(code(5), -32600)
        send(s, ["jsonrpc": "2.0", "id": 3, "method": "completion/complete"]); XCTAssertEqual(code(6), -32601)
        send(s, ["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "rm_rf"]]); XCTAssertEqual(code(7), -32602)
        send(s, ["jsonrpc": "2.0", "id": 5, "method": "ping", "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "1900-01-01"]]])
        XCTAssertEqual(code(8), -32022)
        send(s, ["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "read_map", "arguments": ["map": "nope"]]])
        for _ in 0..<100 where sent().count < 10 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual((sent()[9]["result"] as! JSON)["isError"] as? Bool, true, "a tool's own problem isn't a protocol error")
    }

    func testCancellingStopsAChange() async throws {
        let (s, sent) = session(), now = try await revision(), saved = try text("maps/Trip.md")
        access.ask = .always
        tools.ask = { _ in try? await Task.sleep(for: .milliseconds(200)); return true }
        send(s, modern(1, "tools/call", ["name": "add_topics", "arguments": ["map": "Trip", "revision": now, "parent": "0", "topics": ["late"]]]))
        try await Task.sleep(for: .milliseconds(50))
        send(s, ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 1]])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(try text("maps/Trip.md"), saved); XCTAssertTrue(sent().isEmpty)
    }

    func testDisconnectingCancelsAnOpenQuestion() async throws {
        let (s, sent) = session(), now = try await revision(), saved = try text("maps/Trip.md"), panel = ApprovalPanel()
        access.ask = .always
        // The real queue of questions, without its window.
        panel.showsWindow = false
        tools.ask = { await panel.ask($0) }
        send(s, modern(1, "tools/call", ["name": "add_topics", "arguments": ["map": "Trip", "revision": now, "parent": "0", "topics": ["late"]]]))
        for _ in 0..<100 where panel.waiting.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(panel.waiting.count, 1)
        s.close()
        for _ in 0..<100 where !panel.waiting.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(panel.waiting.isEmpty, "the question goes away")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try text("maps/Trip.md"), saved); XCTAssertTrue(sent().isEmpty)
        // And a question that is answered goes through, once.
        async let yes = panel.ask(.init(client: "c", summary: "s", details: []))
        for _ in 0..<100 where panel.waiting.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let item = panel.waiting[0]
        item.answer(true); item.answer(false)
        let answer = await yes
        XCTAssertTrue(answer)
    }

    // MARK: The real helper, over a real socket

    private var helper: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("mindmap-mcp") }

    private func run(_ arguments: [String], socket: String, input: String = "") async throws -> (status: Int32, out: String, err: String) {
        let p = Process(), i = Pipe(), o = Pipe(), e = Pipe()
        p.executableURL = helper; p.arguments = arguments; p.environment = ["MINDMAP_SOCKET": socket]
        p.standardInput = i; p.standardOutput = o; p.standardError = e
        try p.run()
        i.fileHandleForWriting.write(Data(input.utf8)); try i.fileHandleForWriting.close()
        for _ in 0..<600 where p.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        if p.isRunning { p.terminate(); XCTFail("the helper didn't finish") }
        return (p.terminationStatus, String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                String(decoding: e.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testTheHelperWhenTheAppGoesAway() async throws {
        let socket = folder.appendingPathComponent("r/ai.sock").path, server = AIServer(path: socket, tools: tools); server.update()
        let p = Process(), i = Pipe(), o = Pipe(); p.executableURL = helper; p.environment = ["MINDMAP_SOCKET": socket]; p.standardInput = i; p.standardOutput = o
        try p.run(); defer { p.terminate(); server.stop() }
        final class Out: @unchecked Sendable { private let lock = NSLock(); private var data = Data(); func add(_ d: Data) { lock.lock(); data += d; lock.unlock() }; var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) } }
        let out = Out(); o.fileHandleForReading.readabilityHandler = { out.add($0.availableData) }
        func say(_ s: String) { i.fileHandleForWriting.write(Data((s + "\n").utf8)) }
        func wait(_ words: String, line: UInt = #line) async throws { for _ in 0..<150 where !out.text.contains(words) { try await Task.sleep(for: .milliseconds(20)) }; XCTAssertTrue(out.text.contains(words), out.text, line: line) }
        say(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"Claude Code","version":"1"}}}"#); try await wait(#""id":1"#)
        // A question nobody answers, and then AI access is turned off.
        tools.ask = { _ in try? await Task.sleep(for: .seconds(20)); return false }; access.ask = .always; access.reviews = false
        say(#"{"jsonrpc":"2.0","id":"two","method":"tools/call","params":{"name":"create_map","arguments":{"name":"New"}}}"#); try await Task.sleep(for: .seconds(0.4))
        server.stop(); try await wait("closed the connection"); XCTAssertTrue(out.text.contains(#""id":"two""#))
        // Back on: the app still knows who this is, and the AI app hears one answer to each request.
        server.update(); say(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#); try await wait(#""id":3"#)
        XCTAssertEqual(server.clients, ["Claude Code"]); XCTAssertEqual(out.text.split(separator: "\n").count, 3, out.text); XCTAssertFalse(out.text.contains("hello"))
        o.fileHandleForReading.readabilityHandler = nil
    }

    /// The helper can't start an app in these tests, so an answer means that it didn't need one.
    func testTheHelperGreetsWithoutTheApp() async throws {
        access.notes = "Short titles"
        let place = folder.appendingPathComponent("a"), socket = place.appendingPathComponent("ai.sock").path
        let saved = place.appendingPathComponent("ai-start.json"), aside = folder.appendingPathComponent("aside.json")
        let server = AIServer(path: socket, tools: tools); server.update(); defer { server.stop() }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try String(contentsOf: saved, encoding: .utf8).contains("Trip.md"), "no map is named")
        // Quitting leaves the answers. Turning AI access off removes them.
        server.stop(); XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        try FileManager.default.copyItem(at: saved, to: aside)
        access.isEnabled = false; server.update(); XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        access.isEnabled = true; try FileManager.default.copyItem(at: aside, to: saved)

        let p = Process(), i = Pipe(), o = Pipe(); p.executableURL = helper; p.environment = ["MINDMAP_SOCKET": socket]; p.standardInput = i; p.standardOutput = o
        try p.run(); defer { p.terminate() }
        final class Out: @unchecked Sendable { private let lock = NSLock(); private var data = Data(); func add(_ d: Data) { lock.lock(); data += d; lock.unlock() }
            var all: [JSON] { lock.lock(); defer { lock.unlock() }; return data.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? JSON } } }
        let out = Out(); o.fileHandleForReading.readabilityHandler = { out.add($0.availableData) }
        defer { o.fileHandleForReading.readabilityHandler = nil }
        func say(_ m: JSON) throws { i.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: m) + Data("\n".utf8)) }
        func wait(_ n: Int, line: UInt = #line) async throws { for _ in 0..<150 where out.all.count < n { try await Task.sleep(for: .milliseconds(20)) }; XCTAssertEqual(out.all.count, n, "\(out.all)", line: line) }
        func old(_ id: Int, _ method: String, _ params: JSON = [:]) -> JSON { ["jsonrpc": "2.0", "id": id, "method": method, "params": params] }

        try say(old(0, "initialize", ["protocolVersion": "2025-06-18", "capabilities": JSON(), "clientInfo": ["name": "Claude Code"]]))
        try say(["jsonrpc": "2.0", "method": "notifications/initialized"])
        try say(old(1, "tools/list")); try say(old(2, "prompts/list")); try say(old(3, "resources/list")); try say(old(4, "ping"))
        try say(modern("d", "server/discover")); try say(modern("t", "tools/list"))
        try say(modern("L", "subscriptions/listen", ["notifications": ["toolsListChanged": true, "resourcesListChanged": true]]))
        try await wait(8)
        func result(_ n: Int) -> JSON { out.all[n]["result"] as? JSON ?? [:] }
        XCTAssertEqual(result(0)["protocolVersion"] as? String, "2025-06-18"); XCTAssertTrue((result(0)["instructions"] as? String)?.contains("Short titles") ?? false)
        XCTAssertEqual((result(1)["tools"] as? [JSON])?.count, AITools.all.count); XCTAssertNil(result(1)["resultType"])
        XCTAssertEqual((result(2)["prompts"] as? [JSON])?.count, AIPrompt.all.count); XCTAssertEqual((result(3)["resources"] as? [JSON])?.count, 0)
        XCTAssertEqual(out.all[4]["id"] as? Int, 4); XCTAssertNotNil(result(5)["supportedVersions"]); XCTAssertEqual(result(6)["resultType"] as? String, "complete")
        XCTAssertEqual(out.all[7]["method"] as? String, "notifications/subscriptions/acknowledged")
        // Real work needs the app, which can't be started here.
        try say(old(5, "tools/call", ["name": "list_maps", "arguments": JSON()])); try await wait(9)
        XCTAssertNotNil(out.all[8]["error"])

        // The app opens with one ability less. The next tool reaches it, and the AI app hears what's different.
        access.abilities.remove(.trash); server.update()
        try say(old(6, "tools/call", ["name": "list_maps", "arguments": JSON()])); try await wait(14)
        XCTAssertEqual(server.clients, ["newclient"], "both introductions reached the app, and the last one counts")
        XCTAssertEqual(out.all[9...].compactMap { $0["method"] as? String }.sorted(),
                       ["notifications/resources/list_changed", "notifications/resources/list_changed", "notifications/tools/list_changed", "notifications/tools/list_changed"])
        XCTAssertTrue(out.all[9...].contains { $0["id"] as? Int == 6 && $0["result"] != nil })
        // The subscription reached the app too.
        access.abilities.remove(.add); server.update(); try await wait(16)
    }

    /// The current protocol lets an AI app give its name once, in `server/discover`.
    func testTheAppLearnsWhoWasGreetedWithoutIt() async throws {
        let socket = folder.appendingPathComponent("b/ai.sock").path, server = AIServer(path: socket, tools: tools); server.update(); server.stop()
        defer { server.stop() }
        let p = Process(), i = Pipe(), o = Pipe(); p.executableURL = helper; p.environment = ["MINDMAP_SOCKET": socket]; p.standardInput = i; p.standardOutput = o
        try p.run(); defer { p.terminate() }
        let greeted = expectation(description: "greeted"), answered = expectation(description: "answered")
        o.fileHandleForReading.readabilityHandler = {
            let text = String(decoding: $0.availableData, as: UTF8.self)
            if text.contains("supportedVersions") { greeted.fulfill() }
            if text.contains("structuredContent") { answered.fulfill() }
        }
        defer { o.fileHandleForReading.readabilityHandler = nil }
        func say(_ m: JSON) throws { i.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: m) + Data("\n".utf8)) }
        try say(modern(1, "server/discover")); await fulfillment(of: [greeted], timeout: 5)
        server.update()
        try say(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "list_maps", "arguments": JSON(),
                 "_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28"]] as JSON])
        await fulfillment(of: [answered], timeout: 5)
        XCTAssertEqual(server.clients, ["newclient"])
    }

    func testTheHelperEndToEnd() async throws {
        let socket = folder.appendingPathComponent("s/ai.sock").path, server = AIServer(path: socket, tools: tools)
        var r = try await run([], socket: socket, input: #"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"# + "\n")
        XCTAssertTrue(r.out.contains(#""id":7"#) && r.out.contains("AI Access"), "says why when it's off: \(r.out)")
        server.update()
        defer { server.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertThrowsError(try SocketListener(path: socket), "a second copy can't take over")

        r = try await run([], socket: socket, input: [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"T","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search_maps","arguments":{"query":"shibuya"}}}"#].joined(separator: "\n") + "\n")
        let lines = r.out.split(separator: "\n")
        XCTAssertEqual(lines.count, 2, r.out); XCTAssertTrue(lines.last?.contains("Shibuya") ?? false)

        r = try await run(["tools"], socket: socket); XCTAssertEqual(r.status, 0); XCTAssertTrue(r.out.contains("add_topics"))
        r = try await run(["call", "read_map", #"{"map":"Plan"}"#], socket: socket); XCTAssertEqual(r.status, 0); XCTAssertTrue(r.out.contains("ship it"))
        r = try await run(["call", "read_map", "-"], socket: socket, input: #"{"map":"none"}"#); XCTAssertEqual(r.status, 1); XCTAssertTrue(r.err.contains("no map called")); XCTAssertEqual(r.out, "")
        r = try await run(["bogus"], socket: socket); XCTAssertEqual(r.status, 2)

        access.isEnabled = false; server.update()
        r = try await run(["tools"], socket: socket); XCTAssertEqual(r.status, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket))
    }
}
