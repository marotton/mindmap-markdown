import XCTest
@testable import MindmapMarkdown

final class LibraryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @discardableResult private func file(_ path: String, _ body: String, map: Bool = true) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ((map ? "---\ntype: mindmap\n---\n" : "") + body).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: Links

    func testLinksAreReadLikeObsidian() {
        let found = MapLink.find(in: "see [[Garage]], [[work/Plan.md|the plan]] and [[Trip#Tokyo]]")
        XCTAssertEqual(found.map(\.target), ["Garage", "work/Plan", "Trip"])
        XCTAssertEqual(found.map(\.shown), ["Garage", "the plan", "Trip"])
        XCTAssertEqual(MapLink.display("see [[Garage]], [[work/Plan.md|the plan]] 🍜 and [[Trip#Tokyo]]!"), "see Garage, the plan 🍜 and Trip!")
        XCTAssertEqual(MapLink.find(in: "[[/a//b/]]").map(\.target), ["a/b"])
        for text in ["[[]]", "[[/]]", "[[ ]]", "[a](b)", "[[a", "[x]] [[", "[[../secret]]", "[[#heading]]"] { XCTAssertEqual(MapLink.find(in: text), [], text) }
        XCTAssertEqual(MindNode(title: "[ ] ask [[Garage|dad]] #call").shown, "ask dad #call")
    }

    func testLinksWithTheSameWordsAreToldApart() {
        let names = MapLink.names(MapLink.find(in: "[[Map A|Plan]] [[Map B|Plan]] [[C]] [[c]]"))
        XCTAssertEqual(names.map(\.name), ["Map A", "Map B", "C"])
        XCTAssertEqual(names.map(\.link.target), ["Map A", "Map B", "C"])
    }

    func testLinksPreferTheSameFolder() throws {
        let here = try file("maps/now.md", "# Now"), near = try file("maps/Plan.md", "# P"), far = try file("Plan.md", "# P")
        let deep = try file("a/b/Only One.md", "# O"), files = MapLibrary.markdownFiles(in: folder)
        func go(_ target: String, from: URL? = nil) -> URL? {
            MapLink(target: target, shown: "").resolve(from: from ?? here, in: files)?.resolvingSymlinksInPath()
        }
        XCTAssertEqual(go("plan"), near)
        XCTAssertEqual(go("Plan", from: deep), far, "otherwise the one nearest the top")
        XCTAssertEqual(go("maps/plan", from: deep), near)
        XCTAssertEqual(go("only one"), deep)
        XCTAssertNil(go("One")); XCTAssertNil(go("missing"))
    }

    @MainActor func testCreatingAMapNeverReplacesAFile() throws {
        let old = try file("Taken.md", "# Keep me")
        XCTAssertThrowsError(try MapOpener.write(MindNode(title: "Taken"), to: old))
        XCTAssertTrue(try String(contentsOf: old, encoding: .utf8).contains("Keep me"))
        let new = try MapOpener.write(MindNode(title: "Fresh"), to: folder.appendingPathComponent("Fresh.md"))
        XCTAssertTrue(MapLibrary.isMap(new))
    }

    @MainActor func testACreatedMapIsFoundByItsLink() throws {
        let here = try file("maps/now.md", "# Now")
        for target in ["Plan", "work/Plan", "a/b/New One", "maps/Next"] {
            let link = MapLink(target: target, shown: "")
            XCTAssertNil(link.resolve(from: here, in: MapLibrary.markdownFiles(in: folder)), target)
            let made = try MapOpener.write(MindNode(title: "x"), to: try XCTUnwrap(link.newFile(from: here, library: folder)))
            XCTAssertEqual(link.resolve(from: here, in: MapLibrary.markdownFiles(in: folder))?.resolvingSymlinksInPath().path,
                           made.resolvingSymlinksInPath().path, target)
        }
        XCTAssertNil(MapLink(target: "a:b", shown: "").newFile(from: here, library: folder))
        XCTAssertNil(MapLink(target: ".hidden", shown: "").newFile(from: here, library: folder))
    }

    // MARK: Library

    func testTheLibraryIsTheVaultOrTheFolder() throws {
        let map = try file("x/y/map.md", "# M")
        XCTAssertEqual(MapLibrary.folder(for: map).path, map.deletingLastPathComponent().path)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try file(".obsidian/hidden.md", "# H"); try file("note.md", "plain", map: false)
        XCTAssertEqual(MapLibrary.folder(for: map).path, folder.path)
        XCTAssertEqual(MapLibrary.markdownFiles(in: folder).map(\.lastPathComponent), ["note.md", "map.md"])
        XCTAssertFalse(MapLibrary.isMap(folder.appendingPathComponent("note.md")))
    }

    func testMapsWithLongFrontMatterAreRecognized() throws {
        let tags = (0..<900).map { "  - tag\($0) é" }.joined(separator: "\n")
        let long = try file("long.md", "---\ntags:\n\(tags)\ntype: mindmap\n---\n# Long", map: false)
        XCTAssertTrue(MapLibrary.isMap(long))
        XCTAssertFalse(MapLibrary.isMap(try file("open.md", "---\ntype: mindmap\n\(tags)", map: false)), "never closed")
        XCTAssertFalse(MapLibrary.isMap(try file("empty.md", "", map: false)))
    }

    @MainActor func testSearchCoversOtherMapsAndSeesChanges() async throws {
        let here = try file("here.md", "# Here"), other = try file("Garage.md", "# Garage\n\n## Power\n\n- [ ] Shop lights #buy\n\n  from the hardware store\n")
        try file("note.md", "- Shop lights\n", map: false)
        let index = MapIndex(), elsewhere = MapIndex()
        index.refresh(for: here); await index.finish()
        XCTAssertEqual(Set(index.maps.map(\.file.lastPathComponent)), ["here.md", "Garage.md"])
        elsewhere.refresh(for: try file("other/vault/x.md", "# X")); await elsewhere.finish()
        XCTAssertEqual(elsewhere.maps.count, 1); XCTAssertEqual(index.maps.count, 2, "windows don't share results")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("other"))
        let hits = MapLibrary.search("LIGHTS shop", in: index.maps)
        XCTAssertEqual(hits.map(\.title), ["Shop lights #buy"]); XCTAssertEqual(hits.map(\.path), [[0, 0]])
        XCTAssertEqual(MapLibrary.search("hardware", in: index.maps).count, 1, "notes are searched too")
        XCTAssertEqual(MapLibrary.search("a", in: index.maps, limit: 1).count, 1)
        XCTAssertEqual(MapLibrary.search(" ", in: index.maps), [])

        try file("Garage.md", "# Garage\n\n- Heater\n")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: other.path)
        index.refresh(for: here); await index.finish()
        XCTAssertEqual(MapLibrary.search("shop lights", in: index.maps), [])
        XCTAssertEqual(MapLibrary.search("heater", in: index.maps).count, 1)
        index.refresh(for: nil)
        XCTAssertTrue(index.maps.isEmpty)
    }

    // MARK: Import

    private func read(_ xml: String) throws -> MindNode { try MapImporter.read(Data(xml.utf8), name: "file") }

    func testOPMLRoundTrip() throws {
        let map = MindNode(title: "R & D", children: [
            MindNode(title: "[x] a <b>", children: [MindNode(title: "[ ] deep")], note: "one\n\ntwo \"q\""), MindNode(title: "plain [[link]]"),
        ], note: "about")
        XCTAssertEqual(MarkdownCodec.serialize(try read(Exporter.opml(map))), MarkdownCodec.serialize(map))
    }

    func testOPMLWithSeveralTopTopics() throws {
        let two = "<body><outline text='a&#10;b'/><outline title='c'/></body>"
        XCTAssertEqual(try read("<opml><head><title>T</title></head>\(two)</opml>").title, "T")
        let map = try read("<opml>\(two)</opml>")
        XCTAssertEqual(map.title, "file"); XCTAssertEqual(map.children.map(\.title), ["a b", "c"])
    }

    func testFreeMind() throws {
        let map = try read("""
        <map version="1.0.1"><node TEXT="Center"><node TEXT="Left" POSITION="left" LINK="https://example.com"><node>
        <richcontent TYPE="NODE"><html><head><style>x</style></head><body><p>Rich <b>text</b></p></body></html></richcontent></node></node>
        <node TEXT="Right" FOLDED="true"><richcontent TYPE="NOTE"><html><body><p>First</p><p>- second</p></body></html></richcontent></node></node></map>
        """)
        XCTAssertEqual(map.title, "Center"); XCTAssertEqual(map.children.map(\.title), ["Left", "Right"])
        XCTAssertEqual(map.children[0].note, "https://example.com")
        XCTAssertEqual(map.children[0].children[0].title, "Rich text")
        XCTAssertEqual(map.children[1].note, "First\n- second")
        XCTAssertNil(MapFileCheck.problem(in: MarkdownCodec.serialize(map)))
    }

    func testBadImportsAreExplained() {
        for xml in ["not xml", "<opml><body/></opml>", "<html/>", "<map/>", ""] {
            XCTAssertThrowsError(try read(xml)) { XCTAssertTrue($0 is MapImporter.Failure, xml) }
        }
        // A file must not be able to pull in other files.
        let secret = folder.appendingPathComponent("secret.txt")
        try? "top secret".write(to: secret, atomically: true, encoding: .utf8)
        let sneaky = "<!DOCTYPE opml [<!ENTITY s SYSTEM \"\(secret.absoluteString)\">]><opml><head><title>&s;</title></head><body><outline text='a'/><outline text='b'/></body></opml>"
        XCTAssertFalse(((try? read(sneaky)).map { MarkdownCodec.serialize($0) } ?? "").contains("secret"))
    }
}
