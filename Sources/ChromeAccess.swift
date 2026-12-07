import AppKit
import os

private let accessLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "access")

/// Gates access to a Chromium browser's (TCC-protected) data folder and helps the
/// user grant it — scoped to just that folder, never Full Disk Access.
///
/// The Mac App Store build runs in the App Sandbox, so `homeDirectoryForCurrentUser`
/// is the container, not the real home. Access therefore goes through:
///   1. a security-scoped bookmark of the folder the user picked in an open panel
///      (required in the sandbox; survives relaunch), one per browser
///   2. the real home directory reconstructed via `getpwuid`
///      (`ChromiumBrowser.realHome`; enough outside the sandbox once TCC has been granted)
@MainActor
enum ChromeAccess {
    /// The data folders we currently have access to, by bundle id, for each
    /// bookmark resolved (or grant made) this session. Prefer these over the
    /// real-home path.
    private static var scopedFolders: [String: URL] = [:]

    /// The one security-scoped URL this process is accessing per browser: the
    /// resolved bookmark, or what the open panel returned (which may be the
    /// parent of the scoped folder). See `hold(_:for:)`.
    private static var accessedURLs: [String: URL] = [:]

    /// Browsers whose bookmark was already looked at this session, so
    /// `restorePersistedAccess()` runs its work once per browser.
    private static var restoreAttempted: Set<String> = []

    /// How a grant attempt ended, for Settings to explain.
    enum GrantResult: Equatable {
        case granted
        case cancelled
        /// The user picked a folder that isn't the browser's user-data folder
        /// (e.g. "Chrome Beta" for Chrome); carries its name for the message.
        case wrongFolder(name: String)
        /// The right folder, but `Local State` still can't be read.
        case unreadable
    }

    /// Chrome keeps its original key, so an existing grant survives the update.
    private static func bookmarkKey(_ browser: ChromiumBrowser) -> String {
        browser == .chrome ? "chromeSupportFolderBookmark" : "\(browser.bundleID).supportFolderBookmark"
    }

    /// The Chromium browsers that are installed, in `ChromiumBrowser.all` order.
    static var installedBrowsers: [ChromiumBrowser] {
        ChromiumBrowser.all.filter { BrowserLauncher.appURL(of: $0) != nil }
    }

    /// The data folder BrowBro reads `browser`'s profiles from.
    static func supportFolder(_ browser: ChromiumBrowser) -> URL {
        scopedFolders[browser.bundleID] ?? browser.dataFolder
    }

    /// `supportFolder(_:)` for display, with the real home shortened to `~`.
    static func displayPath(_ browser: ChromiumBrowser) -> String {
        let path = supportFolder(browser).path
        let home = ChromiumBrowser.realHome.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func localStateURL(_ browser: ChromiumBrowser) -> URL {
        // AppDelegate restores bookmarks in willFinishLaunching; this is the
        // backstop for any read that could still come first (a no-op once a
        // scope is live, or outside the sandbox).
        restorePersistedAccess()
        return supportFolder(browser).appendingPathComponent("Local State")
    }

    /// True only if we can actually read Local State (i.e. access is granted).
    static func canReadLocalState(_ browser: ChromiumBrowser) -> Bool {
        guard BrowserLauncher.appURL(of: browser) != nil else { return false }
        return (try? Data(contentsOf: localStateURL(browser))) != nil
    }

    /// Re-establish sandbox access from previously saved bookmarks. Safe to call
    /// more than once; each browser's bookmark is resolved once per session.
    /// Unsandboxed launches still work off the real-home path if this fails
    /// (TCC is independent of bookmarks).
    static func restorePersistedAccess() {
        for browser in ChromiumBrowser.all where !restoreAttempted.contains(browser.bundleID) {
            restoreAttempted.insert(browser.bundleID)
            restore(browser)
        }
    }

    private static func restore(_ browser: ChromiumBrowser) {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey(browser)) else { return }
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale)
            // Earlier builds accepted any folder holding a Local State; a saved
            // grant of "Chrome Beta" must not keep feeding stable Chrome.
            guard isUserDataFolder(url, of: browser, home: ChromiumBrowser.realHome) else {
                accessLog.error("dropping \(browser.label, privacy: .public) folder bookmark that isn't its user-data folder")
                UserDefaults.standard.removeObject(forKey: bookmarkKey(browser))
                return
            }
            // Adopt the folder either way: a refused scope simply leaves Local
            // State unreadable, and Settings offers the grant again.
            scopedFolders[browser.bundleID] = url
            if url.startAccessingSecurityScopedResource() {
                hold(url, for: browser)
                accessLog.info("restored \(browser.label, privacy: .public) folder access from bookmark")
            } else {
                accessLog.info("\(browser.label, privacy: .public) folder bookmark resolved, but no security scope was granted")
            }
            if stale { saveBookmark(for: url, browser: browser) }
        } catch {
            accessLog.error("couldn't resolve \(browser.label, privacy: .public) folder bookmark: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ask the user to grant access to *just* the browser's data folder via an open panel.
    @discardableResult
    static func requestAccess(_ browser: ChromiumBrowser) -> GrantResult {
        let folder = browser.dataFolder
        let panel = NSOpenPanel()
        panel.message = "Select your \(browser.label) folder (“\(folder.lastPathComponent)”) so BrowBro can read your profile list. This grants access to only this folder — not your whole disk."
        panel.prompt = "Grant Access"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        // Open at the parent folder so the data folder is right there to pick.
        // The open panel is out-of-process, so it can see the real home even in the sandbox.
        panel.directoryURL = folder.deletingLastPathComponent()

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return .cancelled }

        // The panel's grant is a security scope on exactly what was picked;
        // it must be balanced with a stop whether or not we keep it.
        let started = url.startAccessingSecurityScopedResource()
        guard let picked = resolveDataFolder(from: url, for: browser) else {
            if started { url.stopAccessingSecurityScopedResource() }
            accessLog.notice("refused \(browser.label, privacy: .public) folder grant: \(url.path, privacy: .private(mask: .hash)) is not its user-data folder")
            return .wrongFolder(name: url.lastPathComponent)
        }
        if started { hold(url, for: browser) }
        scopedFolders[browser.bundleID] = picked
        saveBookmark(for: picked, browser: browser)
        return canReadLocalState(browser) ? .granted : .unreadable
    }

    /// Fallback only: Full Disk Access (broader). Used if scoped access is refused.
    /// Hidden from the Mac App Store binary — review treats FDA as overreach when
    /// an open panel already covers the browser's folder.
    static func openFullDiskAccessSettings() {
        #if APPSTORE
        return
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    /// The picked folder if it *is* the browser's user-data folder, or its child
    /// of that name if the user picked the parent (e.g. `Chrome` in `Google`).
    /// Nothing else qualifies — notably not "Chrome Beta" / "Chrome Canary",
    /// siblings right there in the panel's start folder: their profile
    /// directories would be launched in stable Chrome, which silently creates
    /// empty profiles with those names.
    private static func resolveDataFolder(from url: URL, for browser: ChromiumBrowser) -> URL? {
        [url, url.appendingPathComponent(browser.dataFolder.lastPathComponent, isDirectory: true)]
            .first { isUserDataFolder($0, of: browser, home: ChromiumBrowser.realHome) }
    }

    /// Whether `url` names `browser`'s user-data folder under `home`. Compares
    /// the literal standardized paths, then symlink-resolved ones (a relocated
    /// home), so it holds inside the sandbox where resolution may not be able
    /// to see every parent directory.
    nonisolated static func isUserDataFolder(_ url: URL, of browser: ChromiumBrowser, home: URL) -> Bool {
        let expected = browser.dataFolder(home: home)
        if url.standardizedFileURL.path == expected.standardizedFileURL.path { return true }
        return url.standardizedFileURL.resolvingSymlinksInPath().path
            == expected.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Keep exactly one security scope open per browser — the newest. Every
    /// successful `startAccessingSecurityScopedResource` needs a matching stop,
    /// or each re-grant leaks a sandbox extension for the life of the process.
    private static func hold(_ url: URL, for browser: ChromiumBrowser) {
        accessedURLs[browser.bundleID]?.stopAccessingSecurityScopedResource()
        accessedURLs[browser.bundleID] = url
    }

    /// Persist the grant. The sandbox only has
    /// `com.apple.security.files.user-selected.read-only`, so the bookmark must
    /// ask for read-only scope too — a read-write security-scoped bookmark of a
    /// read-only grant fails to create.
    private static func saveBookmark(for folder: URL, browser: ChromiumBrowser) {
        do {
            let data = try folder.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            UserDefaults.standard.set(data, forKey: bookmarkKey(browser))
        } catch {
            // Unsandboxed: TCC still lets us read the real-home path next launch.
            // Sandboxed: the next launch will ask again. Either way, this session works.
            accessLog.error("couldn't save \(browser.label, privacy: .public) folder bookmark: \(error.localizedDescription, privacy: .public)")
        }
    }
}
