import Foundation

/// Follows a short link (bit.ly, t.co, …) to where it really goes, so rules
/// can match the destination instead of the shortener.
///
/// Opt-in (Settings → Link cleanup), because it contacts the shortener before
/// the link opens. Only hosts on `domains` are contacted, at most 3 redirects
/// are followed, and the whole lookup is capped at `timeout`. On any failure
/// the furthest link reached is used, or the original.
enum ShortLinkResolver {
    /// Based on Finicky's list (github.com/johnste/finicky, MIT licence),
    /// minus Outlook Safe Links and Barracuda, which `RedirectUnwrapper`
    /// unwraps without a network request, plus a few common additions.
    static let domains: [String] = [
        "aka.ms", "bit.ly", "buff.ly", "d.to", "dub.sh", "goo.gl", "is.gd",
        "msteams.link", "ow.ly", "shorturl.at", "spoti.fi", "t.co", "tiny.cc",
        "tinyurl.com", "urlshortener.teams.microsoft.com", "wu8.in",
        "lnkd.in", "t.ly", "rebrand.ly", "bl.ink", "cutt.ly", "rb.gy", "s.id",
        "youtu.be", "amzn.to", "a.co", "fb.me", "trib.al",
    ]

    static let timeout: TimeInterval = 1.5
    static let maxRedirects = 3

    static func isShortLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// The destination of `url`, or `url` itself when it isn't a short link
    /// or can't be resolved in time.
    static func resolve(_ url: URL) async -> URL {
        guard isShortLink(url) else { return url }
        let tracker = RedirectTracker(maxRedirects: maxRedirects)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: tracker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await session.data(for: request)
            // A stopped redirect comes back as the 3xx itself; its target is
            // the tracker's last hop, not this response's URL.
            let stopped = (response as? HTTPURLResponse).map { (300..<400).contains($0.statusCode) } ?? false
            if !stopped, let final = response.url, final != url, isWeb(final) { return final }
        } catch {
            // Timed out or stopped after maxRedirects: use the furthest hop.
        }
        return tracker.lastURL.flatMap { isWeb($0) ? $0 : nil } ?? url
    }

    private static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}

/// Records each redirect and stops following after `maxRedirects`, or as soon
/// as a redirect leaves the shortener list (the destination needn't be fetched).
private final class RedirectTracker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let maxRedirects: Int
    private let lock = NSLock()
    private var count = 0
    private var _lastURL: URL?

    init(maxRedirects: Int) { self.maxRedirects = maxRedirects }

    var lastURL: URL? { lock.withLock { _lastURL } }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let next = request.url
        let keepGoing: Bool = lock.withLock {
            count += 1
            if let next { _lastURL = next }   // keep the last good hop
            return count < maxRedirects && next.map(ShortLinkResolver.isShortLink) == true
        }
        completionHandler(keepGoing ? request : nil)
    }
}
