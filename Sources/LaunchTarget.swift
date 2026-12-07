import AppKit

/// A single pickable destination: a browser app, a specific Chrome profile,
/// or a Private Window variant of either.
struct LaunchTarget: Identifiable, Hashable {
    enum Kind: Hashable {
        case browser
        case chromeProfile(directory: String)
    }

    let id: String
    let name: String
    let subtitle: String?     // email for Chrome profiles, nil for plain browsers
    let appURL: URL           // browser app bundle to launch
    let bundleID: String
    let kind: Kind
    let colorARGB: Int?       // Chrome profile highlight color, else nil
    var privateFlag: String? = nil  // launch argument for a Private Window variant, else nil
    var pictureURL: URL? = nil      // Chrome profile's account picture, if saved

    var isPrivate: Bool { privateFlag != nil }
}

extension LaunchTarget {
    /// The name for a menu that shows names only. When another target has the
    /// same name, the browser app name follows: "Work (Brave Browser)". When the
    /// other target is in the same browser, the profile folder follows too:
    /// "Work (Google Chrome, Profile 2)".
    func menuName(among targets: [LaunchTarget]) -> String {
        let twins = targets.filter { $0.id != id && $0.name == name }
        guard !twins.isEmpty else { return name }
        var detail = appURL.deletingPathExtension().lastPathComponent
        if case .chromeProfile(let directory) = kind, twins.contains(where: { $0.appURL == appURL }) {
            detail += ", \(directory)"
        }
        return "\(name) (\(detail))"
    }
}

extension LaunchTarget {
    /// A target for any installed app, from an `app:<bundle id>` id — how a
    /// rule opens links in an app that isn't a discovered browser (Zoom,
    /// Spotify, Figma, …). Nil when the id isn't an app id or the app isn't
    /// installed.
    @MainActor
    static func installedApp(forTargetID id: String) -> LaunchTarget? {
        guard id.hasPrefix("app:") else { return nil }
        let bundleID = String(id.dropFirst(4))
        guard !bundleID.isEmpty,
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        return LaunchTarget(id: id, name: appDisplayName(appURL), subtitle: nil, appURL: appURL,
                            bundleID: bundleID, kind: .browser, colorARGB: nil)
    }

    /// "Zoom" for `/Applications/zoom.us.app`'s display name, without ".app".
    static func appDisplayName(_ appURL: URL) -> String {
        let name = FileManager.default.displayName(atPath: appURL.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

extension LaunchTarget {
    /// The private-window version of this target, when its browser has one
    /// and it isn't private already.
    func privateVariant() -> LaunchTarget? {
        guard !isPrivate, let capability = PrivateWindow.capability(for: bundleID) else { return nil }
        return LaunchTarget(id: "private:\(id)", name: "\(name) \(capability.dialect)",
                            subtitle: subtitle, appURL: appURL, bundleID: bundleID,
                            kind: kind, colorARGB: colorARGB,
                            privateFlag: capability.flag, pictureURL: pictureURL)
    }

    /// The target `query` names in `targets`: an exact id first ("chrome:Profile 1"),
    /// then a name ("Work"), then a name with its browser ("Work (Google Chrome)").
    /// Case is ignored.
    static func find(_ query: String, in targets: [LaunchTarget]) -> LaunchTarget? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        return targets.first { $0.id.lowercased() == q }
            ?? targets.first { $0.name.lowercased() == q }
            ?? targets.first { $0.menuName(among: targets).lowercased() == q }
    }
}
