import Foundation

/// What AI apps may do. Everything here comes from Settings, and is read again for every request.
struct AIAccess: Equatable {
    enum Ability: String, CaseIterable, Identifiable {
        case read, show, create, add, edit, delete, trash
        var id: String { rawValue }
        var key: String { "ai." + rawValue }

        var label: String {
            switch self {
            case .read: return "Read and search maps"
            case .show: return "Open maps and change the view"
            case .create: return "Create maps"
            case .add: return "Add topics"
            case .edit: return "Edit and move topics"
            case .delete: return "Delete topics"
            case .trash: return "Move maps to the Trash"
            }
        }
        /// The two that remove things start off.
        var isOnAtFirst: Bool { self != .delete && self != .trash }
        var changesMaps: Bool { self != .read && self != .show }
        var removes: Bool { self == .delete || self == .trash }
    }

    enum Ask: String, CaseIterable, Identifiable {
        case always, removing, never
        var id: String { rawValue }
        var label: String {
            switch self {
            case .always: return "Before every change"
            case .removing: return "Before deleting"
            case .never: return "Never"
            }
        }
    }

    static let enabledKey = "ai.enabled", askKey = "ai.ask", folderKey = "ai.folder", showChangesKey = "ai.showChanges", reviewKey = "ai.review"

    var isEnabled = false
    var abilities: Set<Ability> = []
    var ask = Ask.removing
    var folder: URL?
    var showsChanges = true
    /// Changes to topics wait on the map until the person keeps or discards each one.
    var reviews = false

    static func current(_ defaults: UserDefaults = .standard) -> AIAccess {
        func on(_ key: String, _ first: Bool) -> Bool { defaults.object(forKey: key) == nil ? first : defaults.bool(forKey: key) }
        return AIAccess(isEnabled: defaults.bool(forKey: enabledKey),
                        abilities: Set(Ability.allCases.filter { on($0.key, $0.isOnAtFirst) }),
                        ask: defaults.string(forKey: askKey).flatMap(Ask.init) ?? .removing,
                        folder: defaults.string(forKey: folderKey).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) },
                        showsChanges: on(showChangesKey, true), reviews: on(reviewKey, true))
    }

    func allows(_ ability: Ability) -> Bool { isEnabled && abilities.contains(ability) }

    /// Opening a map because it changed is still opening a map.
    var opensChangedMaps: Bool { showsChanges && allows(.show) }

    func mustAsk(_ ability: Ability) -> Bool {
        // Reviewing a change on the map is already being asked.
        if reviews, [.add, .edit, .delete].contains(ability) { return false }
        switch ask {
        case .always: return ability.changesMaps
        case .removing: return ability.removes
        case .never: return false
        }
    }
}
