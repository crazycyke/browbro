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

/// The user's changes to tracking-parameter removal: their own entries and
/// the built-ins they switched off. Persisted in UserDefaults.
@MainActor
@Observable
final class TrackingStore {
    static let shared = TrackingStore()
    static let customKey = "customTrackingParameters"
    static let disabledKey = "disabledTrackingParameters"

    private init() { reload() }

    private(set) var custom: [TrackingParameter] = []
    private(set) var disabledBuiltIns: Set<String> = []

    var config: TrackingConfig { TrackingConfig(disabledBuiltIns: disabledBuiltIns, custom: custom) }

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

    func setBuiltIn(_ name: String, enabled: Bool) {
        if enabled { disabledBuiltIns.remove(name) } else { disabledBuiltIns.insert(name) }
        persist()
    }

    /// Edit a built-in: copy it to the user's list, where it can be changed
    /// or deleted, and switch the built-in off so only the copy applies.
    func customize(_ builtIn: TrackingParameter) {
        if !custom.contains(where: { $0.key == builtIn.key && $0.isPrefix == builtIn.isPrefix }) {
            custom.append(TrackingParameter(name: builtIn.name, sites: builtIn.sites))
        }
        disabledBuiltIns.insert(builtIn.name)
        persist()
    }

    /// Whether `builtIn` was copied to the user's list to be edited.
    func isCustomized(_ builtIn: TrackingParameter) -> Bool {
        disabledBuiltIns.contains(builtIn.name)
            && custom.contains { $0.key == builtIn.key && $0.isPrefix == builtIn.isPrefix }
    }

    func restoreBuiltIns() {
        disabledBuiltIns = []
        persist()
    }

    /// Re-read from UserDefaults (after an import or a sync).
    func reload() {
        let d = UserDefaults.standard
        custom = d.data(forKey: Self.customKey)
            .flatMap { try? JSONDecoder().decode([TrackingParameter].self, from: $0) } ?? []
        disabledBuiltIns = Set(d.stringArray(forKey: Self.disabledKey) ?? [])
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(custom) { d.set(data, forKey: Self.customKey) }
        d.set(disabledBuiltIns.sorted(), forKey: Self.disabledKey)
    }
}
