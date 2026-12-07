import Foundation

/// One tracking parameter to remove: an exact name ("fbclid") or a prefix
/// ending in "*" ("utm_*"), on every site or only on the sites listed.
struct TrackingParameter: Codable, Hashable, Identifiable {
    var id = UUID()
    /// "fbclid", or "utm_*" for every parameter starting with "utm_".
    var name: String
    /// Sites it applies to, separated by commas or spaces ("youtube.com, youtu.be").
    /// Subdomains count. Empty: every site.
    var sites: String = ""
    var enabled = true

    /// Lowercased, without the trailing "*" and stray "?" / "&".
    var key: String {
        var k = name.trimmingCharacters(in: .whitespaces).lowercased()
        while let first = k.first, first == "?" || first == "&" { k.removeFirst() }
        if k.hasSuffix("*") { k.removeLast() }
        return k
    }

    var isPrefix: Bool { name.trimmingCharacters(in: .whitespaces).hasSuffix("*") }

    var siteList: [String] {
        sites.lowercased()
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { s in
                var site = String(s)
                if site.hasPrefix("www.") { site.removeFirst(4) }
                return site
            }
            .filter { !$0.isEmpty }
    }

    /// Whether this entry removes the parameter `lowercasedName` from a link to `host`.
    func removes(_ lowercasedName: String, host: String) -> Bool {
        let key = key
        guard enabled, !key.isEmpty else { return false }
        guard isPrefix ? lowercasedName.hasPrefix(key) : lowercasedName == key else { return false }
        let sites = siteList
        guard !sites.isEmpty else { return true }
        let host = host.lowercased()
        return sites.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Which tracking parameters to remove: the built-in list (minus any the user
/// turned off) plus the user's own.
struct TrackingConfig: Equatable {
    /// Built-in entries switched off, by their built-in `name`.
    var disabledBuiltIns: Set<String> = []
    var custom: [TrackingParameter] = []
    /// Built-in entries the user changed (name and sites), by built-in `name`.
    var editedBuiltIns: [String: TrackingParameter] = [:]
    /// Built-in entries the user removed from the list, by built-in `name`.
    var removedBuiltIns: Set<String> = []

    static let standard = TrackingConfig()

    /// A built-in entry as the user has it: their edit, else the original.
    /// Keeps the built-in's id, and its on/off state from `disabledBuiltIns`.
    func effective(_ builtIn: TrackingParameter) -> TrackingParameter {
        var entry = builtIn
        if let edited = editedBuiltIns[builtIn.name] {
            entry.name = edited.name
            entry.sites = edited.sites
        }
        entry.enabled = !disabledBuiltIns.contains(builtIn.name)
        return entry
    }

    /// The built-in list as shown: edits applied, removed ones left out.
    var builtIns: [TrackingParameter] {
        LinkCleaner.builtIn.filter { !removedBuiltIns.contains($0.name) }.map(effective)
    }

    /// Every entry in use, the user's own first.
    var active: [TrackingParameter] {
        custom.filter(\.enabled) + builtIns.filter(\.enabled)
    }
}

/// Removes tracking parameters (`utm_*`, `fbclid`, `gclid`, …) from links
/// before they are recorded, matched against rules, shown or opened.
///
/// Only query parameters are removed. Everything else (path, fragment, the
/// remaining parameters and their encoding) is left exactly as it was.
enum LinkCleaner {
    /// The built-in list. Names match case-insensitively; "*" marks a prefix.
    static let builtIn: [TrackingParameter] = {
        let everywhere = [
            // Campaign tags
            "utm_*",
            // Ad click ids
            "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid",
            "twclid", "ttclid", "li_fat_id", "igshid", "igsh", "srsltid",
            // Analytics linkers
            "_gl",
            // Email and marketing platforms
            "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "vero_conv",
            "oly_anon_id", "oly_enc_id", "wickedid", "_kx",
            // Share and referral tags
            "ref_src", "ref_url",
        ].map { TrackingParameter(id: stableID($0), name: $0) }
        // "si" is a share tag on these sites; elsewhere it can be a real setting.
        let scoped = [TrackingParameter(id: stableID("si"), name: "si",
                                        sites: "youtube.com, youtu.be, spotify.com")]
        return everywhere + scoped
    }()

    /// Built-ins keep the same id from launch to launch (for SwiftUI lists).
    private static func stableID(_ name: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (i, b) in name.utf8.enumerated() { bytes[i % 16] &+= b &* UInt8(truncatingIfNeeded: i + 1) }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// `url` without tracking parameters, the names of the ones removed and,
    /// for each, the entry that removed it ("utm_*"). `url` is unchanged and
    /// the lists empty when there were none. Only http and https links are touched.
    static func clean(_ url: URL, config: TrackingConfig = .standard)
        -> (url: URL, removed: [String], by: [String]) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.percentEncodedQueryItems, !items.isEmpty
        else { return (url, [], []) }

        let active = config.active
        var removed: [String] = [], by: [String] = []
        let kept = items.filter { item in
            let name = (item.name.removingPercentEncoding ?? item.name).lowercased()
            guard let entry = active.first(where: { $0.removes(name, host: host) }) else { return true }
            removed.append(item.name)
            by.append(entry.name)
            return false
        }
        guard !removed.isEmpty else { return (url, [], []) }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return (components.url ?? url, removed, by)
    }
}
