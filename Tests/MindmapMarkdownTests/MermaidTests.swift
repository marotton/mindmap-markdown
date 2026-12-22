import WebKit
import XCTest
@testable import MindmapMarkdown

@MainActor final class MermaidTests: XCTestCase {
    func testFindsChartsInANote() {
        let note = """
        ```mermaid
        graph TD
          A --> B
        ```
        # One
        ```js
        # not a heading
        ```
        ## Two ##
        - item
          ~~~~ Mermaid {title}
          flowchart LR
            C --> D
          ```
          ~~~~
        > ```mermaid
        > sequenceDiagram
        >   A->>B: hi
        > ```
        ```mermaid
        never closed
        """
        let charts = MermaidChart.find(in: note, fileExtension: "md")
        XCTAssertEqual(charts.map(\.heading), ["", "Two ##", "Two ##"])
        XCTAssertEqual(charts.map(\.line), [1, 11, 16])
        XCTAssertEqual(charts[0].source, "graph TD\n  A --> B")
        XCTAssertEqual(charts[1].source, "flowchart LR\n  C --> D\n```")
        XCTAssertEqual(charts[2].source, "sequenceDiagram\n  A->>B: hi")
        XCTAssertEqual(MermaidChart.find(in: "graph TD\nA-->B", fileExtension: "MMD").count, 1)
        XCTAssertEqual(MermaidChart.find(in: " \n", fileExtension: "mmd").count, 0)
        XCTAssertEqual(MermaidChart.find(in: "no charts", fileExtension: "md").count, 0)
    }

    func testExamplesInIndentedCodeAreNotCharts() {
        func count(_ text: String) -> Int { MermaidChart.find(in: text, fileExtension: "md").count }
        let chart = ["```mermaid", "graph TD", "A-->B", "```"]
        func indented(_ by: String) -> String { chart.map { by + $0 }.joined(separator: "\n") }
        XCTAssertEqual(count("Type this:\n\n" + indented("    ")), 0)
        XCTAssertEqual(count("Type this:\n\n" + indented("\t")), 0)
        XCTAssertEqual(count("- item\n\n" + indented("      ")), 0, "indented code inside a list item")
        XCTAssertEqual(count("- item\n\nDone.\n\n" + indented("    ")), 0, "the list has ended")
        XCTAssertEqual(count("Text\n\n" + indented("   ")), 1)
        // Charts that belong to a list item are real, however deep.
        XCTAssertEqual(count("- item\n\n" + indented("  ")), 1)
        XCTAssertEqual(count("1. item\n\n" + indented("    ")), 1)
        XCTAssertEqual(count("- a\n  - b\n    - c\n\n" + indented("      ")), 1)
        XCTAssertEqual(count("- item\n\n" + indented("\t")), 1)
        XCTAssertEqual(count("-\titem\n\n" + indented("      ")), 1, "a tab after the marker")
        XCTAssertEqual(count("-\titem\n\n" + indented("        ")), 0)
        // A chart after an example is still found.
        XCTAssertEqual(count(indented("    ") + "\n\n" + indented("")), 1)
    }

    private func ready(_ sources: [String]) async throws -> MermaidViewer {
        let viewer = MermaidViewer(sources.map { MermaidChart(heading: "H", line: 1, source: $0) })
        for _ in 0..<200 where !viewer.isReady { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(viewer.isReady)
        return viewer
    }

    private func ask(_ viewer: MermaidViewer, _ js: String) async throws -> Int {
        try await viewer.webView.callAsyncJavaScript("return " + js, contentWorld: .defaultClient) as? Int ?? -1
    }

    func testDrawsChartsAndExplainsBrokenOnes() async throws {
        let viewer = try await ready(["flowchart TD\nA[Start] --> B{OK?}", "sequenceDiagram\nA->>B: hi", "flowchart TD\nA -->"])
        let svgs = try await ask(viewer, "document.querySelectorAll('section > div > svg').length")
        XCTAssertEqual(svgs, 2)
        let errors = try await ask(viewer, "document.querySelectorAll('section > pre').length")
        XCTAssertEqual(errors, 1)
        let drawn = try await viewer.draw()
        XCTAssertEqual(drawn, 2)
    }

    func testChartsWeWriteCanBeDrawn() async throws {
        let map = MindNode(title: "Trip \"2\" (new)", children: [MindNode(title: "[x] a <b> #x; `c`", children: [MindNode(title: "[[Other|there]] & back")]), MindNode(title: "{x} : - y")])
        let viewer = try await ready([MermaidMap.write(map)])
        let drawn = try await viewer.draw(); XCTAssertEqual(drawn, 1)
        let words = try await viewer.webView.callAsyncJavaScript("return document.querySelector('section > div').textContent", contentWorld: .defaultClient) as? String ?? ""
        for part in ["Trip \"2\" (new)", "a <b> #x; ", "there & back", "{x} : - y"] { XCTAssertTrue(words.contains(part), words) }
    }

    func testChartsCannotRunScriptsOrLoadAnything() async throws {
        let viewer = try await ready([
            "flowchart TD\nA[\"<img src=x onerror='document.title=1'><script>document.title=2</script>\"] --> B\nclick A \"https://example.com\"",
        ])
        let scripts = try await ask(viewer, "document.querySelectorAll('script, iframe, [onerror], [onclick]').length")
        XCTAssertEqual(scripts, 0)
        let title = try await viewer.webView.callAsyncJavaScript("return document.title", contentWorld: .page) as? String
        XCTAssertEqual(title ?? "", "")
        let loads = try await ask(viewer, "performance.getEntriesByType('resource').length")
        XCTAssertEqual(loads, 0)
    }
}
