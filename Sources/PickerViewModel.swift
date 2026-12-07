import AppKit
import Observation

/// The app a link came from: the sender of the URL event when macOS reports
/// one, else whatever app was frontmost when the link arrived. Shown in the
/// picker header and matched by source-app rules.
struct SourceApp {
    let name: String
    let icon: NSImage?
    let bundleID: String?
}

/// State + keyboard behavior for the picker. Mutated by the panel's key
/// handler; observed by the SwiftUI view.
///
/// Keyboard model (with one-keystroke direct-pick keys):
///   ↑ / ↓   move the highlight (clamped at the ends)
///   badge   open that target immediately
///   A–Z     jump to the first target starting with that letter
///   Enter   open the highlighted target (with ⇧, or ⌥ if ⇧ is the trigger
///           key: open it in the background; same for keys and clicks)
///   ⌘C     copy the URL
///   ⌘,     open Settings (the link is not opened; it stays in Recents)
///   ?       show / hide the shortcuts card
///   ⌘-click make a rule: this site always opens in that target
///   Esc     close the shortcuts card, else cancel — the link does not open
@MainActor
@Observable
final class PickerViewModel {
    let url: URL
    let source: SourceApp?
    let targets: [LaunchTarget]
    private(set) var selectedIndex: Int
    private(set) var copied = false
    /// The "?" shortcuts card is showing.
    private(set) var showingHelp = false
    /// Targets per line in the Row style's grid; ↑↓ move a whole line there.
    var columns = 1
    private var copiedGeneration = 0

    /// The chosen target, and whether to open it in the background (the
    /// browser doesn't come to the front).
    var onCommit: ((LaunchTarget, Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// ⌘-click: remember this site → target as a rule, then open it.
    var onMakeRule: ((LaunchTarget) -> Void)?
    /// Right-click → "Always Open Links from <app> Here": a source-app rule, then open.
    var onMakeSourceRule: ((LaunchTarget) -> Void)?

    // MARK: Right-click menu

    /// The site a "Always Open … Here" rule would cover: the host without "www.".
    var ruleSite: String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// The private-window version of a target, when its browser has one and
    /// it isn't private already. Not added to the picker; opened directly.
    func privateVariant(at index: Int) -> LaunchTarget? {
        guard targets.indices.contains(index) else { return nil }
        let t = targets[index]
        guard !t.isPrivate, let capability = PrivateWindow.capability(for: t.bundleID) else { return nil }
        return LaunchTarget(id: "private:\(t.id)", name: "\(t.name) \(capability.dialect)",
                            subtitle: t.subtitle, appURL: t.appURL, bundleID: t.bundleID,
                            kind: t.kind, colorARGB: t.colorARGB,
                            privateFlag: capability.flag, pictureURL: t.pictureURL)
    }

    func openPrivate(at index: Int) {
        guard let variant = privateVariant(at: index) else { return }
        onCommit?(variant, false)
    }

    func makeSiteRule(at index: Int) {
        guard targets.indices.contains(index), ruleSite != nil else { return }
        onMakeRule?(targets[index])
    }

    func makeSourceRule(at index: Int) {
        guard targets.indices.contains(index), source?.bundleID != nil else { return }
        onMakeSourceRule?(targets[index])
    }

    /// The content changed size (the shortcuts card opened or closed).
    var onResize: (() -> Void)?

    func toggleHelp() {
        showingHelp.toggle()
        onResize?()
    }

    /// A click on a target: ⌘ makes a rule, ⇧ (or ⌥) opens in the background.
    func click(at index: Int) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command), targets.indices.contains(index), url.host != nil {
            onMakeRule?(targets[index])
            return
        }
        commit(at: index, inBackground: Self.wantsBackground(flags))
    }

    init(url: URL, targets: [LaunchTarget], source: SourceApp? = nil, initialSelection: Int = 0) {
        self.url = url
        self.targets = targets
        self.source = source
        self.selectedIndex = targets.isEmpty ? 0 : min(max(initialSelection, 0), targets.count - 1)
    }

    func select(_ index: Int) {
        guard targets.indices.contains(index) else { return }
        selectedIndex = index
    }

    func moveDown() { select(selectedIndex + 1) }
    func moveUp() { select(selectedIndex - 1) }

    func commitSelected(inBackground: Bool = false) {
        commit(at: selectedIndex, inBackground: inBackground)
    }

    func commit(at index: Int, inBackground: Bool = false) {
        guard targets.indices.contains(index) else { return }
        onCommit?(targets[index], inBackground)
    }

    /// Whether the background key is held in `flags` (see `TriggerModifier.backgroundFlag`).
    static func wantsBackground(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(Preferences.triggerModifier.backgroundFlag)
    }

    func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        copiedGeneration += 1
        let generation = copiedGeneration
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedGeneration == generation { copied = false }
        }
    }

    /// Handle a key event forwarded from the panel. Returns true if consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53:                                     // esc
            if showingHelp { toggleHelp() } else { onCancel?() }
            return true
        case 36, 76: commitSelected(inBackground: Self.wantsBackground(event.modifierFlags)); return true   // return / enter
        case 124: moveDown(); return true            // right arrow
        case 123: moveUp(); return true              // left arrow
        case 125: select(min(selectedIndex + columns, targets.count - 1)); return true   // down arrow
        case 126: select(max(selectedIndex - columns, 0)); return true                   // up arrow
        default:
            break
        }
        let chars = event.charactersIgnoringModifiers?.lowercased()
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // keyCode 8 = "C" on a US keyboard; characters cover other layouts.
        if mods == .command, chars == "c" || event.keyCode == 8 {
            copyURL()
            return true
        }
        if mods == .command, chars == "," {
            onOpenSettings?()
            return true
        }
        if event.characters == "?" {
            toggleHelp()
            return true
        }
        // Digits go by physical key and come before the ⌘ guard: the trigger
        // key (⌘ or ⇧) is often still held when the picker appears, ⇧1 types
        // "!", and AZERTY's unshifted top row types "&é\"'(…", not digits.
        // The digit opens whichever target shows it as its key (custom or
        // position-based).
        if let n = Self.digit(forKeyCode: event.keyCode) {
            if let index = quickKeyIndex(String(n)) {
                commit(at: index, inBackground: Self.wantsBackground(event.modifierFlags))
            }
            return true
        }
        guard !event.modifierFlags.contains(.command),
              let chars = chars, chars.count == 1
        else { return false }
        if let index = quickKeyIndex(chars) {          // custom picker key
            commit(at: index, inBackground: Self.wantsBackground(event.modifierFlags))
            return true
        }
        if chars.first?.isLetter == true {             // first-letter jump
            if let hit = targets.firstIndex(where: { $0.name.lowercased().hasPrefix(chars) }) {
                select(hit)
            }
            return true
        }
        return false
    }

    /// The key shown for the target at `index` (custom or position-based).
    func quickKey(at index: Int) -> String? {
        guard targets.indices.contains(index) else { return nil }
        return Preferences.quickKey(for: targets[index].id, at: index, among: targets.map(\.id))
    }

    /// The target whose picker key (custom or position-based) is `key`.
    private func quickKeyIndex(_ key: String) -> Int? {
        let ids = targets.map(\.id)
        return targets.indices.first {
            Preferences.quickKey(for: targets[$0].id, at: $0, among: ids)?.lowercased() == key.lowercased()
        }
    }

    /// Quick-key digit 1–9 for a virtual key code, whatever the layout or
    /// modifiers: the number row (kVK_ANSI_1…9) and the keypad (kVK_ANSI_Keypad1…9).
    /// 0 is not a quick key.
    nonisolated static func digit(forKeyCode keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18, 83: 1
        case 19, 84: 2
        case 20, 85: 3
        case 21, 86: 4
        case 23, 87: 5
        case 22, 88: 6
        case 26, 89: 7
        case 28, 91: 8
        case 25, 92: 9
        default: nil
        }
    }
}
