import Foundation

/// Finds the web link in text the user handed over on purpose: the clipboard
/// (the "open copied link" shortcut) or a selection (the Services menu).
enum LinkFinder {
    /// The first http(s) link in `text`, or nil. A bare "example.com/page"
    /// counts (as http, which "Open http:// links as https://" can upgrade).
    /// Other schemes (mailto:, file:, javascript:) never count.
    static func firstLink(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A selection the size of a document isn't "a link"; don't scan it.
        guard !trimmed.isEmpty, trimmed.utf16.count <= 20_000 else { return nil }
        if let url = webURL(trimmed) { return url }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for match in detector.matches(in: trimmed, options: [], range: range) {
            if let url = match.url, let web = webURL(url.absoluteString) { return web }
        }
        return nil
    }

    private static func webURL(_ string: String) -> URL? {
        guard !string.contains(where: \.isWhitespace),
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }
}
