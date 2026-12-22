import SwiftUI

/// Settings that are read outside a view. Views use the same keys with `@AppStorage`.
enum Preferences {
    static let requireTypeKey = "requireMindmapType"
    static let refuseUnsupportedKey = "refuseUnsupportedContent"

    static var requireType: Bool { bool(requireTypeKey) }
    static var refuseUnsupported: Bool { bool(refuseUnsupportedKey) }

    /// Protections are on unless someone turned them off.
    private static func bool(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "Match Mac" : rawValue.capitalized }

    func apply() {
        NSApplication.shared.appearance = self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua)
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView().tabItem { Label("General", systemImage: "gearshape") }
            AISettingsView().tabItem { Label("AI Access", systemImage: "sparkles") }
        }
        .frame(width: 520, height: 640)
    }
}

struct GeneralSettingsView: View {
    @AppStorage("theme") private var themeID = ThemeLibrary.defaultID
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("layoutStyle") private var style = LayoutStyle.balanced
    @AppStorage(Preferences.requireTypeKey) private var requireType = true
    @AppStorage(Preferences.refuseUnsupportedKey) private var refuseUnsupported = true
    @AppStorage("nameFileAfterRoot") private var nameFileAfterRoot = true
    @AppStorage("startWithBrainDump") private var startWithBrainDump = true
    @AppStorage("autoHideToolbar") private var autoHideToolbar = true
    @AppStorage("showHints") private var showHints = true
    @AppStorage(Capture.fileKey) private var captureFile = ""
    @AppStorage(Capture.hotKeyKey) private var captureKey = CaptureHotKey.Choice.space
    @ObservedObject private var hotKey = CaptureHotKey.shared

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $themeID) { ForEach(ThemeLibrary.all) { Text($0.name).tag($0.id) } }
                Picker("Light or dark", selection: $appearance) { ForEach(Appearance.allCases) { Text($0.label).tag($0) } }
                    .onChange(of: appearance) { _, new in new.apply() }
                Picker("View", selection: $style) { ForEach(LayoutStyle.allCases) { Text($0.label).tag($0) } }
            }
            Section {
                Toggle("Only open files marked “type: mindmap”", isOn: $requireType)
                Toggle("Refuse files with content a map can’t keep", isOn: $refuseUnsupported)
                if !requireType || !refuseUnsupported {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Protect other notes")
            }
            Section {
                Picker("Shortcut", selection: $captureKey) { ForEach(CaptureHotKey.Choice.allCases) { Text($0.label).tag($0) } }
                    .onChange(of: captureKey) { _, _ in hotKey.update() }
                if hotKey.isTaken {
                    Label("Another app uses this shortcut. Choose a different one.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LabeledContent("Goes to") {
                    Text(captureFile.isEmpty ? "No map chosen" : URL(fileURLWithPath: captureFile).lastPathComponent)
                        .help(captureFile)
                }
                CaptureMapButtons()
            } header: {
                Text("Capture from anywhere")
            } footer: {
                Text("Works in any app while Mindmap Markdown is open.")
            }
            Section("Files and window") {
                Toggle("Rename the file when the central topic changes", isOn: $nameFileAfterRoot)
                Toggle("Start new maps with the brain dump panel", isOn: $startWithBrainDump)
                Toggle("Hide the top bar automatically", isOn: $autoHideToolbar)
                Toggle("Show shortcut hints", isOn: $showHints)
            }
        }
        .formStyle(.grouped)
    }

    private var warning: String {
        refuseUnsupported
            ? "Editing an ordinary note rewrites it as a map and changes its type to mindmap."
            : "Editing a file here permanently removes its code blocks and comments and breaks its tables."
    }
}
