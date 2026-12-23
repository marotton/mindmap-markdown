import SwiftUI

/// A theme as stored in `Themes/<id>.json`. See `design-system/MASTER.md` for the format.
struct ThemeFile: Codable, Identifiable, Equatable {
    struct Face: Codable, Equatable { var family: String; var size: CGFloat; var weight: Weight }
    enum Weight: String, Codable { case regular, medium, semibold, bold }
    struct Faces: Codable, Equatable { var root, branch, topic: Face }
    struct Corners: Codable, Equatable { var root, branch, topic: CGFloat }
    /// `even` is a curve that keeps its width, for thin lines. `curve` thins out where it's steep.
    enum LineShape: String, Codable { case curve, even, elbow }
    /// Lines take their branch's color, or are all the palette's `line` color.
    enum LineColor: String, Codable { case branch, neutral }
    /// Line widths where a line leaves the root, and where it ends at each depth.
    struct Lines: Codable, Equatable { var shape: LineShape; var root, branch, topic, deep: CGFloat; var color: LineColor? }
    enum RootStyle: String, Codable { case filled, underline, text }
    enum BranchStyle: String, Codable { case gradient, solid, text, underline }
    enum TopicStyle: String, Codable { case underline, plain, boxed }
    struct Palette: Codable, Equatable {
        var background, root: [String]
        var rootText: String
        var branches: [String]
        var branchText, text, muted, accent, line: String
    }

    static let currentFormat = 1

    var formatVersion: Int
    var id, name: String
    var order: Int
    var type: Faces
    var corners: Corners
    var lines: Lines
    /// Left out of a file, the center is filled.
    var rootStyle: RootStyle?
    var branchStyle: BranchStyle
    var topicStyle: TopicStyle
    /// A small circle where the lines to a topic's branches start. Clicking it folds them.
    var foldDots: Bool?
    var light, dark: Palette?

    var fillsRoot: Bool { (rootStyle ?? .filled) == .filled }
    var fillsBranches: Bool { branchStyle == .gradient || branchStyle == .solid }

    /// Everything a theme needs to be drawn: a known format, at least one palette, valid colors.
    var isUsable: Bool {
        let palettes = [light, dark].compactMap { $0 }
        return formatVersion == Self.currentFormat && !palettes.isEmpty && palettes.allSatisfy { p in
            !p.background.isEmpty && !p.root.isEmpty && !p.branches.isEmpty
                && (p.background + p.root + p.branches + [p.rootText, p.branchText, p.text, p.muted, p.accent, p.line])
                    .allSatisfy { Color(hex: $0) != nil }
        }
    }
}

extension Color {
    init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// A theme ready to draw, with the palette for light or dark already chosen.
struct Theme: Equatable {
    let id: String
    let background: [Color]
    let root: [Color]
    let rootText: Color
    let branches: [Color]
    let branchText: Color     // text on filled main branches
    let text: Color           // text of deeper topics
    let muted: Color          // tags, finished tasks
    let accent: Color         // selection ring
    let line: Color           // outline of boxed topics
    let isDark: Bool
    let look: NodeStyle

    init(_ file: ThemeFile, dark wantsDark: Bool) {
        isDark = wantsDark ? file.dark != nil : file.light == nil
        guard let p = isDark ? file.dark : file.light else { preconditionFailure("theme \(file.id) has no palette") }
        func color(_ hex: String) -> Color { Color(hex: hex) ?? .gray }
        id = file.id
        background = p.background.map(color); root = p.root.map(color); rootText = color(p.rootText)
        branches = p.branches.map(color); branchText = color(p.branchText); text = color(p.text)
        muted = color(p.muted); accent = color(p.accent); line = color(p.line)
        look = NodeStyle(file)
    }

    /// The color of a line on branch `i`.
    func lineColor(_ i: Int) -> Color { look.file.lines.color == .neutral ? line : branch(i) }
    /// The color of lines that belong to no branch, such as those from the center in the outline.
    var trunk: Color { look.file.lines.color == .neutral ? line : muted }

    func branch(_ i: Int) -> Color { branches[((i % branches.count) + branches.count) % branches.count] }
}

/// A folder that ships with the app. `build.sh` copies it into the bundle; `swift run` and
/// tests use the package's copy.
func resourceFolder(_ name: String) -> URL {
    Bundle.main.url(forResource: name, withExtension: nil)
        ?? Bundle.module.url(forResource: name, withExtension: nil)
        ?? Bundle.module.bundleURL.appendingPathComponent(name)
}

/// The themes that ship with the app.
enum ThemeLibrary {
    static let defaultID = "signal"

    static let all: [ThemeFile] = load(from: folder)

    static func named(_ id: String) -> ThemeFile {
        guard let theme = all.first(where: { $0.id == id }) ?? all.first(where: { $0.id == defaultID }) ?? all.first
        else { preconditionFailure("no themes found in \(folder.path)") }
        return theme
    }

    static var folder: URL { resourceFolder("Themes") }

    /// Unreadable themes are skipped and logged, so one bad file can't stop the app.
    static func load(from folder: URL) -> [ThemeFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            do {
                let theme = try JSONDecoder().decode(ThemeFile.self, from: Data(contentsOf: url))
                if theme.isUsable { return theme }
                NSLog("Mindmap Markdown: skipped theme \(url.lastPathComponent): unsupported format or colors")
            } catch {
                NSLog("Mindmap Markdown: skipped theme \(url.lastPathComponent): \(error)")
            }
            return nil
        }
        .sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }
}

enum LayoutStyle: String, CaseIterable, Identifiable {
    case balanced, right, topDown, outline, board
    var id: String { rawValue }
    var label: String {
        switch self {
        case .balanced: return "Two-Sided"
        case .right: return "Right"
        case .topDown: return "Top-Down"
        case .outline: return "Outline"
        case .board: return "Board"
        }
    }
    var icon: String {
        switch self {
        case .balanced: return "arrow.left.and.right"
        case .right: return "arrow.right"
        case .topDown: return "arrow.down"
        case .outline: return "list.bullet.indent"
        case .board: return "rectangle.split.3x1"
        }
    }
    /// Topics are listed under their main branch instead of spreading sideways.
    var isColumns: Bool { self == .topDown || self == .outline || self == .board }
}
