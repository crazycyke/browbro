import Foundation

/// Swap one site for another before a link opens, e.g. `x.com` → `xcancel.com`.
/// The path, query and fragment are kept.
struct RewriteRule: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    /// Host to replace. Subdomains match too, and `www.` is ignored, so
    /// `x.com` also catches `www.x.com` and `mobile.x.com`.
    var fromHost: String
    /// The host to use instead.
    var toHost: String
    var enabled: Bool

    init(id: UUID = UUID(), fromHost: String, toHost: String, enabled: Bool = true) {
        self.id = id
        self.fromHost = fromHost
        self.toHost = toHost
        self.enabled = enabled
    }

    /// `url` with its host replaced, or nil when the rule doesn't apply.
    func apply(to url: URL) -> URL? {
        guard enabled else { return nil }
        let from = Self.normalizedHost(fromHost)
        let to = Self.normalizedHost(toHost, keepWWW: true)
        guard !from.isEmpty, !to.isEmpty, from.contains("."),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else { return nil }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        guard bare == from || bare.hasSuffix("." + from) else { return nil }
        guard host != to else { return nil }
        components.host = to
        return components.url
    }

    /// The host part of whatever was typed: scheme, path and `www.` removed.
    static func normalizedHost(_ raw: String, keepWWW: Bool = false) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<slash])
        }
        if s.hasPrefix("*.") { s.removeFirst(2) }
        if !keepWWW, s.hasPrefix("www.") { s.removeFirst(4) }
        return s
    }
}

/// The local steps every incoming link goes through before routing, in order:
/// unwrap redirect links, apply rewrite rules, upgrade to HTTPS, and remove
/// tracking parameters. Short-link expansion (`ShortLinkResolver`) needs the
/// network, so the caller runs it separately and then runs these steps again.
enum LinkPipeline {
    struct Options {
        var unwrapRedirects = true
        var rewrites: [RewriteRule] = []
        var upgradeToHTTPS = false
        var cleanTracking = true
        var tracking: TrackingConfig = .standard
    }

    struct Result {
        var url: URL
        /// What changed, in order, for the log and the "Test a link" field.
        var steps: [String] = []
    }

    static func transform(_ url: URL, options: Options) -> Result {
        var result = Result(url: url)
        if options.unwrapRedirects {
            // Wrappers can be nested (a SafeLink around a Google redirect).
            for _ in 0..<3 {
                guard let inner = RedirectUnwrapper.unwrap(result.url) else { break }
                result.steps.append("Unwrapped \(result.url.host ?? "redirect") link")
                result.url = inner
            }
        }
        if let rule = options.rewrites.first(where: { $0.apply(to: result.url) != nil }),
           let rewritten = rule.apply(to: result.url) {
            result.steps.append("Rewrote \(result.url.host ?? "") → \(rewritten.host ?? "")")
            result.url = rewritten
        }
        if options.upgradeToHTTPS, let upgraded = upgradedToHTTPS(result.url) {
            result.steps.append("Switched to HTTPS")
            result.url = upgraded
        }
        if options.cleanTracking {
            let cleaned = LinkCleaner.clean(result.url, config: options.tracking)
            if !cleaned.removed.isEmpty {
                // "utm_source (utm_*), fbclid": the entry, when it isn't the name itself.
                let named = zip(cleaned.removed, cleaned.by).map { name, entry in
                    name.lowercased() == entry.lowercased() ? name : "\(name) (\(entry))"
                }
                result.steps.append("Removed \(named.joined(separator: ", "))")
                result.url = cleaned.url
            }
        }
        return result
    }

    /// `http://` → `https://`, except for local hosts, IP addresses and links
    /// with an explicit port, which usually only speak plain HTTP.
    static func upgradedToHTTPS(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http",
              url.port == nil,
              let host = url.host?.lowercased(), host.contains("."),
              !host.hasSuffix(".local"), !host.hasSuffix(".localhost"), !host.hasSuffix(".test"),
              host.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789.").inverted) != nil,
              !host.contains(":"),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = "https"
        return components.url
    }
}

/// Recognises well-known redirect wrappers and returns the link inside.
/// Purely local: nothing is fetched.
enum RedirectUnwrapper {
    static func unwrap(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = url.path.lowercased()
        func param(_ names: String...) -> URL? {
            for name in names {
                if let value = components.queryItems?.first(where: { $0.name.lowercased() == name })?.value,
                   let inner = URL(string: value), isWeb(inner) {
                    return inner
                }
            }
            return nil
        }

        // Google search results and Gmail: google.<tld>/url?q=…
        if isGoogleHost(host), path == "/url" {
            return param("q", "url")
        }
        // Outlook / Microsoft Defender Safe Links
        if host.hasSuffix(".safelinks.protection.outlook.com") || host == "safelinks.protection.outlook.com" {
            return param("url")
        }
        // Facebook, Messenger and Instagram link shims
        if ["l.facebook.com", "lm.facebook.com", "l.messenger.com", "l.instagram.com"].contains(host) {
            return param("u")
        }
        // YouTube descriptions
        if (host == "www.youtube.com" || host == "youtube.com"), path == "/redirect" {
            return param("q")
        }
        // Slack, Tumblr, Steam, Barracuda Link Protection
        if host == "slack-redir.net", path == "/link" { return param("url") }
        if host == "t.umblr.com", path == "/redirect" { return param("z") }
        if host == "steamcommunity.com", path == "/linkfilter/" || path == "/linkfilter" { return param("url", "u") }
        if host == "linkprotect.cudasvc.com", path == "/url" { return param("a") }
        // Proofpoint URL Defense v3: https://urldefense.com/v3/__<url>__;…
        if host == "urldefense.com", url.absoluteString.contains("/v3/__") {
            let s = url.absoluteString
            guard let start = s.range(of: "/v3/__")?.upperBound,
                  let end = s.range(of: "__;", range: start..<s.endIndex)?.lowerBound,
                  let inner = URL(string: String(s[start..<end])), isWeb(inner) else { return nil }
            return inner
        }
        return nil
    }

    private static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host != nil
    }

    /// `google.com`, `www.google.co.uk`, `google.com.au`: Google's own
    /// domains only, not a lookalike such as `google.com.evil.example`.
    static func isGoogleHost(_ host: String) -> Bool {
        var labels = host.split(separator: ".")
        if labels.first == "www" { labels.removeFirst() }
        guard labels.first == "google" else { return false }
        let suffix = labels.dropFirst()
        return (1...2).contains(suffix.count)
            && suffix.allSatisfy { (2...3).contains($0.count) && $0.allSatisfy(\.isLetter) }
    }
}
