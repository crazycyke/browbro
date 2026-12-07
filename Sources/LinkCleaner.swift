import Foundation

/// Removes tracking parameters (`utm_*`, `fbclid`, `gclid`, …) from links
/// before they are recorded, matched against rules, shown or opened.
///
/// Only query parameters are removed. Everything else (path, fragment, the
/// remaining parameters and their encoding) is left exactly as it was.
enum LinkCleaner {
    /// Removed whatever their value. Matched case-insensitively.
    static let parameters: Set<String> = [
        // Ad click ids
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid",
        "twclid", "ttclid", "li_fat_id", "igshid", "igsh",
        // Email and marketing platforms
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "vero_conv",
        "oly_anon_id", "oly_enc_id", "wickedid", "_kx",
        // Share and referral tags
        "si", "ref_src", "ref_url",
    ]

    /// Any parameter starting with one of these is removed.
    static let prefixes = ["utm_"]

    /// `url` without tracking parameters, and the names of the ones removed
    /// (empty, with `url` unchanged, when there were none). Only http and
    /// https links are touched.
    static func clean(_ url: URL) -> (url: URL, removed: [String]) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems, !items.isEmpty
        else { return (url, []) }

        var removed: [String] = []
        let kept = items.filter { item in
            let name = (item.name.removingPercentEncoding ?? item.name).lowercased()
            guard isTracking(name) else { return true }
            removed.append(item.name)
            return false
        }
        guard !removed.isEmpty else { return (url, []) }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return (components.url ?? url, removed)
    }

    static func isTracking(_ lowercasedName: String) -> Bool {
        parameters.contains(lowercasedName) || prefixes.contains { lowercasedName.hasPrefix($0) }
    }
}
