import AppKit
import os

private let linkLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "links")

// Four-char codes for the "GetURL" Apple Event. Defined inline so we don't have
// to import the deprecated Carbon framework just for three constants.
//   'GURL' == 0x4755524C, '----' == 0x2D2D2D2D
private let kGetURLEventClass = AEEventClass(0x4755_524C)
private let kGetURLEventID = AEEventID(0x4755_524C)
private let kGetURLDirectObject = AEKeyword(0x2D2D_2D2D)

/// Bridges classic Apple Events (how browsers actually receive clicked links)
/// and the modern `application(_:open:)` path into the LinkStore.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The running delegate. `NSApp.delegate` is SwiftUI's adaptor, not this.
    private(set) static weak var current: AppDelegate?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.current = self
        // Re-establish sandbox access to each browser's profile folder from the
        // persisted security-scoped bookmarks (no-op until the user has granted
        // it, and no-op outside the sandbox where TCC + the real-home path work).
        // This has to happen *here*, not in didFinishLaunching: on a cold launch
        // by a clicked link, the GetURL event is dispatched between the two, and
        // the first picker would otherwise list no browser profiles.
        ChromeAccess.restorePersistedAccess()

        // Register early so a link that *launched* us is still delivered.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: kGetURLEventClass,
            andEventID: kGetURLEventID
        )
        // The window server raises this app's front window when LaunchServices
        // activates it for a routed link. Snapshot the pre-raise z-order while
        // it can still be observed; the URL handler restores it.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                SettingsWindowController.shared.captureOrderSnapshot()
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Whatever holds the default right now is "the previous browser" if the
        // user hands the default to BrowBro later — even from System Settings.
        DefaultBrowser.capturePriorDefault()

        #if SPARKLE
        // Start Sparkle so scheduled update checks run in the background (the
        // Settings toggle and menu item drive on-demand checks). Referencing the
        // singleton is what constructs and starts the updater. The Mac App Store
        // build does not ship Sparkle (guideline 2.4.5(vii)).
        _ = UpdaterController.shared
        #endif

        // Guided first run: transparent, reversible default-browser takeover.
        if !Preferences.hasCompletedOnboarding {
            OnboardingController.shared.show()
        }
        #if !APPSTORE
        // Keep settings in step with a cloud-synced folder, if one is chosen.
        SettingsSync.shared.start()
        #endif
        #if !SPARKLE && !APPSTORE
        // No Sparkle in this build: say when GitHub has a newer release.
        ReleaseCheck.shared.start()
        #endif
        // "Open Link in BrowBro" in the Services menu, and the shortcut that
        // opens the copied link.
        NSApp.servicesProvider = LinkServiceProvider.shared
        NSUpdateDynamicServices()
        OpenLinkHotKey.shared.start()
        // Dev affordance: open a surface at launch for quick visual checks,
        // e.g. `BROWBRO_SHOW=settings ./BrowBro`.
        switch ProcessInfo.processInfo.environment["BROWBRO_SHOW"] {
        case "settings": SettingsWindowController.shared.show()
        case "onboarding": OnboardingController.shared.show()
        default: break
        }
    }

    // A clicked link activates us via LaunchServices, which can arrive with a
    // reopen event. Never let AppKit/SwiftUI respond by conjuring a window —
    // the picker is the only thing a link should summon.
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        false
    }

    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor,
                                 withReplyEvent reply: NSAppleEventDescriptor) {
        guard
            let string = event.paramDescriptor(forKeyword: kGetURLDirectObject)?.stringValue,
            let url = URL(string: string)
        else { return }
        // The sender's process id rides along on the event: the app the link
        // was clicked in. Zero, or a process that has already quit (`open`
        // in a terminal), leaves it unknown.
        let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value ?? 0
        if url.scheme?.lowercased() == BrowBroCommand.scheme { run(url); return }
        handle(url, senderPID: pid)
    }

    // Belt-and-suspenders: the modern URL-delivery path.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == BrowBroCommand.scheme { run(url) } else { handle(url, senderPID: 0) }
        }
    }

    /// The single entry point for every URL macOS hands us (GetURL event and
    /// `application(_:open:)`). Anything that isn't http, https or file is
    /// dropped here, before it can reach history, the picker or a browser's argv
    /// (see `LinkPolicy`).
    /// A `browbro://` link from Shortcuts, a script, the extension or the
    /// bookmarklet. Its web link goes through the usual cleanup; then it opens
    /// in the named target, or is routed like a click (`open`), or always
    /// shows the picker (`pick`).
    private func run(_ commandURL: URL) {
        guard let command = BrowBroCommand.parse(commandURL) else {
            linkLog.notice("ignored a browbro link that isn't open/pick with an http(s) url")
            return
        }
        linkLog.info("browbro \(command.action.rawValue, privacy: .public) link\(command.target.map { " in \($0)" } ?? "", privacy: .public)")
        handle(command.link, senderPID: 0, forcePicker: command.action == .pick, command: command)
    }

    /// A link the user handed over directly (the copied-link shortcut, the
    /// Services menu): cleaned like any link, and always shown in the picker.
    func openRequested(_ url: URL) {
        handle(url, senderPID: 0, forcePicker: true)
    }

    private func handle(_ received: URL, senderPID: pid_t, forcePicker: Bool = false,
                        command: BrowBroCommand? = nil) {
        guard LinkPolicy.isRoutable(received) else {
            linkLog.notice("dropped URL with unsupported scheme \(received.scheme ?? "none", privacy: .public): \(received.absoluteString, privacy: .private(mask: .hash))")
            return
        }
        // The activation raise has already happened by the time the URL event
        // arrives; put a background Settings window back where it was.
        SettingsWindowController.shared.restoreOrderAfterActivationRaise()
        // Read these now: expanding a short link takes a moment, and by then
        // the trigger key may be released and another app in front.
        let triggerHeld = Preferences.triggerModifier.isHeld
        let source = sourceApp(senderPID: senderPID)

        // Unwrap, rewrite and clean before anything sees the link, so history,
        // rules, the picker and the browser all get the same URL.
        let options = LinkPipeline.Options.current
        let first = LinkPipeline.transform(received, options: options)
        log(first)
        guard Preferences.expandShortLinks, ShortLinkResolver.isShortLink(first.url) else {
            route(first.url, source: source, triggerHeld: triggerHeld, forcePicker: forcePicker, command: command)
            return
        }
        Task { @MainActor in
            let expanded = await ShortLinkResolver.resolve(first.url)
            if expanded == first.url {
                linkLog.info("short link not expanded; using it as is")
                self.route(first.url, source: source, triggerHeld: triggerHeld, forcePicker: forcePicker, command: command)
                return
            }
            linkLog.info("expanded short link \(first.url.host ?? "", privacy: .public) → \(expanded.host ?? "", privacy: .public)")
            // The destination may itself be wrapped or carry tracking.
            let second = LinkPipeline.transform(expanded, options: options)
            self.log(second)
            self.route(second.url, source: source, triggerHeld: triggerHeld, forcePicker: forcePicker, command: command)
        }
    }

    private func log(_ result: LinkPipeline.Result) {
        for step in result.steps {
            linkLog.info("link: \(step, privacy: .public)")
        }
    }

    private func route(_ url: URL, source: SourceApp?, triggerHeld: Bool, forcePicker: Bool = false,
                       command: BrowBroCommand? = nil) {
        guard LinkPolicy.isRoutable(url) else { return }
        LinkStore.shared.receive(url)
        if let command, command.action == .open, let name = command.target {
            PickerController.shared.open(url, inTargetNamed: name, background: command.background,
                                         privateWindow: command.privateWindow)
            return
        }
        PickerController.shared.present(for: url, source: source, forcePicker: forcePicker,
                                        triggerHeld: triggerHeld)
    }

    /// The app the link came from: the event's sender when it is a real app,
    /// else the frontmost app (we're a background accessory, so that is
    /// almost always the sender too).
    private func sourceApp(senderPID: pid_t) -> SourceApp? {
        let sender = senderPID > 0 ? NSRunningApplication(processIdentifier: senderPID) : nil
        let candidates = [sender, NSWorkspace.shared.frontmostApplication]
        guard
            let app = candidates.compactMap({ $0 }).first(where: {
                $0.bundleIdentifier != nil
                    && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                    && $0.activationPolicy == .regular
            }),
            let name = app.localizedName
        else { return nil }
        linkLog.info("source \(app.bundleIdentifier ?? "-", privacy: .public) (\(app == sender ? "event sender" : "frontmost", privacy: .public))")
        return SourceApp(name: name, icon: app.icon, bundleID: app.bundleIdentifier)
    }
}
