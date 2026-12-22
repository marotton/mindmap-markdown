import SwiftUI
import XCTest
@testable import MindmapMarkdown

/// The tools beyond reading and single changes: decisions, private topics, batches and setup.
@MainActor final class AIToolTests: XCTestCase {
    private var folder: URL!
    private var access = AIAccess()
    private var asked: [AITools.Question] = []
    private var recorded: [String] = []
    private var tools: AITools!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ait-" + UUID().uuidString.prefix(8)).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        access = AIAccess(isEnabled: true, abilities: Set(AIAccess.Ability.allCases), ask: .never, folder: folder, showsChanges: false)
        tools = AITools()
        tools.access = { [unowned self] in access }
        tools.ask = { [unowned self] in asked.append($0); return true }
        tools.openMap = { _ in }
        tools.openFiles = { [] }
        tools.record = { [unowned self] in recorded.append("\($0.lastPathComponent) \($1) \($2)") }
        asked = []; recorded = []
        try file("Trip", "# Trip\n\n## Tokyo\n\n- [ ] Museum #early\n- [x] Shibuya\n\n## Food\n\n- Ramen #early #cheap\n\n  A very long story about noodles that ends with the word broth.\n\n- Sushi\n")
        try file("Plan", "# Plan\n\n- [ ] ship it #work/now\n- secret thing #private\n  - under it\n- [ ] later\n")
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".md") }
    private func file(_ name: String, _ text: String, top: String = "") throws { try "---\ntype: mindmap\n\(top)---\n\(text)".write(to: url(name), atomically: true, encoding: .utf8) }
    private func text(_ name: String) throws -> String { try String(contentsOf: url(name), encoding: .utf8) }
    @discardableResult private func call(_ name: String, _ arguments: JSON = [:], as client: String = "Test") async throws -> JSON {
        try await tools.call(AITools.all.first { $0.name == name }!, arguments, client: client)
    }
    private func fails(_ name: String, _ arguments: JSON, _ words: String, line: UInt = #line) async {
        do { let r = try await call(name, arguments); XCTFail("should fail: \(r)", line: line) }
        catch { let m = (error as? AITools.Problem)?.message ?? error.localizedDescription; XCTAssertTrue(m.contains(words), m, line: line) }
    }
    private func revision(_ map: String = "Trip") async throws -> String { try await call("read_map", ["map": map])["revision"] as! String }
    private func titles(_ found: JSON) -> [String] { (found["matches"] as! [JSON]).map { $0["title"] as! String } }

    /// A map as if it were open in a window.
    private func open(_ name: String) throws -> (MindMapDocument, UndoManager) {
        let doc = MindMapDocument(root: try MapStore.read(url(name)).root), undo = UndoManager(), path = url(name).path
        undo.groupsByEvent = false
        tools.document = { $0.path == path ? (doc, nil) : nil }
        return (doc, undo)
    }

    // MARK: Privacy

    func testLinesToPrivateTopicsStayPrivate() async throws {
        try file("Move", "# Move\n\n- Move house [[#^aaaa22|because we split up]] [[#^bbbb22|soon]]\n- Divorce #private ^aaaa22\n- Pack ^bbbb22\n")
        for format in ["topics", "markdown", "list", "mermaid", "opml"] {
            let out = MCPSession.text(try await call("read_map", ["map": "Move", "format": format])); XCTAssertFalse(out.contains("split up") || out.contains("Divorce"), format)
        }
        let whole = try await call("read_map", ["map": "Move", "format": "markdown"]); XCTAssertTrue((whole["markdown"] as! String).contains("[[#^bbbb22|soon]]"))
        let branch = try await call("read_map", ["map": "Move", "format": "markdown", "topic": "1"]); XCTAssertFalse((branch["markdown"] as! String).contains("split up"))
        XCTAssertFalse(try XCTUnwrap(tools.resource("mindmap://map/Move.md")).contains("split up"))
    }

    func testPrivateMapsAreNotNamed() async throws {
        for name in ["Home", "Therapy"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        try file("Home/Budget", "# Budget\n\n- a\n"); try file("Therapy/Budget", "# Budget\n\n- b\n", top: "ai: false # keep out\n"); try file("Therapy/Diary", "# D\n", top: "ai: false\n")
        let found = try await call("read_map", ["map": "budget"]); XCTAssertEqual(found["map"] as? String, "Home/Budget.md")
        do { _ = try await call("read_map", ["map": "diary"]); XCTFail() } catch { let m = (error as! AITools.Problem).message; XCTAssertTrue(m.contains("“diary”")); XCTAssertFalse(m.contains("Therapy"), m) }
        access.hidesPrivate = false; await fails("read_map", ["map": "budget"], "Therapy/Budget.md")
    }

    func testABranchStaysPrivateInItsOwnMap() throws {
        let here = url("Trip"), id = { (doc: MindMapDocument) in doc.root.children[0].children[0].id }
        func moved(_ top: String, _ title: String, _ name: String) throws -> String {
            try file("Source", "# S\n\n## \(title)\n\n- Diagnosis\n  - x\n", top: top)
            let map = try MapStore.read(url("Source")), doc = MindMapDocument(root: map.root, frontMatter: map.frontMatter)
            try BranchMover.move(id(doc), in: doc, undo: nil, to: url(name), from: here, library: folder); return try text(name)
        }
        XCTAssertTrue(try moved("", "Health #private", "One").contains("\nai: false\n")); XCTAssertTrue(try moved("ai: no\n", "Health", "Two").contains("\nai: false\n"))
        XCTAssertFalse(try moved("", "Health", "Three").contains("ai:"))
    }

    // MARK: Files

    func testMapsEndingInMarkdown() async throws {
        let file = folder.appendingPathComponent("Long.markdown"); try "---\ntype: mindmap\n---\n# Long\n\n- [ ] [[Trip]]\n".write(to: file, atomically: true, encoding: .utf8)
        for name in ["Long", "long.markdown"] { let map = try await call("read_map", ["map": name]); XCTAssertEqual(map["map"] as? String, "Long.markdown") }
        let link = TopicLink(file: file, topic: MindNode(title: "x")); XCTAssertEqual(TopicLink(link.url), link)
        let files = MapLibrary.markdownFiles(in: folder); XCTAssertEqual(files.count, 3)
        for text in ["[[Long]]", "[[long.markdown]]"] { XCTAssertEqual(MapLink.find(in: text)[0].resolve(from: url("Trip"), in: files)?.lastPathComponent, "Long.markdown") }
        XCTAssertEqual(MapLink.target(for: file, from: url("Trip"), library: folder, in: files), "Long")
    }

    func testAChangeToAClosedMapCanBeTakenBack() async throws {
        access.reviews = false; access.showsChanges = false
        try "---\ntype: mindmap\n---\n- milk\n".write(to: url("Groceries"), atomically: true, encoding: .utf8)
        let day = DateComponents(calendar: .init(identifier: .gregorian), year: 2026, month: 3, day: 4, hour: 12).date!
        try FileManager.default.setAttributes([.creationDate: day], ofItemAtPath: url("Groceries").path)
        try Capture.add("eggs", toFile: url("Groceries"))
        let saved = try text("Groceries"); XCTAssertTrue(saved.contains("# Groceries\n") && saved.contains("created: 2026-03-04"), saved)
        let versions = MapVersion.all(of: url("Groceries")); XCTAssertEqual(versions.count, 1)
        XCTAssertEqual(versions.first?.load(name: "Groceries")?.children.map(\.title), ["milk"])
    }

    func testDecisionsAfterARename() async throws {
        access.reviews = true
        let (doc, _) = try open("Trip"), rev = try await revision()
        try await call("edit_topic", ["map": "Trip", "revision": rev, "topic": "1", "title": "Kyoto"]); doc.discard(nil, reason: "no")
        try FileManager.default.moveItem(at: url("Trip"), to: url("Japan"))
        let path = url("Japan").path; tools.document = { $0.path == path ? (doc, nil) : nil }
        var out = try await call("get_decisions", ["map": "Japan"]); XCTAssertEqual((out["decisions"] as! [JSON]).map { $0["reason"] as? String }, ["no"])
        tools.document = { _ in nil }; tools.fileMoved(from: url("Trip"), to: url("Japan"))
        out = try await call("get_decisions", ["map": "Japan"]); XCTAssertEqual((out["decisions"] as! [JSON]).count, 1, "also after it closes")

        let log = AIChangeLog(folder.appendingPathComponent("log.json")), then = Date(); log.record(url("Trip"), client: "Claude", count: 2, date: then)
        log.move(AIChangeLog.key(url("Trip")), to: url("Japan"))
        for l in [log, AIChangeLog(folder.appendingPathComponent("log.json"))] { XCTAssertEqual(l.summary(url("Japan"), after: .distantPast, through: then.addingTimeInterval(1)), "Claude: 2 changes") }
    }

    // MARK: Finding

    func testSearch() async throws {
        let early = try await call("search_maps", ["tags": ["#Early"]])
        XCTAssertEqual(titles(early), ["Museum #early", "Ramen #early #cheap"])
        var found = try await call("search_maps", ["tags": ["early", "cheap"], "every_tag": true]); XCTAssertEqual(titles(found), ["Ramen #early #cheap"])
        found = try await call("search_maps", ["task": "open"]); XCTAssertEqual(titles(found), ["ship it #work/now", "later", "Museum #early"])
        found = try await call("search_maps", ["task": "open", "map": "Trip", "tags": ["early"]]); XCTAssertEqual(titles(found), ["Museum #early"])
        found = try await call("search_maps", ["task": "done"]); XCTAssertEqual(titles(found), ["Shibuya"])
        found = try await call("search_maps", ["tags": ["work"]]); XCTAssertEqual(titles(found), ["ship it #work/now"], "a tag includes the ones in it")
        found = try await call("search_maps", ["query": "BROTH"])
        let hit = (found["matches"] as! [JSON])[0]
        XCTAssertEqual(hit["under"] as? String, "Trip > Food"); XCTAssertEqual(hit["id"] as? String, "2.1"); XCTAssertTrue((hit["note"] as! String).contains("broth"))
        XCTAssertNil(found["more"])
        found = try await call("search_maps", ["query": "i", "limit": 2])
        XCTAssertEqual(titles(found).count, 2); XCTAssertGreaterThan(found["total"] as! Int, 2); XCTAssertNotNil(found["more"], "says when some are left out")
        await fails("search_maps", [:], "Give words")
        let excerpt = AITools.excerpt(String(repeating: "x ", count: 300) + "needle" + String(repeating: " y", count: 300), around: "needle")
        XCTAssertTrue(excerpt.contains("needle") && excerpt.hasPrefix("…") && excerpt.hasSuffix("…") && excerpt.count < 170, excerpt)
    }

    func testListing() async throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url("Plan").path)
        var list = try await call("list_maps")["maps"] as! [JSON]
        XCTAssertEqual(list.map { $0["map"] as! String }, ["Plan.md", "Trip.md"])
        XCTAssertEqual(list[0]["changed"] as? String, "2023-11-14"); XCTAssertEqual(list[0]["tasks_to_do"] as? Int, 2); XCTAssertEqual(list[0]["topics"] as? Int, 2, "private ones don't count")
        XCTAssertEqual(list[1]["tags"] as? [String: Int], ["early": 2, "cheap": 1])
        list = try await call("list_maps", ["sort": "recent"])["maps"] as! [JSON]; XCTAssertEqual(list.map { $0["map"] as! String }, ["Trip.md", "Plan.md"])
        list = try await call("list_maps", ["changed_since": "2024-01-01"])["maps"] as! [JSON]; XCTAssertEqual(list.count, 1)
        let one = try await call("list_maps", ["limit": 1]); XCTAssertEqual(one["total"] as? Int, 2); XCTAssertNotNil(one["more"])
        for bad in ["yesterday", "2024-13-01", "2024-1-1"] { await fails("list_maps", ["changed_since": bad], "must be a date") }
    }

    func testOtherFormatsAndPicture() async throws {
        let list = try await call("read_map", ["map": "Trip", "topic": "1", "format": "list"])["text"] as! String
        XCTAssertEqual(list, "- Tokyo\n  - [ ] Museum #early\n  - [x] Shibuya\n")
        let chart = try await call("read_map", ["map": "Plan", "format": "mermaid"])["text"] as! String
        XCTAssertTrue(chart.hasPrefix("mindmap\n")); XCTAssertFalse(chart.contains("secret"))
        let opml = try await call("read_map", ["map": "Plan", "format": "opml"])["text"] as! String; XCTAssertTrue(opml.contains("ship it")); XCTAssertFalse(opml.contains("secret"))
        let shot = try await call("get_image", ["map": "Trip", "view": "right"])
        let data = try XCTUnwrap(Data(base64Encoded: shot[AITools.pictureKey] as! String)), rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(rep.pixelsWide, shot["width"] as? Int); XCTAssertLessThanOrEqual(max(rep.pixelsWide, rep.pixelsHigh), 1601)
        if let out = ProcessInfo.processInfo.environment["OUT"] { try data.write(to: URL(fileURLWithPath: out + "/aiview.png")) }
        try file("Loose", "# Loose\n\n## A\n\n- b\n"); let bare = try await call("get_image", ["map": "Loose"])
        try file("Loose", "# Loose\n\n## A\n\n- b\n\n## Inbox\n\n- a thought that is not sorted yet\n"); let full = try await call("get_image", ["map": "Loose"])
        XCTAssertGreaterThan(full["width"] as! Int, bare["width"] as! Int, "the brain dump is in the picture")
        try file("Big", "# Big\n\n" + (1...400).map { "- topic number \($0)" }.joined(separator: "\n") + "\n")
        let big = try await call("get_image", ["map": "Big"])
        XCTAssertLessThanOrEqual(max(big["width"] as! Int, big["height"] as! Int), 1601); XCTAssertNotNil(big["hint"])
    }

    // MARK: Private topics

    func testPrivateTopicsStayPrivate() async throws {
        let read = try await call("read_map", ["map": "Plan"]), now = read["revision"] as! String
        XCTAssertEqual(((read["topic"] as! JSON)["topics"] as! [JSON]).map { $0["id"] as! String }, ["1", "3"], "the others keep their places")
        XCTAssertFalse("\(read)".contains("secret")); XCTAssertFalse("\(read)".contains("under it"))
        let shallow = try await call("read_map", ["map": "Plan", "depth": 1]); XCTAssertFalse("\(shallow)".contains("secret"))
        let markdown = try await call("read_map", ["map": "Plan", "format": "markdown"]); XCTAssertFalse("\(markdown)".contains("secret"))
        for query in ["secret", "under"] { let r = try await call("search_maps", ["query": query]); XCTAssertEqual(r["total"] as? Int, 0) }
        XCTAssertNil(tools.resource(AITools.uri("Plan.md"))?.range(of: "secret"))
        for id in ["2", "2.1"] {
            await fails("read_map", ["map": "Plan", "topic": id], "no topic"); await fails("get_image", ["map": "Plan", "topic": id], "no topic")
            await fails("edit_topic", ["map": "Plan", "revision": now, "topic": id, "title": "x"], "no topic")
            await fails("delete_topics", ["map": "Plan", "revision": now, "topics": [id]], "no topic")
            await fails("add_topics", ["map": "Plan", "revision": now, "parent": id, "topics": ["x"]], "no topic")
            await fails("move_topic", ["map": "Plan", "revision": now, "topic": "1", "parent": id], "no topic")
            await fails("change_map", ["map": "Plan", "revision": now, "changes": [["action": "delete", "topic": id]]], "no topic")
        }
        try file("Nested", "# Nested\n\n## A\n\n- b #private/x\n\n## C\n\n- d\n")
        await fails("delete_topics", ["map": "Nested", "revision": try! await revision("Nested"), "topics": ["1"]], "something private")
        await fails("move_topic", ["map": "Nested", "revision": try! await revision("Nested"), "topic": "1", "parent": "2"], "only the person can move")
        // Changing what's around it leaves it alone.
        try await call("add_topics", ["map": "Plan", "revision": now, "parent": "0", "topics": ["new"], "position": 2])
        XCTAssertTrue(try text("Plan").contains("- secret thing #private\n  - under it"))
        // Whole maps.
        try file("Diary", "# Diary\n\n- x\n", top: "ai: no\n"); try file("Diary2", "# Mine #private\n\n- x\n")
        let maps = try await call("list_maps")["maps"] as! [JSON]
        XCTAssertFalse("\(maps)".contains("Diary")); XCTAssertFalse("\(tools.resources())".contains("Diary")); XCTAssertNil(tools.resource(AITools.uri("Diary.md")))
        for name in ["Diary", "Diary2"] {
            await fails("read_map", ["map": name], "no map called"); await fails("open_map", ["map": name], "no map called"); await fails("trash_map", ["map": name], "no map called")
            await fails("capture", ["map": name, "thoughts": ["x"]], "no map called")
        }
        access.hidesPrivate = false
        let all = try await call("read_map", ["map": "Plan"]); XCTAssertTrue("\(all)".contains("secret"))
        let diary = try await call("read_map", ["map": "Diary"]); XCTAssertTrue("\(diary)".contains("x"))
    }

    func testBecomingPrivateWhileAQuestionIsOpen() async throws {
        access.ask = .always
        for (body, top) in [("# Trip #private\n\n- x\n", ""), ("# Trip\n\n- x\n", "ai: false\n")] {
            try file("Trip", "# Trip\n\n- x\n")
            let now = try await revision()
            tools.ask = { [unowned self] _ in try? file("Trip", body, top: top); return true }
            await fails("capture", ["map": "Trip", "thoughts": ["y"]], "no map called"); XCTAssertFalse(try text("Trip").contains("- y"))
            try file("Trip", "# Trip\n\n- x\n"); await fails("add_topics", ["map": "Trip", "revision": now, "parent": "0", "topics": ["y"]], "no map called")
            try file("Trip", "# Trip\n\n- x\n"); await fails("trash_map", ["map": "Trip"], "no map called"); XCTAssertNoThrow(try text("Trip"))
        }
    }

    // MARK: Several changes

    func testSeveralChangesAtOnce() async throws {
        let done = try await call("change_map", ["map": "Trip", "revision": revision(), "changes": [
            ["action": "add", "parent": "0", "topics": ["Trains"], "as": "t", "position": 1],
            ["action": "add", "parent": "t", "text": "- Pass\n  - 7 days\n- Suica"],
            ["action": "move", "topic": "2.2", "parent": "t"],
            ["action": "edit", "topic": "1.1", "title": "Ghibli", "task": "done"],
            ["action": "connect", "from": "2.1", "to": "t", "label": "near"],
            ["action": "delete", "topic": "1.2"],
        ] as [JSON]])
        XCTAssertTrue(try text("Trip").contains("# Trip\n\n## Trains ^"))
        XCTAssertTrue(try text("Trip").contains("### Pass\n\n- 7 days\n\n### Suica\n\n### Sushi\n\n## Tokyo\n\n- [x] Ghibli\n\n## Food"))
        XCTAssertEqual((done["changed"] as! [JSON])[0]["id"] as? String, "1"); XCTAssertEqual(recorded, ["Trip.md Test 7"])
        let now = done["revision"] as! String, saved = try text("Trip")
        func bad(_ changes: [JSON], _ words: String, line: UInt = #line) async { await fails("change_map", ["map": "Trip", "revision": now, "changes": changes], words, line: line) }
        await bad([["action": "edit", "topic": "1", "title": "A"], ["action": "edit", "topic": "99", "title": "B"]], "Change 2: There's no topic")
        await bad([["action": "delete", "topic": "1"], ["action": "edit", "topic": "1.1", "title": "B"]], "Change 2: “1.1” was deleted")
        await bad([["action": "paint", "topic": "1"]], "must be one of"); await bad([], "1 to 200"); await bad([["action": "edit", "topic": "1", "colour": "red"]], "no “colour”")
        await bad([["action": "add", "parent": "0", "topics": ["a", "b"], "as": "x"]], "only one"); await bad([["action": "add", "parent": "0", "topics": ["a"], "as": "1"]], "already means")
        await bad([["action": "delete", "topic": "0"]], "center"); await bad([["action": "move", "topic": "1", "parent": "1.1"]], "into itself")
        await bad([["action": "add", "parent": "0", "topics": ["a"], "text": "b"]], "not both"); await bad([["action": "add", "parent": "0"]], "is missing")
        XCTAssertEqual(try text("Trip"), saved, "all or none")
        await fails("change_map", ["map": "Trip", "revision": "old", "changes": [["action": "delete", "topic": "1"]]], "changed since")
        // Each change needs its own ability, and asking covers them together.
        access.abilities.remove(.delete)
        await bad([["action": "delete", "topic": "1"]], "“Delete topics” is turned off")
        XCTAssertTrue(tools.available.contains { $0.name == "change_map" })
        access.abilities = [.read, .delete]; access.ask = .removing
        await bad([["action": "edit", "topic": "1", "title": "A"]], "turned off")
        try await call("change_map", ["map": "Trip", "revision": now, "reason": "tidy", "changes": [["action": "delete", "topic": "1"], ["action": "delete", "topic": "2"]]])
        XCTAssertEqual(asked.last?.details.first, "Why: tidy")
        access.abilities = [.read]; XCTAssertFalse(tools.available.contains { $0.name == "change_map" })
    }

    func testCapturing() async throws {
        try await call("capture", ["map": "Trip", "thoughts": ["Pocket wifi", "Cash\nor card"]])
        XCTAssertTrue(try text("Trip").hasSuffix("## Inbox\n\n- Pocket wifi\n- Cash or card\n"))
        try await call("capture", ["map": "Trip", "thoughts": ["Umbrella"]])
        XCTAssertTrue(try text("Trip").hasSuffix("- Cash or card\n- Umbrella\n"))
        await fails("capture", ["map": "Trip", "thoughts": []], "is missing"); await fails("capture", ["map": "Trip", "thoughts": [" "]], "is empty")
        let made = try await call("create_map", ["name": "New", "text": "Pros:\n- a\n\nCons:\n- b"])
        XCTAssertEqual(made["map"] as? String, "New.md"); XCTAssertTrue(try text("New").contains("## Pros\n\n- a\n\n## Cons\n\n- b"))
    }

    // MARK: Decisions

    func testTheAIHearsWhatWasDecided() async throws {
        access.reviews = true
        let (doc, _) = try open("Trip")
        try await call("change_map", ["map": "Trip", "revision": revision(), "reason": "More food", "changes": [
            ["action": "add", "parent": "2", "topics": ["Curry"]], ["action": "add", "parent": "2", "topics": ["Udon"]], ["action": "delete", "topic": "2.2"]] as [JSON]])
        try await call("capture", ["map": "Trip", "thoughts": ["Other"]], as: "Someone else")
        let s = doc.review.suggestions
        XCTAssertEqual(s.count, 4); XCTAssertEqual(Set(s.prefix(3).map(\.group)).count, 1); XCTAssertNotEqual(s[3].group, s[0].group); XCTAssertEqual(s[0].reason, "More food")
        XCTAssertEqual(s[3].edit.summary(in: doc.review.display), "add “Other” to the brain dump")
        doc.keep([s[0].id], undo: nil); doc.discard(s[1].id, reason: "too heavy")
        var answer = try await call("get_decisions", ["map": "Trip"])
        var list = answer["decisions"] as! [JSON]
        XCTAssertEqual(list.map { $0["decision"] as! String }, ["kept", "discarded", "waiting"]); XCTAssertEqual(list[1]["reason"] as? String, "too heavy")
        XCTAssertEqual(list[0]["change"] as? String, "add “Curry” under “Food”"); XCTAssertEqual(list[0]["topic"] as? String, "2.2"); XCTAssertEqual(answer["waiting"] as? Int, 1)
        // Waiting ends as soon as everything is decided.
        Task { try await Task.sleep(for: .milliseconds(300)); doc.apply("Delete", undo: nil) { map in _ = map.remove(map.children[1].children[1].id) } }
        let start = Date()
        answer = try await call("get_decisions", ["map": "Trip", "wait_seconds": 20]); list = answer["decisions"] as! [JSON]
        XCTAssertLessThan(Date().timeIntervalSince(start), 5); XCTAssertEqual(list[2]["decision"] as? String, "no_longer_possible")
        // Taking back, and closing the map.
        try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "2", "topics": ["Mochi"]])
        let taken = try await call("withdraw_changes", ["map": "Trip"]); XCTAssertEqual(taken["withdrawn"] as? Int, 1)
        XCTAssertEqual(doc.review.suggestions.map(\.client), ["Someone else"], "only its own")
        try await call("add_topics", ["map": "Trip", "revision": revision(), "parent": "2", "topics": ["Mochi"]])
        tools.document = { _ in nil }
        list = try await call("get_decisions", ["map": "Trip"])["decisions"] as! [JSON]
        XCTAssertEqual(list.last?["decision"] as? String, "map_closed_first"); XCTAssertEqual(list.count, 4)
        let nothing = try await call("get_decisions", ["map": "Plan"]); XCTAssertTrue((nothing["decisions"] as! [JSON]).isEmpty)
    }

    func testReplacedSuggestionsAreOneDecision() throws {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A"), MindNode(title: "B")])), a = doc.root.children[0].id
        doc.suggest([.edit(a, title: "x", note: nil, task: nil)], client: "C", reason: "one"); doc.suggest([.edit(a, title: "y", note: nil, task: nil)], client: "C", reason: "two")
        XCTAssertEqual(doc.log.entries.map(\.summary), ["change “A”: rename it “y”"]); XCTAssertEqual(doc.review.suggestions[0].reason, "two")
        doc.suggest([.move(a, parent: doc.root.children[1].id, before: nil)], client: "C"); doc.suggest([.move(a, parent: doc.root.id, before: nil)], client: "C")
        XCTAssertEqual(doc.log.entries.count, 2)
        var kept: [String] = []; doc.onKept = { kept.append("\($0) \($1)") }
        doc.keep(doc.review.suggestions.map(\.id), undo: nil)
        XCTAssertEqual(doc.log.entries.map(\.outcome), [.kept, .kept]); XCTAssertEqual(kept, ["C 2"])
        let groups = ReviewList.groups([Suggestion(client: "C", edit: .delete(a)), Suggestion(client: "D", edit: .delete(a))], in: doc.root, old: doc.root)
        XCTAssertEqual(groups.map(\.client), ["C", "D"])
    }

    func testDiscardingTakesWhatBuiltOnIt() {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A")])), new = MindNode(title: "new")
        doc.suggest([.add(new, parent: doc.root.id, before: nil), .move(doc.root.children[0].id, parent: new.id, before: nil)], client: "C")
        doc.discard(doc.review.suggestions[0].id, reason: "no")
        XCTAssertTrue(doc.review.suggestions.isEmpty); XCTAssertEqual(doc.log.entries.map(\.outcome), [.discarded, .impossible])
    }

    func testTwoAIAppsStayApart() throws {
        let doc = MindMapDocument(root: MindNode(title: "M", children: [MindNode(title: "A")])), a = doc.root.children[0].id, new = MindNode(title: "new")
        doc.suggest([.edit(a, title: "one", note: nil, task: nil), .add(new, parent: a, before: nil)], client: "C"); doc.suggest([.edit(a, title: "two", note: nil, task: nil), .add(MindNode(title: "kid"), parent: new.id, before: nil)], client: "D")
        XCTAssertEqual(doc.review.suggestions.map(\.client), ["C", "C", "D", "D"]); XCTAssertEqual(doc.review.draft.children[0].title, "two")
        XCTAssertEqual(doc.withdraw("C"), 2)
        XCTAssertEqual(doc.log.entries.map { "\($0.client) \($0.outcome.rawValue)" }, ["D waiting", "D no_longer_possible"]); XCTAssertEqual(doc.review.draft.children[0].title, "two")
        // Keeping one that builds on the other app's change keeps that too, and says so to each.
        doc.suggest([.add(new, parent: a, before: nil)], client: "C"); doc.suggest([.add(MindNode(title: "kid"), parent: new.id, before: nil)], client: "D")
        doc.keep([doc.review.suggestions.last!.id], undo: nil)
        XCTAssertEqual(doc.root.children[0].children[0].children.map(\.title), ["kid"]); XCTAssertEqual(doc.log.entries.suffix(2).map(\.outcome), [.kept, .kept])
    }

    func testVersionHistoryNamesTheAI() {
        let store = folder.appendingPathComponent("log/ai.json"), log = AIChangeLog(store), f = url("Trip"), t = Date()
        log.record(f, client: "Claude", count: 2, date: t); log.record(f, client: "Claude", count: 1, date: t + 5); log.record(f, client: "Codex", count: 1, date: t + 6)
        log.record(url("Plan"), client: "Claude", count: 9, date: t)
        for l in [log, AIChangeLog(store)] {
            XCTAssertEqual(l.summary(f, after: t - 1, through: t + 9), "Claude: 3 changes, Codex: 1 change"); XCTAssertEqual(l.summary(f, after: t, through: t + 5), "Claude: 1 change")
            XCTAssertNil(l.summary(f, after: t + 7, through: t + 9))
        }
    }

    // MARK: The protocol

    func testPicturesPromptsAndResources() async throws {
        var sent: [JSON] = []
        let s = MCPSession(tools: tools) { sent.append(try! JSONSerialization.jsonObject(with: $0) as! JSON) }
        func ask(_ method: String, _ params: JSON = [:]) async throws -> JSON {
            let count = sent.count
            s.receive(try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": count, "method": method, "params": params.merging(["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28"]]) { $1 }]))
            for _ in 0..<200 where sent.count == count { try await Task.sleep(for: .milliseconds(10)) }
            return try XCTUnwrap(sent.last)
        }
        func result(_ m: JSON) throws -> JSON { try XCTUnwrap(m["result"] as? JSON, "\(m)") }
        access.notes = "Short titles, please."
        let hello = try result(await ask("server/discover"))
        XCTAssertEqual(Set((hello["capabilities"] as! JSON).keys), ["tools", "prompts", "resources"]); XCTAssertTrue((hello["instructions"] as! String).hasSuffix("Short titles, please."))
        XCTAssertTrue(MCPSession.instructions.prefix(512).contains("why"), "what matters fits where every AI app looks")

        let shot = try result(await ask("tools/call", ["name": "get_image", "arguments": ["map": "Trip"]])), content = shot["content"] as! [JSON]
        XCTAssertEqual(content.map { $0["type"] as! String }, ["text", "image"]); XCTAssertEqual(content[1]["mimeType"] as? String, "image/png")
        XCTAssertNil((shot["structuredContent"] as! JSON)[AITools.pictureKey]); XCTAssertLessThan((content[0]["text"] as! String).count, 300)

        let prompts = try result(await ask("prompts/list")); XCTAssertEqual((prompts["prompts"] as! [JSON]).count, AIPrompt.all.count); XCTAssertEqual(prompts["resultType"] as? String, "complete")
        let one = try result(await ask("prompts/get", ["name": "ask_questions", "arguments": ["map": "Trip", "topic": "Food"]]))
        let words = ((one["messages"] as! [JSON])[0]["content"] as! JSON)["text"] as! String
        XCTAssertTrue(words.contains("the topic “Food” in the mind map “Trip”"), words); XCTAssertFalse(words.contains("\n"))
        for p in AIPrompt.all { XCTAssertGreaterThan(p.message([:]).count, 80) }
        let none = try await ask("prompts/get", ["name": "nope"]); XCTAssertEqual((none["error"] as! JSON)["code"] as? Int, -32602)

        try file("Café & co", "# Café\n\n- x\n")
        let maps = try result(await ask("resources/list"))["resources"] as! [JSON]
        XCTAssertEqual(maps.count, 3); let uri = maps.first { ($0["name"] as! String).hasPrefix("Caf") }!["uri"] as! String
        XCTAssertNotNil(URL(string: uri)); XCTAssertFalse(uri.contains(" "))
        let read = try result(await ask("resources/read", ["uri": uri])); XCTAssertTrue(((read["contents"] as! [JSON])[0]["text"] as! String).contains("# Café"))
        for bad in ["mindmap://map/../secret.md", "file:///etc/hosts", ""] { let r = try await ask("resources/read", ["uri": bad]); XCTAssertEqual((r["error"] as! JSON)["code"] as? Int, -32602) }
        let templates = try result(await ask("resources/templates/list")); XCTAssertEqual((templates["resourceTemplates"] as! [JSON]).count, 1)
        access.abilities.remove(.read)
        let hidden = try result(await ask("resources/list")); XCTAssertTrue((hidden["resources"] as! [JSON]).isEmpty)
    }

    // MARK: Setup

    func testConnectingClaudeDesktop() throws {
        let home = folder.appendingPathComponent("Claude"), config = home.appendingPathComponent("claude_desktop_config.json")
        XCTAssertThrowsError(try AISetup.connectClaudeDesktop(config, helper: "/h")) { XCTAssertTrue($0.localizedDescription.contains("Install Claude")) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        func servers() throws -> JSON { (try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as! JSON)["mcpServers"] as! JSON }
        try AISetup.connectClaudeDesktop(config, helper: "/a b/helper"); XCTAssertEqual((try servers()["mindmap"] as! JSON)["command"] as? String, "/a b/helper")
        try #"{"theme":"dark","mcpServers":{"other":{"command":"x","env":{"KEY":"s3"}},"mindmap":{"command":"old","args":["-v"]}}}"#.write(to: config, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        try AISetup.connectClaudeDesktop(config, helper: "/new")
        XCTAssertEqual(((try servers()["other"] as! JSON)["env"] as! JSON)["KEY"] as? String, "s3"); XCTAssertEqual((try servers()["mindmap"] as! JSON)["command"] as? String, "/new")
        XCTAssertNil((try servers()["mindmap"] as! JSON)["args"], "they were for the old program")
        XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).contains("\"theme\" : \"dark\""))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: config.path)[.posixPermissions] as? Int, 0o600, "nobody else can read it")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), ["claude_desktop_config.json"])
        for broken in ["{oops", "[1]", #"{"mcpServers":[]}"#] {
            try broken.write(to: config, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try AISetup.connectClaudeDesktop(config, helper: "/h")); XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), broken)
        }
    }

    func testTheSkill() throws {
        let to = folder.appendingPathComponent("skills/mindmap-markdown"), file = to.appendingPathComponent("SKILL.md")
        XCTAssertTrue(try AISetup.installSkill(to: to)); XCTAssertTrue(try AISetup.installSkill(to: to))
        let words = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(words.hasPrefix("---\nname: mindmap-markdown\ndescription: "))
        // It names only tools that exist.
        for m in words.matches(of: #/`((?:get|read|list|search|open|create|add|change|edit|move|connect|delete|trash|withdraw)_[a-z_]+)`/#) { XCTAssertTrue(AITools.all.contains { $0.name == String(m.1) }, String(m.1)) }
        try "mine".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(try AISetup.installSkill(to: to)); XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "mine")
        XCTAssertTrue(try AISetup.installSkill(to: to, replacing: true)); XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), words)
    }

    // MARK: On screen

    func testReviewPictures() throws {
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { return }
        let doc = MindMapDocument(root: try MapStore.read(url("Trip")).root), ui = EditorUIState(), food = doc.root.children[1]
        doc.suggest([.add(MindNode(title: "Curry"), parent: food.id, before: nil), .edit(food.id, title: "Eating", note: nil, task: nil), .delete(food.children[1].id)], client: "Claude", reason: "You said you wanted cheap places near the station.")
        doc.suggest([.add(MindNode(title: "Trains"), parent: doc.root.id, before: nil)], client: "Codex")
        func save(_ v: some View, _ size: CGSize, _ name: String) throws {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: v); window.layoutIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
            let view = window.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name).png")); XCTAssertFalse(window.isVisible); window.contentView = nil
        }
        try save(ContentView(document: doc, ui: ui), CGSize(width: 1200, height: 700), "review")
        let why = EditorUIState(); why.whyDiscard = "too far"
        try save(ContentView(document: doc, ui: why), CGSize(width: 1200, height: 300), "why")
        try save(ReviewList(groups: ReviewList.groups(doc.review.suggestions, in: doc.review.display, old: doc.root), current: doc.review.suggestions[1].id, show: { _ in }, keep: { _ in }, discard: { _ in }), CGSize(width: 480, height: 300), "list")
        try save(AISettingsView(), CGSize(width: 520, height: 1250), "aisettings")
    }
}
