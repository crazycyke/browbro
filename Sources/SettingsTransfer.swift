import AppKit
import os

private let syncLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "sync")

/// The settings that move between Macs, as one JSON file.
///
/// Only the user's choices travel: rules, rewrites, link cleanup, the picker's
/// order, visibility and keys, private windows and behavior. What belongs to
/// one Mac stays: the default-browser state, login item, browser-folder access
/// (security-scoped bookmarks), history and the last-used target.
///
/// File shape (version 1):
/// ```json
/// { "format": "BrowBro settings", "version": 1, "savedAt": "2026-12-07T14:00:00Z",
///   "savedOn": "Craig's MacBook Pro", "appVersion": "0.2.0",
///   "settings": { "urlRules": [ … ], "cleanLinks": true, … } }
/// ```
enum SettingsSnapshot {
    static let format = "BrowBro settings"
    static let version = 1
    static let fileName = "BrowBro Settings.json"

    /// Settings stored as JSON-encoded Data; they appear in the file as JSON.
    private static let jsonDataKeys: Set<String> = [
        Preferences.rulesKey, Preferences.rewriteRulesKey, TrackingStore.customKey,
        TrackingStore.editedKey,
    ]

    /// Every key that travels. Keep in step with `Preferences`.
    static let keys: [String] = [
        Preferences.rulesKey, Preferences.rewriteRulesKey,
        Preferences.cleanLinksKey, Preferences.unwrapRedirectsKey,
        Preferences.upgradeToHTTPSKey, Preferences.expandShortLinksKey,
        Preferences.targetOrderKey, Preferences.hiddenTargetsKey,
        Preferences.targetQuickKeysKey, Preferences.defaultTargetKey,
        Preferences.requireModifierKey, Preferences.triggerModifierKey,
        Preferences.rememberLastKey, Preferences.skipSingleKey,
        Preferences.privateWindowsEnabledKey, Preferences.privateEnabledTargetsKey,
        Preferences.openInCurrentSpaceKey, Preferences.currentDisplayOnlyKey,
        Preferences.pickerStyleKey,
        Preferences.pickerBackgroundKey,
        TrackingStore.customKey, TrackingStore.disabledKey,
        TrackingStore.editedKey, TrackingStore.removedKey,
        OpenLinkHotKey.keyCodeKey, OpenLinkHotKey.modifiersKey, OpenLinkHotKey.displayKey,
    ]

    struct File {
        var settings: [String: Any]
        var savedAt: Date?
        var savedOn: String?
        /// Changes on every save. Sync compares it rather than dates, because
        /// two Macs' clocks needn't agree.
        var revision: String?
    }

    enum ReadError: LocalizedError {
        case notSettings, newerVersion(Int)
        var errorDescription: String? {
            switch self {
            case .notSettings: "This isn't a BrowBro settings file."
            case .newerVersion(let v): "This file was saved by a newer BrowBro (format \(v)). Update BrowBro to use it."
            }
        }
    }

    /// The current settings, as plain JSON values.
    static func current(_ defaults: UserDefaults = .standard) -> [String: Any] {
        var settings: [String: Any] = [:]
        for key in keys {
            guard let value = defaults.object(forKey: key) else { continue }
            if jsonDataKeys.contains(key) {
                guard let data = value as? Data,
                      let json = try? JSONSerialization.jsonObject(with: data) else { continue }
                settings[key] = json
            } else if JSONSerialization.isValidJSONObject([value]) {
                settings[key] = value
            }
        }
        return settings
    }

    /// Canonical bytes for comparing two settings dictionaries.
    static func fingerprint(_ settings: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])) ?? Data()
    }

    /// Sub-second precision, so two quick saves on different Macs still order.
    private static func dateFormatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        if fractional { f.formatOptions.insert(.withFractionalSeconds) }
        return f
    }

    static func encode(_ settings: [String: Any], savedAt: Date = Date(),
                       revision: String = UUID().uuidString) throws -> Data {
        let file: [String: Any] = [
            "revision": revision,
            "format": format,
            "version": version,
            "savedAt": dateFormatter(fractional: true).string(from: savedAt),
            "savedOn": Host.current().localizedName ?? "a Mac",
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "settings": settings,
        ]
        return try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    static func decode(_ data: Data) throws -> File {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["format"] as? String == format,
              let settings = root["settings"] as? [String: Any] else { throw ReadError.notSettings }
        let fileVersion = root["version"] as? Int ?? 0
        guard fileVersion <= version else { throw ReadError.newerVersion(fileVersion) }
        return File(settings: settings,
                    savedAt: (root["savedAt"] as? String).flatMap {
                        dateFormatter(fractional: true).date(from: $0) ?? dateFormatter(fractional: false).date(from: $0)
                    },
                    savedOn: root["savedOn"] as? String,
                    revision: root["revision"] as? String ?? root["savedAt"] as? String)
    }

    /// Replace this Mac's travelling settings with `settings`. Keys the file
    /// doesn't have go back to their defaults; keys BrowBro doesn't know are
    /// ignored. Then the in-memory stores reload.
    @MainActor
    static func apply(_ settings: [String: Any], to defaults: UserDefaults = .standard) {
        for key in keys {
            guard let value = settings[key], !(value is NSNull) else {
                defaults.removeObject(forKey: key)
                continue
            }
            if jsonDataKeys.contains(key) {
                if let data = try? JSONSerialization.data(withJSONObject: value) {
                    defaults.set(data, forKey: key)
                }
            } else {
                defaults.set(value, forKey: key)
            }
        }
        RuleStore.shared.reload()
        RewriteStore.shared.reload()
        TrackingStore.shared.reload()
        TargetCatalog.shared.refresh()
        OpenLinkHotKey.shared.reload()
    }
}

// MARK: - Export / import

@MainActor
enum SettingsTransfer {
    /// Save the settings to a file the user picks.
    static func export() {
        let panel = NSSavePanel()
        panel.message = "Save your BrowBro settings, to import on another Mac."
        panel.nameFieldStringValue = SettingsSnapshot.fileName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsSnapshot.encode(SettingsSnapshot.current()).write(to: url, options: .atomic)
            syncLog.info("exported settings")
        } catch {
            alert("Couldn't save the settings", error.localizedDescription)
        }
    }

    /// Replace the settings with ones from a file, after confirming.
    static func importFromFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose a BrowBro settings file."
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let file = try SettingsSnapshot.decode(Data(contentsOf: url))
            let confirm = NSAlert()
            confirm.messageText = "Replace your settings?"
            confirm.informativeText = "Rules, rewrites, link cleanup, the picker and behavior settings will be replaced with the ones in “\(url.lastPathComponent)”\(describe(file)). Default browser, login and browser-folder access on this Mac stay as they are."
            confirm.addButton(withTitle: "Replace")
            confirm.addButton(withTitle: "Cancel")
            guard confirm.runModal() == .alertFirstButtonReturn else { return }
            SettingsSync.shared.applyingRemote { SettingsSnapshot.apply(file.settings) }
            syncLog.info("imported settings")
        } catch {
            alert("Couldn't import the settings", error.localizedDescription)
        }
    }

    /// ", saved on Craig's Mac on 7 Dec 2026 at 14:00", or "".
    static func describe(_ file: SettingsSnapshot.File) -> String {
        var parts = ""
        if let on = file.savedOn { parts += ", saved on \(on)" }
        if let at = file.savedAt {
            parts += (parts.isEmpty ? ", saved" : "") + " on \(at.formatted(date: .abbreviated, time: .shortened))"
        }
        return parts
    }

    static func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

// MARK: - Sync through a folder

/// Keeps `BrowBro Settings.json` in a folder the user chose (in iCloud Drive,
/// OneDrive, Google Drive, Dropbox…) in step with this Mac's settings. The
/// cloud app moves the file between Macs; BrowBro only reads and writes it.
///
/// - A local change is written about 2 s after it settles.
/// - The file is checked every 30 s, and when Settings opens.
/// - Each save gets a new `revision`. A file whose revision differs from the
///   one this Mac last wrote or applied was changed elsewhere, and is applied.
///   No clocks are compared, so a Mac with a wrong clock can't win or lose.
/// - If both sides changed, the edit on this Mac (the one just made) wins.
@MainActor
@Observable
final class SettingsSync {
    static let shared = SettingsSync()

    private static let folderKey = "settingsSyncFolder"
    private static let lastSyncedAtKey = "settingsSyncLastSyncedAt"
    private static let revisionKey = "settingsSyncRevision"

    /// The chosen folder, or nil when syncing is off. Not itself synced.
    private(set) var folder: URL?
    private(set) var lastSyncedAt: Date?
    private(set) var lastError: String?

    /// The settings as of the last sync, to tell whether this Mac changed them.
    private var lastFingerprint = Data()
    /// The file revision last written or applied here.
    private var lastRevision: String?
    private var applying = false
    private var pushTask: Task<Void, Never>?
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    private init() {
        let defaults = UserDefaults.standard
        folder = defaults.string(forKey: Self.folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
        lastSyncedAt = defaults.object(forKey: Self.lastSyncedAtKey) as? Date
        lastRevision = defaults.string(forKey: Self.revisionKey)
    }

    var fileURL: URL? { folder?.appendingPathComponent(SettingsSnapshot.fileName) }

    /// Begin watching, if a folder is set. Called at launch and after a change of folder.
    func start() {
        stop()
        guard folder != nil else { return }
        lastFingerprint = SettingsSnapshot.fingerprint(SettingsSnapshot.current())
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.localSettingsMayHaveChanged() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pull() }
        }
        pull()
        syncLog.info("syncing settings with a folder")
    }

    /// Choose a folder and start syncing. If it already holds settings (from
    /// another Mac), the user picks which side to keep.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.message = "Choose a folder that your cloud drive syncs, such as one in iCloud Drive, OneDrive or Google Drive. BrowBro keeps “\(SettingsSnapshot.fileName)” there."
        panel.prompt = "Sync Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        if FileManager.default.fileExists(atPath: cloud.path) { panel.directoryURL = cloud }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        // Nothing from the old folder may land while switching.
        stop()
        defer { start() }

        let file = chosen.appendingPathComponent(SettingsSnapshot.fileName)
        let existing: SettingsSnapshot.File?
        switch Self.state(of: file) {
        case .missing:
            existing = nil
        case .notDownloaded:
            SettingsTransfer.alert("The settings file isn't downloaded yet",
                                   "Your cloud drive is still fetching “\(file.lastPathComponent)”. Try again in a moment.")
            return
        case .present:
            do {
                existing = try SettingsSnapshot.decode(read(file))
            } catch {
                // Never overwrite a file we couldn't read: it may be another Mac's.
                SettingsTransfer.alert("Couldn't read the settings in this folder", error.localizedDescription)
                return
            }
        }

        guard let existing else {
            setFolder(chosen)
            push(force: true)
            return
        }
        let choice = NSAlert()
        choice.messageText = "This folder already has BrowBro settings"
        choice.informativeText = "Use the settings in the folder\(SettingsTransfer.describe(existing)), or replace them with this Mac's?"
        choice.addButton(withTitle: "Use the Folder's")
        choice.addButton(withTitle: "Use This Mac's")
        choice.addButton(withTitle: "Cancel")
        switch choice.runModal() {
        case .alertFirstButtonReturn:
            setFolder(chosen)
            apply(existing)
        case .alertSecondButtonReturn:
            setFolder(chosen)
            // Seen, so if the write fails, the next check retries ours
            // instead of applying the file that was just turned down.
            lastRevision = existing.revision
            push(force: true)
        default:
            return
        }
    }

    /// Stop syncing. The file stays in the folder.
    func stopSyncing() {
        stop()
        folder = nil
        lastError = nil
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
    }

    /// Run `change` (an import) without treating its writes as edits made
    /// here, then write the result to the folder so other Macs get it.
    func applyingRemote(_ change: () -> Void) {
        applying = true
        change()
        applying = false
        if folder != nil { push(force: true) }
    }

    /// Check the folder now (e.g. when Settings opens).
    func pull() {
        guard let fileURL, !applying else { return }
        switch Self.state(of: fileURL) {
        case .notDownloaded:
            return   // asked the cloud drive for it; look again next time
        case .missing:
            push(force: true)   // first Mac, or the file was deleted
            return
        case .present:
            break
        }
        do {
            let file = try SettingsSnapshot.decode(read(fileURL))
            lastError = nil
            let local = SettingsSnapshot.fingerprint(SettingsSnapshot.current())
            if SettingsSnapshot.fingerprint(file.settings) == local {
                // Already the same: just remember this revision.
                lastFingerprint = local
                remember(file.revision)
                return
            }
            let changedThere = file.revision == nil || file.revision != lastRevision
            let changedHere = local != lastFingerprint || pushTask != nil
            if changedThere && !changedHere {
                apply(file)
            } else {
                // Only this Mac changed, or both did and this edit is the
                // newer one: write ours.
                push(force: true)
            }
        } catch {
            lastError = "Couldn't read the settings file: \(error.localizedDescription)"
            syncLog.error("sync read failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Private

    private enum FileState { case missing, notDownloaded, present }

    /// iCloud Drive can evict the file, leaving ".<name>.icloud"; ask for it
    /// back, and never treat it as missing (that would overwrite the cloud copy).
    private static func state(of file: URL) -> FileState {
        if FileManager.default.fileExists(atPath: file.path) { return .present }
        let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
        guard FileManager.default.fileExists(atPath: placeholder.path) else { return .missing }
        try? FileManager.default.startDownloadingUbiquitousItem(at: file)
        return .notDownloaded
    }

    private func apply(_ file: SettingsSnapshot.File) {
        applying = true
        SettingsSnapshot.apply(file.settings)
        applying = false
        lastFingerprint = SettingsSnapshot.fingerprint(SettingsSnapshot.current())
        remember(file.revision)
        stampSynced()
        syncLog.info("applied settings from \(file.savedOn ?? "another Mac", privacy: .public)")
    }

    private func localSettingsMayHaveChanged() {
        guard folder != nil, !applying else { return }
        guard SettingsSnapshot.fingerprint(SettingsSnapshot.current()) != lastFingerprint else { return }
        pushTask?.cancel()
        pushTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self.push(force: false)
        }
    }

    private func push(force: Bool) {
        pushTask?.cancel()
        pushTask = nil
        guard let fileURL else { return }
        let settings = SettingsSnapshot.current()
        let print = SettingsSnapshot.fingerprint(settings)
        guard force || print != lastFingerprint else { return }
        let revision = UUID().uuidString
        do {
            try write(SettingsSnapshot.encode(settings, revision: revision), to: fileURL)
            lastFingerprint = print
            remember(revision)
            stampSynced()
            lastError = nil
            syncLog.info("wrote settings to the sync folder")
        } catch {
            lastError = "Couldn't write the settings file: \(error.localizedDescription)"
            syncLog.error("sync write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func remember(_ revision: String?) {
        lastRevision = revision
        UserDefaults.standard.set(revision, forKey: Self.revisionKey)
    }

    private func stampSynced() {
        lastSyncedAt = Date()
        UserDefaults.standard.set(lastSyncedAt, forKey: Self.lastSyncedAtKey)
    }

    private func setFolder(_ url: URL) {
        folder = url
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        pushTask?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Coordinated read, so a cloud placeholder is downloaded first.
    private func read(_ url: URL) throws -> Data {
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// Coordinated, atomic write, so the cloud app never uploads half a file.
    private func write(_ data: Data, to url: URL) throws {
        var result: Result<Void, Error> = .success(())
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { url in
            result = Result { try data.write(to: url, options: .atomic) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }
}
