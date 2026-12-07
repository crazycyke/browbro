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
check("reports what it removed", LinkCleaner.clean(u("https://a.com/?utm_source=x&fbclid=1&k=v")).removed, ["utm_source", "fbclid"])
check("reports the entry that removed it", LinkCleaner.clean(u("https://a.com/?utm_source=x&fbclid=1")).by, ["utm_*", "fbclid"])
check("si is removed on YouTube", cleaned("https://www.youtube.com/watch?v=abc&si=xyz"), "https://www.youtube.com/watch?v=abc")
check("si is removed on youtu.be", cleaned("https://youtu.be/abc?si=xyz"), "https://youtu.be/abc")
check("si is kept on other sites", cleaned("https://example.com/?si=1&k=v"), "https://example.com/?si=1&k=v")
check("new built-ins: srsltid and _gl", cleaned("https://shop.example/p?srsltid=a&_gl=b&id=1"), "https://shop.example/p?id=1")

// Tracking: the user's own entries and switched-off built-ins
func cleaned(_ s: String, _ config: TrackingConfig) -> String { LinkCleaner.clean(u(s), config: config).url.absoluteString }
let custom = TrackingConfig(custom: [TrackingParameter(name: "trk"), TrackingParameter(name: "HS_*"),
                                     TrackingParameter(name: "ref", sites: "news.example, blog.example")])
check("custom exact name", cleaned("https://a.com/?trk=1&k=v", custom), "https://a.com/?k=v")
check("custom prefix, any case", cleaned("https://a.com/?hs_ctx=1&Hs_Id=2&k=v", custom), "https://a.com/?k=v")
check("custom site entry applies on that site", cleaned("https://news.example/x?ref=home", custom), "https://news.example/x")
check("custom site entry applies on a subdomain", cleaned("https://m.blog.example/x?ref=home", custom), "https://m.blog.example/x")
check("custom site entry is kept elsewhere", cleaned("https://other.example/x?ref=home", custom), "https://other.example/x?ref=home")
check("a lookalike host doesn't count as the site", cleaned("https://evilnews.example/x?ref=1", custom), "https://evilnews.example/x?ref=1")
check("switched-off custom entry is kept", cleaned("https://a.com/?trk=1", TrackingConfig(custom: [TrackingParameter(name: "trk", enabled: false)])), "https://a.com/?trk=1")
check("switched-off built-in is kept", cleaned("https://a.com/?fbclid=1&utm_source=x", TrackingConfig(disabledBuiltIns: ["fbclid"])), "https://a.com/?fbclid=1")
check("an empty custom entry removes nothing", cleaned("https://a.com/?k=v", TrackingConfig(custom: [TrackingParameter(name: " * ")])), "https://a.com/?k=v")
let edited = TrackingConfig(editedBuiltIns: ["fbclid": TrackingParameter(name: "fbclid", sites: "facebook.com")])
check("an edited built-in uses its new sites", cleaned("https://a.com/?fbclid=1", edited), "https://a.com/?fbclid=1")
check("an edited built-in still applies on its sites", cleaned("https://m.facebook.com/?fbclid=1", edited), "https://m.facebook.com/")
check("a renamed built-in removes the new name", cleaned("https://a.com/?trk2=1&gclid=2", TrackingConfig(editedBuiltIns: ["gclid": TrackingParameter(name: "trk2")])), "https://a.com/?gclid=2")
check("a removed built-in is kept", cleaned("https://a.com/?msclkid=1", TrackingConfig(removedBuiltIns: ["msclkid"])), "https://a.com/?msclkid=1")
check("an edited built-in that's switched off is kept", cleaned("https://m.facebook.com/?fbclid=1", TrackingConfig(disabledBuiltIns: ["fbclid"], editedBuiltIns: edited.editedBuiltIns)), "https://m.facebook.com/?fbclid=1")
check("custom entries survive JSON", (try? JSONDecoder().decode([TrackingParameter].self, from: JSONEncoder().encode(custom.custom)))?.map(\.name), ["trk", "HS_*", "ref"])
check("ignores non-web links", cleaned("file:///tmp/a.html?utm_source=x"), "file:///tmp/a.html?utm_source=x")
check("keeps a parameter that only looks similar", cleaned("https://a.com/?utmost=1&sid=2"), "https://a.com/?utmost=1&sid=2")

// Redirect unwrapping
func pipe(_ s: String, _ o: LinkPipeline.Options = .init()) -> String { LinkPipeline.transform(u(s), options: o).url.absoluteString }
check("unwraps Google /url", pipe("https://www.google.com/url?q=https://example.com/a?x%3D1&sa=D"), "https://example.com/a?x=1")
check("unwraps Outlook Safe Links", pipe("https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com%2Fdoc&data=abc"), "https://example.com/doc")
check("unwraps Facebook l.php", pipe("https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2F&h=AT0"), "https://example.com/")
check("unwraps Proofpoint v3", pipe("https://urldefense.com/v3/__https://example.com/p__;!!abc$"), "https://example.com/p")
check("unwraps google.co.uk /url", pipe("https://www.google.co.uk/url?q=https://example.com/b"), "https://example.com/b")
check("leaves a lookalike google domain alone", pipe("https://google.com.evil.example/url?q=https://example.com/c"), "https://google.com.evil.example/url?q=https://example.com/c")
check("unwraps nested wrappers", pipe("https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fwww.google.com%2Furl%3Fq%3Dhttps%3A%2F%2Fexample.com%2Fz"), "https://example.com/z")
check("ignores a wrapper with a non-web target", pipe("https://www.google.com/url?q=javascript:alert(1)"), "https://www.google.com/url?q=javascript:alert(1)")
var noUnwrap = LinkPipeline.Options(); noUnwrap.unwrapRedirects = false
check("unwrap can be switched off", pipe("https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2F", noUnwrap), "https://l.facebook.com/l.php?u=https%3A%2F%2Fexample.com%2F")
check("unwrapped link is cleaned too", pipe("https://www.google.com/url?q=https://example.com/?utm_source=g%26id%3D7"), "https://example.com/?id=7")

// Rewrites
var rw = LinkPipeline.Options(); rw.rewrites = [RewriteRule(fromHost: "x.com", toHost: "xcancel.com")]
check("rewrites the host, keeps the rest", pipe("https://x.com/user/status/1?s=20#top", rw), "https://xcancel.com/user/status/1?s=20#top")
check("rewrite catches www. and subdomains", pipe("https://mobile.x.com/a", rw), "https://xcancel.com/a")
check("rewrite leaves other sites alone", pipe("https://example.com/a", rw), "https://example.com/a")
check("rewrite doesn't catch look-alike hosts", pipe("https://notx.com/a", rw), "https://notx.com/a")
var rwPasted = LinkPipeline.Options(); rwPasted.rewrites = [RewriteRule(fromHost: "https://www.reddit.com/", toHost: "old.reddit.com")]
check("rewrite accepts a pasted URL as the host", pipe("https://www.reddit.com/r/mac", rwPasted), "https://old.reddit.com/r/mac")
var rwOff = rw; rwOff.rewrites[0].enabled = false
check("disabled rewrite does nothing", pipe("https://x.com/a", rwOff), "https://x.com/a")

// HTTPS upgrade
var https = LinkPipeline.Options(); https.upgradeToHTTPS = true
check("upgrades http to https", pipe("http://example.com/a", https), "https://example.com/a")
check("leaves localhost alone", pipe("http://localhost:3000/", https), "http://localhost:3000/")
check("leaves an IP address alone", pipe("http://192.168.1.10/admin", https), "http://192.168.1.10/admin")
check("leaves .local alone", pipe("http://printer.local/", https), "http://printer.local/")
check("https is off by default", pipe("http://example.com/a"), "http://example.com/a")

// Short links (recognition only; resolving needs the network)
check("knows bit.ly", ShortLinkResolver.isShortLink(u("https://bit.ly/abc")), true)
check("knows a subdomain of a shortener", ShortLinkResolver.isShortLink(u("https://go.t.co/x")), true)
check("ordinary site isn't a short link", ShortLinkResolver.isShortLink(u("https://example.com/bit.ly")), false)

// LinkFinder: links from the clipboard or a selection
check("finds a plain link", LinkFinder.firstLink(in: "https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
check("trims whitespace", LinkFinder.firstLink(in: "  https://example.com/x \n")?.absoluteString, "https://example.com/x")
check("finds a link inside text", LinkFinder.firstLink(in: "see https://example.com/doc for details")?.absoluteString, "https://example.com/doc")
check("bare domain becomes http", LinkFinder.firstLink(in: "example.com/page")?.host, "example.com")
check("mailto is not a web link", LinkFinder.firstLink(in: "mailto:someone@example.com"), nil)
check("file URL is not a web link", LinkFinder.firstLink(in: "file:///etc/passwd"), nil)
check("javascript is not a web link", LinkFinder.firstLink(in: "javascript:alert(1)"), nil)
check("plain words have no link", LinkFinder.firstLink(in: "hello there"), nil)
check("empty text has no link", LinkFinder.firstLink(in: "   "), nil)

// browbro:// commands
let cmd = { (s: String) in BrowBroCommand.parse(u(s)) }
check("open with a link", cmd("browbro://open?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1")?.link.absoluteString, "https://example.com/a?b=1")
check("open has no target by default", cmd("browbro://open?url=https://example.com")?.target, nil)
check("in names a target", cmd("browbro://open?url=https://example.com&in=Work%20Profile")?.target, "Work Profile")
check("pick is its own action", cmd("browbro://pick?url=https://example.com")?.action, .pick)
check("flags", cmd("browbro://open?url=https://example.com&background=1&private=true").map { [$0.background, $0.privateWindow] }, [true, true])
check("flags default off", cmd("browbro://open?url=https://example.com").map { [$0.background, $0.privateWindow] }, [false, false])
check("browbro:open form", cmd("browbro:open?url=https://example.com")?.action, .open)
check("refuses file links", cmd("browbro://open?url=file:///etc/passwd"), nil)
check("refuses javascript", cmd("browbro://open?url=javascript:alert(1)"), nil)
check("refuses a missing url", cmd("browbro://open?in=Work"), nil)
check("refuses an unknown action", cmd("browbro://delete?url=https://example.com"), nil)
check("refuses other schemes", cmd("https://open?url=https://example.com"), nil)

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
