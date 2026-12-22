import Foundation

/// A `[[link]]` in a topic, written the way Obsidian writes them: `[[name]]`,
/// `[[folder/name]]`, `[[name#heading]]` or `[[name|shown text]]`.
struct MapLink: Equatable {
    let target: String         // "name" or "folder/name"
    let shown: String
    /// "heading" or "^id", for a link to one topic.
    var anchor = ""

    private static let pattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]|#\n]+)(#[^\[\]|\n]*)?(?:\|([^\[\]\n]+))?\]\]"#)

    static func find(in text: String) -> [MapLink] { matches(text).map(\.link) }

    /// The text with each link replaced by the words it shows.
    static func display(_ text: String) -> String {
        var out = "", from = text.startIndex
        for (link, range) in matches(text) {
            out += text[from..<range.lowerBound] + link.shown
            from = range.upperBound
        }
        return out + text[from...]
    }

    private static func matches(_ text: String) -> [(link: MapLink, range: Range<String.Index>)] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let whole = Range(m.range, in: text), let name = Range(m.range(at: 1), in: text) else { return nil }
            var target = text[name].trimmingCharacters(in: .whitespaces)
            for ending in MapLibrary.endings where target.lowercased().hasSuffix("." + ending) { target = String(target.dropLast(ending.count + 1)); break }
            target = target.split(separator: "/").joined(separator: "/")     // "a//b" and "/a/b" mean "a/b"
            guard !target.isEmpty, !target.split(separator: "/").contains("..") else { return nil }
            let shown = Range(m.range(at: 3), in: text).map { text[$0].trimmingCharacters(in: .whitespaces) } ?? ""
            let anchor = Range(m.range(at: 2), in: text).map { text[$0].dropFirst().trimmingCharacters(in: .whitespaces) } ?? ""
            return (MapLink(target: target, shown: shown.isEmpty ? (target as NSString).lastPathComponent : shown, anchor: anchor), whole)
        }
    }

    /// Names for links in one topic. Links that show the same words use their target instead.
    static func names(_ links: [MapLink]) -> [(name: String, link: MapLink)] {
        var seen: Set<String> = []
        return links.filter { seen.insert($0.target.lowercased() + "#" + $0.anchor.lowercased()).inserted }.map { link in
            let twins = links.filter { $0.shown == link.shown && ($0.target.lowercased() != link.target.lowercased() || $0.anchor.lowercased() != link.anchor.lowercased()) }
            return (twins.isEmpty ? link.shown : link.target + (link.anchor.isEmpty ? "" : "#" + link.anchor), link)
        }
    }

    /// The shortest link from one map that leads to another: its name, or its path in the
    /// library when the name leads somewhere else. `nil` if no link can reach it.
    static func target(for file: URL, from map: URL, library: URL, in files: [URL]) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        let wanted = file.resolvingSymlinksInPath().standardizedFileURL.path, root = library.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var options = [name]
        if wanted.hasPrefix(root) { options.append(String((wanted as NSString).deletingPathExtension.dropFirst(root.count))) }
        return options.first { option in
            find(in: "[[\(option)]]").first?.resolve(from: map, in: files)?.resolvingSymlinksInPath().standardizedFileURL.path == wanted
        }
    }

    /// Where to create the map a link asks for, so that the link then finds it: next to the
    /// current map, or for `[[folder/name]]` in that folder of the library. `nil` if the name
    /// can't be a file name.
    func newFile(from file: URL, library: URL) -> URL? {
        let parts = target.split(separator: "/").map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ FileNameSync.sanitized($0) == $0 }) else { return nil }
        let folder = parts.count > 1 ? library : file.deletingLastPathComponent()
        return parts.reduce(folder) { $0.appendingPathComponent($1) }.appendingPathExtension("md")
    }

    /// The file a link points to: next to the current map first, then anywhere in the library.
    /// Like Obsidian, only the name has to match, in any case.
    func resolve(from file: URL?, in files: [URL]) -> URL? {
        let wanted = "/" + target.precomposedStringWithCanonicalMapping.lowercased()
        func matches(_ url: URL) -> Bool {
            MapLibrary.isMarkdown(url) && url.deletingPathExtension().path.precomposedStringWithCanonicalMapping.lowercased().hasSuffix(wanted)
        }
        let hits = files.filter(matches)
        if let folder = file?.deletingLastPathComponent().standardizedFileURL.path,
           let near = hits.first(where: { $0.deletingLastPathComponent().standardizedFileURL.path == folder }) { return near }
        return hits.min { ($0.pathComponents.count, $0.path) < ($1.pathComponents.count, $1.path) }
    }
}

extension MindNode {
    /// What the map shows for a topic: no task box, and links as plain words.
    var shown: String { MapLink.display(label) }
    var links: [MapLink] { MapLink.find(in: label) }
}
