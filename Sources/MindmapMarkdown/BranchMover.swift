import Foundation

/// Moves a branch into a map of its own and leaves a link behind.
@MainActor enum BranchMover {
    enum Failure: LocalizedError {
        case exists(String), outside
        var errorDescription: String? {
            switch self {
            case .exists(let name): return "“\(name)” already exists. Choose another name."
            case .outside: return "Links from this map can’t reach that place. Choose a folder in the same vault, or this map’s folder."
            }
        }
    }

    /// The new file is written first, and the map changes only once a link is known to reach it.
    static func move(_ id: UUID, in document: MindMapDocument, undo: UndoManager?, to file: URL, from here: URL, library: URL) throws {
        guard let branch = document.root.find(id), id != document.root.id else { return }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw Failure.exists(file.lastPathComponent) }
        try MapOpener.write(branch.asMap(), to: file)
        let files = MapLibrary.markdownFiles(in: library, downloadedOnly: false)
        guard let target = MapLink.target(for: file, from: here, library: library, in: files) else {
            try? FileManager.default.removeItem(at: file)         // the one just written
            throw Failure.outside
        }
        document.apply("Move Branch to New Map", undo: undo) { $0.update(id) { $0 = $0.linking(to: target) } }
    }
}
