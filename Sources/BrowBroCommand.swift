import Foundation

/// A `browbro://` link: how Shortcuts, scripts, the browser extension and the
/// bookmarklet ask BrowBro to open a link.
///
///     browbro://open?url=<link>                    route it like a clicked link
///     browbro://open?url=<link>&in=Work            open it in that browser or profile
///     browbro://open?url=<link>&in=Work&background=1&private=1
///     browbro://pick?url=<link>                    always show the picker
///
/// `in` matches a target's name ("Work", "Google Chrome") or its id
/// ("chrome:Profile 1", "app:com.apple.Safari"), ignoring case. `url` must be
/// an http or https link (percent-encoded); anything else is refused.
struct BrowBroCommand: Equatable {
    enum Action: String { case open, pick }

    let action: Action
    let link: URL
    var target: String? = nil
    var background = false
    var privateWindow = false

    static let scheme = "browbro"

    static func parse(_ url: URL) -> BrowBroCommand? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        // browbro://open?… (host) or browbro:open?… (path).
        let verb = (components.host ?? components.path).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let action = Action(rawValue: verb) else { return nil }

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] where values[item.name.lowercased()] == nil {
            values[item.name.lowercased()] = item.value ?? ""
        }
        guard let raw = values["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let link = URL(string: raw),
              let linkScheme = link.scheme?.lowercased(), linkScheme == "http" || linkScheme == "https",
              let host = link.host, !host.isEmpty
        else { return nil }

        func flag(_ name: String) -> Bool {
            guard let v = values[name]?.lowercased() else { return false }
            return ["1", "true", "yes", ""].contains(v)
        }
        let target = values["in"]?.trimmingCharacters(in: .whitespaces)
        return BrowBroCommand(action: action, link: link,
                              target: (target?.isEmpty ?? true) ? nil : target,
                              background: flag("background"), privateWindow: flag("private"))
    }
}
