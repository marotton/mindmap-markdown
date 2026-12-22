import Foundation

/// Connects AI apps to the helper program, so nobody has to edit a settings file.
enum AISetup {
    struct Problem: LocalizedError { let errorDescription: String? }

    static var claudeDesktopSettings: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }
    static var skillFolder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/skills/mindmap-markdown") }

    /// Adds the helper to Claude Desktop's settings and leaves everything else in them alone.
    static func connectClaudeDesktop(_ settings: URL = claudeDesktopSettings, helper: String) throws {
        let file = settings.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else {
            throw Problem(errorDescription: "Claude Desktop’s settings weren’t found. Install Claude and open it once, then try again.")
        }
        var all: JSON = [:]
        let exists = FileManager.default.fileExists(atPath: file.path)
        if exists {
            let data = try Data(contentsOf: file)
            if !data.allSatisfy({ [9, 10, 13, 32].contains($0) }) {
                guard let old = try? JSONSerialization.jsonObject(with: data) as? JSON else {
                    throw Problem(errorDescription: "Claude Desktop’s settings file can’t be read, so it wasn’t changed.")
                }
                all = old
            }
        }
        guard all["mcpServers"] == nil || all["mcpServers"] is JSON else {
            throw Problem(errorDescription: "Claude Desktop’s settings file has something unexpected in it, so it wasn’t changed.")
        }
        var servers = all["mcpServers"] as? JSON ?? [:]
        // Anything else an older entry had, such as arguments, was for another program.
        var own: JSON = ["command": helper]
        own["env"] = (servers["mindmap"] as? JSON)?["env"]
        servers["mindmap"] = own
        all["mcpServers"] = servers
        let data = try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard exists else { try data.write(to: file, options: .withoutOverwriting); return }
        // Replacing keeps who may read the file. It can hold passwords for other servers.
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
        let new = file.deletingLastPathComponent().appendingPathComponent(".mindmap-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: mode ?? 0o600]) else {
            throw Problem(errorDescription: "Claude Desktop’s settings file couldn’t be changed.")
        }
        defer { try? FileManager.default.removeItem(at: new) }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: new)
    }

    /// Copies the skill, which teaches Claude Code how to make good maps. Says no if there's
    /// one with other words in it, unless told to replace it.
    static func installSkill(from source: URL = resourceFolder("Skill"), to folder: URL = skillFolder, replacing: Bool = false) throws -> Bool {
        let from = source.appendingPathComponent("SKILL.md"), to = folder.appendingPathComponent("SKILL.md"), new = try Data(contentsOf: from)
        if let old = try? Data(contentsOf: to), old != new, !replacing { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try new.write(to: to, options: .atomic)
        return true
    }
}
