// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MindmapMarkdown",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MindmapMarkdown", path: "Sources/MindmapMarkdown",
                          resources: [.copy("Themes"), .copy("Mermaid"), .copy("Skill")]),
        .executableTarget(name: "mindmap-mcp", path: "Sources/mindmap-mcp"),
        .testTarget(name: "MindmapMarkdownTests", dependencies: ["MindmapMarkdown"])
    ]
)
