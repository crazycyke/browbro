import Foundation
import Observation

/// The user's rewrite rules, persisted as JSON in UserDefaults.
@MainActor
@Observable
final class RewriteStore {
    static let shared = RewriteStore()
    private init() { reload() }

    private(set) var rules: [RewriteRule] = []

    func add(_ rule: RewriteRule) {
        rules.insert(rule, at: 0)
        persist()
    }

    func update(_ id: UUID, _ change: (inout RewriteRule) -> Void) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        change(&rules[i])
        persist()
    }

    func remove(id: UUID) {
        rules.removeAll { $0.id == id }
        persist()
    }

    /// Re-read from UserDefaults (after an import or a sync).
    func reload() {
        guard let data = UserDefaults.standard.data(forKey: Preferences.rewriteRulesKey),
              let decoded = try? JSONDecoder().decode([RewriteRule].self, from: data)
        else { rules = []; return }
        rules = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: Preferences.rewriteRulesKey)
    }
}

extension LinkPipeline.Options {
    /// The options from the user's current settings.
    @MainActor static var current: LinkPipeline.Options {
        LinkPipeline.Options(
            unwrapRedirects: Preferences.unwrapRedirects,
            rewrites: RewriteStore.shared.rules,
            upgradeToHTTPS: Preferences.upgradeToHTTPS,
            cleanTracking: Preferences.cleanLinks,
            tracking: TrackingStore.shared.config)
    }
}

/// The user's changes to tracking-parameter removal: their own entries, and
/// the built-ins they edited, switched off or removed. Persisted in UserDefaults.
@MainActor
@Observable
final class TrackingStore {
    static let shared = TrackingStore()
    static let customKey = "customTrackingParameters"
    static let disabledKey = "disabledTrackingParameters"
    static let editedKey = "editedTrackingParameters"
    static let removedKey = "removedTrackingParameters"

    private init() { reload() }

    private(set) var custom: [TrackingParameter] = []
    private(set) var disabledBuiltIns: Set<String> = []
    private(set) var editedBuiltIns: [String: TrackingParameter] = [:]
    private(set) var removedBuiltIns: Set<String> = []

    var config: TrackingConfig {
        TrackingConfig(disabledBuiltIns: disabledBuiltIns, custom: custom,
                       editedBuiltIns: editedBuiltIns, removedBuiltIns: removedBuiltIns)
    }

    /// Whether the built-in list differs from the original in any way.
    var builtInsChanged: Bool {
        !disabledBuiltIns.isEmpty || !editedBuiltIns.isEmpty || !removedBuiltIns.isEmpty
    }

    // MARK: Your own

    func add() {
        custom.append(TrackingParameter(name: ""))
        persist()
    }

    func update(_ id: UUID, _ change: (inout TrackingParameter) -> Void) {
        guard let i = custom.firstIndex(where: { $0.id == id }) else { return }
        change(&custom[i])
        persist()
    }

    func remove(id: UUID) {
        custom.removeAll { $0.id == id }
        persist()
    }

    // MARK: Built-ins (keyed by their original name)

    func setBuiltIn(_ name: String, enabled: Bool) {
        if enabled { disabledBuiltIns.remove(name) } else { disabledBuiltIns.insert(name) }
        persist()
    }

    /// Change a built-in's name or sites in place.
    func editBuiltIn(_ original: TrackingParameter, name: String? = nil, sites: String? = nil) {
        var entry = editedBuiltIns[original.name] ?? TrackingParameter(name: original.name, sites: original.sites)
        if let name { entry.name = name }
        if let sites { entry.sites = sites }
        if entry.name == original.name && entry.sites == original.sites {
            editedBuiltIns[original.name] = nil       // back to the original
        } else {
            editedBuiltIns[original.name] = entry
        }
        persist()
    }

    func isEdited(_ original: TrackingParameter) -> Bool { editedBuiltIns[original.name] != nil }

    func resetBuiltIn(_ original: TrackingParameter) {
        editedBuiltIns[original.name] = nil
        persist()
    }

    func removeBuiltIn(_ original: TrackingParameter) {
        removedBuiltIns.insert(original.name)
        persist()
    }

    /// Undo every change to the built-in list.
    func restoreBuiltIns() {
        disabledBuiltIns = []
        editedBuiltIns = [:]
        removedBuiltIns = []
        persist()
    }

    /// Re-read from UserDefaults (after an import or a sync).
    func reload() {
        let d = UserDefaults.standard
        custom = d.data(forKey: Self.customKey)
            .flatMap { try? JSONDecoder().decode([TrackingParameter].self, from: $0) } ?? []
        disabledBuiltIns = Set(d.stringArray(forKey: Self.disabledKey) ?? [])
        editedBuiltIns = d.data(forKey: Self.editedKey)
            .flatMap { try? JSONDecoder().decode([String: TrackingParameter].self, from: $0) } ?? [:]
        removedBuiltIns = Set(d.stringArray(forKey: Self.removedKey) ?? [])
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(custom) { d.set(data, forKey: Self.customKey) }
        if let data = try? JSONEncoder().encode(editedBuiltIns) { d.set(data, forKey: Self.editedKey) }
        d.set(disabledBuiltIns.sorted(), forKey: Self.disabledKey)
        d.set(removedBuiltIns.sorted(), forKey: Self.removedKey)
    }
}
