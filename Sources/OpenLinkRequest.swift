import AppKit
import Carbon.HIToolbox
import Observation
import os

private let requestLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "links")

/// Links the user hands to BrowBro directly, rather than by clicking one:
/// the "open copied link" shortcut and the "Open Link in BrowBro" service.
/// Both are cleaned like any other link and always show the picker.
@MainActor
enum OpenLinkRequest {
    /// Open the first web link in `text` (or `url`), or beep if there is none.
    static func open(text: String?, url: URL? = nil, via: String) {
        let found = url.flatMap { LinkFinder.firstLink(in: $0.absoluteString) }
            ?? text.flatMap(LinkFinder.firstLink(in:))
        guard let link = found else {
            requestLog.info("\(via, privacy: .public): no web link found")
            NSSound.beep()
            return
        }
        requestLog.info("\(via, privacy: .public): opening a link")
        AppDelegate.current?.openRequested(link)
    }

    /// The link on the clipboard: a copied URL, else the first link in copied text.
    static func openClipboard() {
        let board = NSPasteboard.general
        let url = board.string(forType: .URL).flatMap(URL.init(string:))
        open(text: board.string(forType: .string), url: url, via: "clipboard shortcut")
    }
}

/// The Services menu item "Open Link in BrowBro" (declared in Info.plist as
/// NSServices → NSMessage `openLink`): opens the link in the selected text.
final class LinkServiceProvider: NSObject {
    static let shared = LinkServiceProvider()

    @objc func openLink(_ pboard: NSPasteboard, userData: String?,
                        error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let url = pboard.string(forType: .URL).flatMap(URL.init(string:))
        let text = pboard.string(forType: .string)
        if url.flatMap({ LinkFinder.firstLink(in: $0.absoluteString) }) == nil,
           text.flatMap(LinkFinder.firstLink(in:)) == nil {
            error.pointee = "The selection doesn't contain a web link." as NSString
        }
        Task { @MainActor in OpenLinkRequest.open(text: text, url: url, via: "service") }
    }
}

/// A system-wide shortcut that opens the link on the clipboard. Uses the
/// Carbon hot-key API, which needs no Accessibility or Input Monitoring
/// permission: macOS only tells us when this exact key combination is pressed.
@MainActor
@Observable
final class OpenLinkHotKey {
    static let shared = OpenLinkHotKey()

    struct Shortcut: Equatable {
        let keyCode: UInt32
        /// NSEvent.ModifierFlags raw value: ⌘ ⌥ ⌃ ⇧ only.
        let modifiers: UInt
        /// "⌃⌥⌘L"
        let display: String
    }

    static let keyCodeKey = "openLinkHotKeyCode"
    static let modifiersKey = "openLinkHotKeyModifiers"
    static let displayKey = "openLinkHotKeyDisplay"

    private(set) var shortcut: Shortcut?
    /// Set when macOS refused the combination (another app already uses it).
    private(set) var registrationFailed = false

    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?

    private init() {
        shortcut = Self.saved()
    }

    private static func saved() -> Shortcut? {
        let d = UserDefaults.standard
        guard let display = d.string(forKey: displayKey), d.object(forKey: keyCodeKey) != nil else { return nil }
        return Shortcut(keyCode: UInt32(d.integer(forKey: keyCodeKey)),
                        modifiers: UInt(d.integer(forKey: modifiersKey)), display: display)
    }

    /// Call once at launch.
    func start() {
        installHandler()
        register()
    }

    /// Settings changed underneath (import or sync): pick up the saved shortcut.
    func reload() {
        let latest = Self.saved()
        guard latest != shortcut else { return }
        shortcut = latest
        register()
    }

    func set(_ new: Shortcut?) {
        let d = UserDefaults.standard
        if let new {
            d.set(Int(new.keyCode), forKey: Self.keyCodeKey)
            d.set(Int(new.modifiers), forKey: Self.modifiersKey)
            d.set(new.display, forKey: Self.displayKey)
        } else {
            [Self.keyCodeKey, Self.modifiersKey, Self.displayKey].forEach(d.removeObject(forKey:))
        }
        shortcut = new
        register()
    }

    /// While Settings records a new shortcut, the old one mustn't fire.
    func suspend() { unregister() }
    func resume() { register() }

    private func register() {
        unregister()
        registrationFailed = false
        guard let shortcut else { return }
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        let id = EventHotKeyID(signature: OSType(0x4242_4C4B), id: 1)   // 'BBLK'
        let status = RegisterEventHotKey(shortcut.keyCode, carbon, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            hotKeyRef = nil
            registrationFailed = true
            requestLog.error("couldn't register the open-link shortcut \(shortcut.display, privacy: .public): \(status, privacy: .public)")
        } else {
            requestLog.info("open-link shortcut is \(shortcut.display, privacy: .public)")
        }
    }

    private func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { OpenLinkRequest.openClipboard() }
            }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    /// "⌃⌥⇧⌘" in Apple's order, then the key.
    static func display(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        let named: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
                                       123: "←", 124: "→", 125: "↓", 126: "↑",
                                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
                                       98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let name = named[keyCode] { return s + name }
        let key = (characters ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        return s + (key.isEmpty ? "Key \(keyCode)" : key)
    }
}
