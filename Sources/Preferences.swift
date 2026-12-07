import AppKit
import Foundation
import ServiceManagement

/// A keyboard modifier the user can hold to summon the picker. Backed by its
/// raw string so it persists cleanly in UserDefaults / `@AppStorage`.
///
/// ⌃ (Control) is deliberately absent: ⌃-click is a secondary click on macOS,
/// so the source app shows a context menu and the link never reaches BrowBro.
/// Versions up to 0.1.7 offered it; a saved `"control"` no longer decodes, and
/// both readers (`Preferences.triggerModifier` and Settings' `@AppStorage`)
/// fall back to the default, ⌥.
enum TriggerModifier: String, CaseIterable {
    case command, option, shift

    /// What an unknown or retired saved value (e.g. `"control"`) reads as.
    static let fallback: TriggerModifier = .option

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .command: .command
        case .option: .option
        case .shift: .shift
        }
    }

    /// The glyph shown on the Settings segmented control.
    var symbol: String {
        switch self {
        case .command: "\u{2318}"   // ⌘
        case .option: "\u{2325}"    // ⌥
        case .shift: "\u{21E7}"     // ⇧
        }
    }

    var name: String {
        switch self {
        case .command: "Command"
        case .option: "Option"
        case .shift: "Shift"
        }
    }

    /// The key that opens a pick in the background: ⇧, or ⌥ when ⇧ is the
    /// trigger key (it may still be held when the picker appears).
    var backgroundFlag: NSEvent.ModifierFlags { self == .shift ? .option : .shift }
    var backgroundSymbol: String { self == .shift ? "\u{2325}" : "\u{21E7}" }

    /// Whether this modifier is physically held *right now*. Read the instant a
    /// link arrives (moments after the click), so a still-held key is detected —
    /// this is a snapshot of hardware state and needs no special permission.
    var isHeld: Bool {
        NSEvent.modifierFlags.contains(flag)
    }
}

/// How the picker lays out its targets.
enum PickerStyle: String, CaseIterable, Identifiable {
    /// A vertical list with names (the original).
    case list
    /// A horizontal strip of icons, the highlighted one's name underneath.
    case row
    /// Icons in a circle around the cursor, each named. More than
    /// `ringLimit` targets fall back to `row`.
    case ring

    static let ringLimit = 12

    var id: String { rawValue }
    var label: String {
        switch self {
        case .list: "List"
        case .row: "Row"
        case .ring: "Ring"
        }
    }
}

/// What's behind the picker's targets.
enum PickerBackground: String, CaseIterable, Identifiable {
    /// The system popover material: light or dark with the system appearance.
    case standard
    /// A dark, see-through blur (the HUD material) that lets the wallpaper
    /// and windows behind tint it. Always dark, so text is light.
    case glass

    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: "Standard"
        case .glass: "Glass"
        }
    }
    var material: NSVisualEffectView.Material {
        switch self {
        case .standard: .popover
        case .glass: .hudWindow
        }
    }
    /// Glass forces dark mode so the colours and text suit the dark blur.
    var appearance: NSAppearance? {
        self == .glass ? NSAppearance(named: .darkAqua) : nil
    }
}

/// v1 preferences, backed by UserDefaults (Decision: UserDefaults for prefs).
enum Preferences {
    static let rememberLastKey = "rememberLastTarget"
    static let skipSingleKey = "skipPickerForSingleTarget"
    static let onboardingKey = "hasCompletedOnboarding"
    static let lastUsedTargetKey = "lastUsedTargetID"
    static let targetOrderKey = "targetOrder"
    static let hiddenTargetsKey = "hiddenTargets"
    static let requireModifierKey = "requireModifierForPicker"
    static let triggerModifierKey = "triggerModifier"
    static let defaultTargetKey = "defaultTargetID"
    static let privateWindowsEnabledKey = "privateWindowsEnabled"
    static let privateEnabledTargetsKey = "privateEnabledTargets"
    static let rulesKey = "urlRules"
    static let cleanLinksKey = "cleanLinks"
    static let unwrapRedirectsKey = "unwrapRedirects"
    static let upgradeToHTTPSKey = "upgradeToHTTPS"
    static let expandShortLinksKey = "expandShortLinks"
    static let rewriteRulesKey = "rewriteRules"
    static let targetQuickKeysKey = "targetQuickKeys"
    static let openInCurrentSpaceKey = "openInCurrentSpace"
    static let currentDisplayOnlyKey = "currentDisplayOnly"
    static let pickerStyleKey = "pickerStyle"
    static let pickerBackgroundKey = "pickerBackground"
    static var pickerBackground: PickerBackground {
        UserDefaults.standard.string(forKey: pickerBackgroundKey).flatMap(PickerBackground.init) ?? .standard
    }

    static var pickerStyle: PickerStyle {
        UserDefaults.standard.string(forKey: pickerStyleKey).flatMap(PickerStyle.init) ?? .list
    }

    /// Remove tracking parameters (`utm_*`, `fbclid`, …) from incoming links.
    /// On by default.
    static var cleanLinks: Bool {
        get { UserDefaults.standard.object(forKey: cleanLinksKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: cleanLinksKey) }
    }

    /// Open the link inside Google, Outlook Safe Links, Facebook… redirect
    /// wrappers. Local only. On by default.
    static var unwrapRedirects: Bool {
        get { UserDefaults.standard.object(forKey: unwrapRedirectsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: unwrapRedirectsKey) }
    }

    /// Turn `http://` links into `https://` (not local hosts or explicit ports).
    static var upgradeToHTTPS: Bool {
        get { UserDefaults.standard.bool(forKey: upgradeToHTTPSKey) }
        set { UserDefaults.standard.set(newValue, forKey: upgradeToHTTPSKey) }
    }

    /// Follow known short links to their destination before routing. Contacts
    /// the shortener, so off by default.
    static var expandShortLinks: Bool {
        get { UserDefaults.standard.bool(forKey: expandShortLinksKey) }
        set { UserDefaults.standard.set(newValue, forKey: expandShortLinksKey) }
    }

    /// Pre-highlight whatever you picked last time.
    static var rememberLast: Bool {
        get { UserDefaults.standard.bool(forKey: rememberLastKey) }
        set { UserDefaults.standard.set(newValue, forKey: rememberLastKey) }
    }

    /// If only one browser is shown, just open it.
    static var skipSingle: Bool {
        get { UserDefaults.standard.bool(forKey: skipSingleKey) }
        set { UserDefaults.standard.set(newValue, forKey: skipSingleKey) }
    }

    static var hasCompletedOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: onboardingKey) }
        set { UserDefaults.standard.set(newValue, forKey: onboardingKey) }
    }

    static var lastUsedTargetID: String? {
        get { UserDefaults.standard.string(forKey: lastUsedTargetKey) }
        set { UserDefaults.standard.set(newValue, forKey: lastUsedTargetKey) }
    }

    /// When on, a plain click opens `defaultTargetID` directly; the picker only
    /// appears while `triggerModifier` is held. Off (default) = always pick.
    static var requireModifierForPicker: Bool {
        get { UserDefaults.standard.bool(forKey: requireModifierKey) }
        set { UserDefaults.standard.set(newValue, forKey: requireModifierKey) }
    }

    /// The key held to summon the picker in modifier mode.
    static var triggerModifier: TriggerModifier {
        get { TriggerModifier(rawValue: UserDefaults.standard.string(forKey: triggerModifierKey) ?? "") ?? .fallback }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: triggerModifierKey) }
    }

    /// The target a plain click opens in modifier mode. Nil until chosen; the
    /// picker falls back to the top of the catalog.
    static var defaultTargetID: String? {
        get { UserDefaults.standard.string(forKey: defaultTargetKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultTargetKey) }
    }

    /// Master switch for the Private Windows feature. Off (default) = no
    /// Private Window variants exist anywhere; per-target opt-ins are kept so
    /// switching back on restores them.
    static var privateWindowsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: privateWindowsEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: privateWindowsEnabledKey) }
    }

    /// Base-target ids the user opted into a Private Window variant for.
    static var privateEnabledTargets: [String] {
        get { UserDefaults.standard.stringArray(forKey: privateEnabledTargetsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: privateEnabledTargetsKey) }
    }

    /// Per-target direct-pick keys. Values are normalized single characters;
    /// missing or duplicate entries fall back to the target's current position.
    static var targetQuickKeys: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: targetQuickKeysKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: targetQuickKeysKey) }
    }

    /// - Parameter listed: The target ids in the list being shown. A custom key
    ///   only takes a position's digit away when its target is in that list,
    ///   so a hidden target's key doesn't leave a dead digit.
    static func quickKey(for targetID: String, at index: Int, among listed: [String]? = nil) -> String? {
        let keys = targetQuickKeys
        if let key = keys[targetID], !key.isEmpty { return key }
        let candidate = index < 9 ? String(index + 1) : nil
        guard let candidate else { return nil }
        let shown = listed.map(Set.init)
        if keys.contains(where: { id, key in
            (shown?.contains(id) ?? true) && key.caseInsensitiveCompare(candidate) == .orderedSame
        }) {
            return nil
        }
        return candidate
    }

    /// Open the link in a window on a visible Space, so macOS does not switch
    /// Spaces. On by default.
    static var openInCurrentSpace: Bool {
        UserDefaults.standard.object(forKey: openInCurrentSpaceKey) as? Bool ?? true
    }

    /// Limit `openInCurrentSpace` to the display of the frontmost window.
    /// Asks for Automation when turned on. Off by default.
    static var currentDisplayOnly: Bool {
        UserDefaults.standard.bool(forKey: currentDisplayOnlyKey)
    }
}

/// Keep BrowBro ready so the picker is instant (login item via SMAppService).
@MainActor
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
