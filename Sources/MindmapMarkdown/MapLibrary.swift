import Foundation

/// The other maps around the open one: every Markdown file in its Obsidian vault, or in its
/// folder when it isn't in a vault.
enum MapLibrary {
    struct Hit: Equatable { let file: URL; let path: [Int]; let title: String }

    static func folder(for file: URL) -> URL {
        var folder = file.deletingLastPathComponent().standardizedFileURL
        let own = folder
        while folder.pathComponents.count > 1 {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(".obsidian").path, isDirectory: &isFolder),
               isFolder.boolValue { return folder }
            folder = folder.deletingLastPathComponent()
        }
        return own
    }

    /// Markdown files in a folder and below, without hidden folders. Search leaves out files that
    /// iCloud hasn't downloaded, because reading one waits for the network. Links include them,
    /// or a map that exists would look missing.
    static func markdownFiles(in folder: URL, downloadedOnly: Bool = true) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var files: [URL] = []
        for case let url as URL in all where url.pathExtension.lowercased() == "md" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            if downloadedOnly, let status = values?.ubiquitousItemDownloadingStatus, status == .notDownloaded { continue }
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Reads only the start of a file to see if it's marked as a map.
    static func isMap(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096) else { return false }
        return MapFileCheck.isMarked(String(decoding: data, as: UTF8.self))
    }

    /// Topics in other maps that contain every word.
    static func search(_ query: String, in maps: [(file: URL, root: MindNode)], limit: Int = 40) -> [Hit] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        func visit(_ n: MindNode, _ path: [Int], _ file: URL) {
            guard hits.count < limit else { return }
            let title = n.shown, text = (title + " " + n.note).lowercased()
            if words.allSatisfy({ text.contains($0) }) { hits.append(Hit(file: file, path: path, title: title)) }
            for (i, child) in n.children.enumerated() { visit(child, path + [i], file) }
        }
        for map in maps { visit(map.root, [], map.file) }
        return hits
    }
}

/// Keeps the maps in a folder in memory while the command palette is in use. Files are read in
/// the background, and read again only after they change.
@MainActor final class MapIndex: ObservableObject {
    static let shared = MapIndex()

    @Published private(set) var maps: [(file: URL, root: MindNode)] = []
    private(set) var files: [URL] = []
    private struct Entry: Sendable { let changed: Date; let root: MindNode? }
    private var cache: [URL: Entry] = [:]
    private var folder: URL?
    private var work: Task<Void, Never>?

    func refresh(for file: URL?) {
        guard let file else { maps = []; files = []; folder = nil; return }
        let folder = MapLibrary.folder(for: file), cache = cache
        if folder != self.folder { maps = []; files = [] }
        self.folder = folder
        work?.cancel()
        work = Task {
            let (files, entries) = await Task.detached(priority: .userInitiated) { () -> ([URL], [URL: Entry]) in
                let files = MapLibrary.markdownFiles(in: folder)
                var entries: [URL: Entry] = [:]
                for url in files {
                    if Task.isCancelled { break }
                    let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    if let old = cache[url], old.changed == changed { entries[url] = old; continue }
                    var root: MindNode?
                    if MapLibrary.isMap(url), let text = try? String(contentsOf: url, encoding: .utf8) {
                        root = MarkdownCodec.parse(text, fallbackTitle: url.deletingPathExtension().lastPathComponent)
                    }
                    entries[url] = Entry(changed: changed, root: root)
                }
                return (files, entries)
            }.value
            guard !Task.isCancelled else { return }
            self.cache = entries
            self.files = files
            self.maps = files.compactMap { url in entries[url]?.root.map { (url, $0) } }
        }
    }

    func finish() async { await work?.value }
}
