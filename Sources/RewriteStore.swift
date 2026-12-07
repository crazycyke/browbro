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
            cleanTracking: Preferences.cleanLinks)
    }
}
