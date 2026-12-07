#if !SPARKLE && !APPSTORE
import AppKit
import Observation
import os

private let releaseLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "updates")

/// Tells the user when a newer release is on GitHub, for builds without
/// Sparkle (this fork's ad-hoc signed releases and local builds).
///
/// Sparkle would install updates in place, but it needs a Developer ID
/// signature and a signed appcast. This only asks GitHub for the latest
/// release and, if it's newer, shows a dot on the menu-bar icon, an "Update
/// available" row in the menu and a note in Settings, each linking to the
/// release page. Nothing is downloaded or installed.
///
/// Checks a few seconds after launch and then once a day, unless turned off in
/// Settings → General. The request goes to api.github.com only and carries no
/// settings or links.
@MainActor
@Observable
final class ReleaseCheck {
    static let shared = ReleaseCheck()

    struct Release: Equatable {
        let version: String
        let url: URL
    }

    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/crazycyke/browbro/releases/latest")!
    private static let automaticKey = "checkForReleases"
    private static let lastCheckedKey = "releaseCheckLastChecked"

    /// A release newer than this build, or nil.
    private(set) var available: Release?
    private(set) var checking = false
    private(set) var lastChecked: Date?
    private(set) var lastError: String?

    /// Check at launch and daily. On by default.
    var automatic: Bool {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Self.automaticKey)
            automatic ? schedule() : timer?.invalidate()
        }
    }

    @ObservationIgnored private var timer: Timer?

    private init() {
        automatic = UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true
        lastChecked = UserDefaults.standard.object(forKey: Self.lastCheckedKey) as? Date
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Call once at launch.
    func start() {
        guard automatic else { return }
        Task {
            try? await Task.sleep(for: .seconds(5))   // let launch settle
            await check()
        }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { _ in
            Task { @MainActor in await ReleaseCheck.shared.check() }
        }
    }

    /// Ask GitHub for the latest release.
    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        var request = URLRequest(url: Self.latestReleaseAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BrowBro/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let latest = try Self.parse(data)
            lastError = nil
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: Self.lastCheckedKey)
            available = Self.isNewer(latest.version, than: Self.currentVersion) ? latest : nil
            releaseLog.info("latest release \(latest.version, privacy: .public); this is \(Self.currentVersion, privacy: .public)")
        } catch {
            lastError = "Couldn't reach GitHub."
            releaseLog.error("release check failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Open the release page in the browser.
    func openRelease() {
        guard let available else { return }
        SettingsWindowController.shared.captureOrderSnapshot()
        NSWorkspace.shared.open(available.url)
    }

    // MARK: Parsing (nonisolated, for the self-check)

    enum ParseError: Error { case unexpected }

    /// `tag_name` ("v0.3.1") and `html_url` from GitHub's release JSON. The
    /// page must be on github.com, so a bad response can't send the user elsewhere.
    nonisolated static func parse(_ data: Data) throws -> Release {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)),
              page.scheme == "https", page.host == "github.com"
        else { throw ParseError.unexpected }
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        return Release(version: version, url: page)
    }

    /// Numeric comparison, part by part: 0.10.0 > 0.9.2, 1.0 == 1.0.0.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
#endif
