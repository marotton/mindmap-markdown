import Foundation

/// Reads and changes map files that have no window. Capture and AI apps both use this, so
/// their changes take turns and get the same checks.
enum MapStore {
    enum Failure: LocalizedError {
        case missing(String), unreadable(String)
        var errorDescription: String? {
            switch self {
            case .missing(let name): return "“\(name)” can’t be found."
            case .unreadable(let name): return "“\(name)” can’t be read."
            }
        }
    }

    /// Two changes at once must not both start from the same old file.
    private static let turn = NSRecursiveLock()

    /// The checks apply whatever the settings say, because nobody is looking at the file.
    static func read(_ file: URL) throws -> (root: MindNode, frontMatter: FrontMatter) {
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.missing(file.lastPathComponent) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { throw Failure.unreadable(file.lastPathComponent) }
        if let problem = MapFileCheck.problem(in: text) { throw MapFileCheck.error(for: problem, fileName: file.lastPathComponent) }
        let created = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.creationDate] as? Date
        return (MarkdownCodec.parse(text, fallbackTitle: file.deletingPathExtension().lastPathComponent), FrontMatter.parse(text, fileCreated: created))
    }

    /// Keeps the file as it is now for Version History. Without a window there's no undo.
    private static func keepVersion(of file: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.copyItem(at: file, to: copy)
            _ = try NSFileVersion.addOfItem(at: file, withContentsOf: copy)
        } catch { NSLog("Mindmap Markdown: couldn't keep a version of \(file.lastPathComponent): \(error.localizedDescription)") }
    }

    /// Returns the map as saved. If `change` throws, the file isn't touched.
    @discardableResult
    static func update(_ file: URL, _ change: (inout MindNode) throws -> Void) throws -> MindNode {
        turn.lock()
        defer { turn.unlock() }
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.missing(file.lastPathComponent) }
        var coordination: NSError?, result: Result<MindNode, Error> = .failure(Failure.unreadable(file.lastPathComponent))
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordination) { url in
            result = Result {
                let before = try read(url)
                var map = before.root
                try change(&map)
                map.tidyInbox(previous: before.root)
                map.tidyConnections(previous: before.root)
                keepVersion(of: url)
                try Data(MarkdownCodec.serialize(map, frontMatter: before.frontMatter).utf8).write(to: url, options: .atomic)
                return map
            }
        }
        if let coordination { throw coordination }
        return try result.get()
    }
}
