import AppKit
import UniformTypeIdentifiers

/// Opens other maps from links, search and import.
@MainActor enum MapOpener {
    /// Topics to select in maps that are still opening.
    private static var waiting: [URL: [Int]] = [:]
    static let reveal = Notification.Name("MindmapMarkdown.reveal")

    static func open(_ file: URL, topic: [Int]? = nil) {
        let key = file.standardizedFileURL
        if let topic { waiting[key] = topic }
        NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { _, _, error in
            if let error {
                waiting[key] = nil
                NSLog("Mindmap Markdown: couldn't open \(file.lastPathComponent): \(error.localizedDescription)")
                NSAlert(error: error).runModal()
            } else if topic != nil {
                // An open map hears this. A new one asks for its topic when it appears.
                NotificationCenter.default.post(name: reveal, object: key)
            }
        }
    }

    static func takeTopic(for file: URL?) -> [Int]? {
        file.flatMap { waiting.removeValue(forKey: $0.standardizedFileURL) }
    }

    /// Follows a link from a map. Files that aren't maps go to Obsidian or the Finder.
    static func follow(_ link: MapLink, from file: URL?) {
        guard let file else {
            say("Save this map first.", "Links look for other maps near the file.")
            return
        }
        let folder = MapLibrary.folder(for: file)
        Task {
            let (found, isMap) = await Task.detached { () -> (URL?, Bool) in
                let found = link.resolve(from: file, in: MapLibrary.markdownFiles(in: folder, downloadedOnly: false))
                return (found, found.map(MapLibrary.isMap) ?? false)
            }.value
            guard let found else { offerNew(link, near: file, library: folder); return }
            if isMap || !Preferences.requireType { open(found, topic: link.anchor.isEmpty ? nil : map(in: found)?.place(anchor: link.anchor)); return }
            let inVault = FileManager.default.fileExists(atPath: folder.appendingPathComponent(".obsidian").path)
            let alert = NSAlert()
            alert.messageText = "“\(found.lastPathComponent)” isn’t a mind map."
            alert.informativeText = "It’s an ordinary note, so it opens in another app."
            alert.addButton(withTitle: inVault ? "Open in Obsidian" : "Show in Finder")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            var url = URLComponents(string: "obsidian://open")!
            url.queryItems = [URLQueryItem(name: "path", value: found.path)]
            if inVault, let link = url.url, NSWorkspace.shared.open(link) { return }
            NSWorkspace.shared.activateFileViewerSelecting([found])
        }
    }

    /// A map as it is now, with changes in its window that aren't saved yet.
    private static func map(in file: URL) -> MindNode? { OpenMaps.find(file)?.document.root ?? (try? MapStore.read(file).root) }

    /// Opens what a topic link points to. Links can come from anywhere, so only maps open.
    static func open(_ link: TopicLink) {
        let wanted = URL(fileURLWithPath: link.file).standardizedFileURL
        // A map that was moved can still be found among the ones used lately.
        let file = FileManager.default.fileExists(atPath: wanted.path) ? wanted
            : NSDocumentController.shared.recentDocumentURLs.first { $0.lastPathComponent == wanted.lastPathComponent && FileManager.default.fileExists(atPath: $0.path) }
        guard let file, MapLibrary.isMap(file) else {
            say("The map “\(wanted.deletingPathExtension().lastPathComponent)” can’t be found.", "It may have been moved, renamed or deleted since the link was made.")
            return
        }
        let place = link.id == nil && link.title == nil ? nil : map(in: file)?.place(id: link.id, title: link.title, at: link.at)
        open(file, topic: place)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private static func offerNew(_ link: MapLink, near file: URL, library: URL) {
        let name = (link.target as NSString).lastPathComponent
        guard let new = link.newFile(from: file, library: library) else {
            say("There’s no map called “\(link.target)”.", "It can’t be created because the name isn’t allowed for a file.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "There’s no map called “\(name)”."
        alert.informativeText = "You can create it in “\(new.deletingLastPathComponent().lastPathComponent)”."
        alert.addButton(withTitle: "Create Map")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { open(try write(MindNode(title: name), to: new)) } catch { NSAlert(error: error).runModal() }
    }

    /// Never replaces a file that's already there.
    @discardableResult
    static func write(_ map: MindNode, to file: URL, frontMatter: FrontMatter = FrontMatter()) throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(MarkdownCodec.serialize(map, frontMatter: frontMatter).utf8).write(to: file, options: .withoutOverwriting)
        return file
    }

    static func importFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose an OPML outline or a FreeMind map. It is copied, never changed."
        panel.prompt = "Import"
        panel.allowedContentTypes = MapImporter.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let source = panel.url else { return }
        let name = source.deletingPathExtension().lastPathComponent
        do {
            let map = try MapImporter.read(Data(contentsOf: source), name: name)
            let save = NSSavePanel()
            save.message = "Save the imported map."
            save.allowedContentTypes = [.markdownText]
            save.directoryURL = source.deletingLastPathComponent()
            save.nameFieldStringValue = name + ".md"
            guard save.runModal() == .OK, let target = save.url else { return }
            guard !isOpen(target) else { return }
            // The panel has already asked before replacing a file.
            try Data(MarkdownCodec.serialize(map).utf8).write(to: target, options: .atomic)
            open(target)
        } catch {
            NSLog("Mindmap Markdown: import failed: \(error.localizedDescription)")
            say("“\(source.lastPathComponent)” couldn’t be imported.", error.localizedDescription)
        }
    }

    /// Replacing the file of an open map would leave its window with the old one, and saving
    /// there would undo the change. Says so when that's the case.
    static func isOpen(_ file: URL) -> Bool {
        let wanted = file.resolvingSymlinksInPath().standardizedFileURL
        guard NSDocumentController.shared.documents.contains(where: { $0.fileURL?.resolvingSymlinksInPath().standardizedFileURL == wanted })
        else { return false }
        say("“\(file.lastPathComponent)” is open.", "Close it first, or use another name.")
        return true
    }

    private static func say(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
