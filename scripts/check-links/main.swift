// Self-check for Sources/URLRule.swift and Sources/LinkCleaner.swift.
// Run: scripts/check-links.sh
import Foundation

var failures = 0
func check<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    if got == want { print("ok   \(name)") } else { print("FAIL \(name): got \(got), want \(want)"); failures += 1 }
}
let u = { (s: String) in URL(string: s)! }

// URLRule: site patterns (unchanged behaviour)
let meet = URLRule(pattern: "meet.google.com", targetID: "t")
check("site rule matches its host", meet.matches(u("https://meet.google.com/abc")), true)
check("site rule ignores other hosts", meet.matches(u("https://example.com/")), false)
check("site rule matches from any app", meet.matches(u("https://meet.google.com/"), sourceBundleID: "com.tinyspeck.slackmacgap"), true)
check("empty rule never matches", URLRule(pattern: " ", targetID: "t").matches(u("https://example.com")), false)

// URLRule: source apps
let slack = "com.tinyspeck.slackmacgap"
let fromSlack = URLRule(pattern: "", targetID: "t", sourceBundleID: slack, sourceName: "Slack")
check("app rule matches any site from that app", fromSlack.matches(u("https://example.com/x"), sourceBundleID: slack), true)
check("app rule ignores other apps", fromSlack.matches(u("https://example.com/x"), sourceBundleID: "com.apple.mail"), false)
check("app rule ignores an unknown sender", fromSlack.matches(u("https://example.com/x"), sourceBundleID: nil), false)
check("app id compares case-insensitively", fromSlack.matches(u("https://a.com"), sourceBundleID: "com.TinySpeck.SlackMacGap"), true)
let both = URLRule(pattern: "github.com", targetID: "t", sourceBundleID: slack)
check("app + site needs both (match)", both.matches(u("https://github.com/org"), sourceBundleID: slack), true)
check("app + site needs both (wrong site)", both.matches(u("https://gitlab.com/org"), sourceBundleID: slack), false)
check("app + site needs both (wrong app)", both.matches(u("https://github.com/org"), sourceBundleID: "com.apple.mail"), false)
var off = fromSlack; off.enabled = false
check("disabled app rule never matches", off.matches(u("https://a.com"), sourceBundleID: slack), false)

// Old saved rules (no source fields) still decode
let old = #"[{"id":"2D90C605-E54E-49CF-99C2-0EC1E52287A4","pattern":"meet.jit.si","targetID":"chrome:Default","enabled":true}]"#
let decoded = try! JSONDecoder().decode([URLRule].self, from: Data(old.utf8))
check("old rule decodes with no source", decoded.first?.sourceBundleID, nil)
check("old rule still matches", decoded.first?.matches(u("https://meet.jit.si/room")), true)

// LinkCleaner
func cleaned(_ s: String) -> String { LinkCleaner.clean(u(s)).url.absoluteString }
check("removes utm_ and fbclid, keeps the rest",
      cleaned("https://example.com/page?utm_source=news&id=42&fbclid=abc"), "https://example.com/page?id=42")
check("drops the ? when nothing is left", cleaned("https://example.com/p?utm_medium=email&gclid=1"), "https://example.com/p")
check("keeps the fragment", cleaned("https://example.com/p?utm_source=x#section"), "https://example.com/p#section")
check("leaves a clean link alone", cleaned("https://example.com/p?q=a%20b&page=2"), "https://example.com/p?q=a%20b&page=2")
check("keeps other parameters' encoding", cleaned("https://example.com/s?q=a%2Bb%26c&utm_campaign=z"), "https://example.com/s?q=a%2Bb%26c")
check("matches names case-insensitively", cleaned("https://example.com/?UTM_Source=x&FBCLID=y&a=1"), "https://example.com/?a=1")
check("reports what it removed", LinkCleaner.clean(u("https://a.com/?utm_source=x&si=1&k=v")).removed, ["utm_source", "si"])
check("ignores non-web links", cleaned("file:///tmp/a.html?utm_source=x"), "file:///tmp/a.html?utm_source=x")
check("keeps a parameter that only looks similar", cleaned("https://a.com/?utmost=1&sid=2"), "https://a.com/?utmost=1&sid=2")

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
