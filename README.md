# BrowBro (fork)

BrowBro is a macOS menu-bar app that sits in front of your browsers. Click a link anywhere
(Slack, Mail, Messages, a terminal) and a small picker appears at the cursor, so the link
opens in the browser or Chrome profile you choose. Rules can skip the picker entirely for
sites you always open in the same place.

<p align="center"><img src="docs/images/picker.png" width="532" alt="The BrowBro picker in the Row style: Google Chrome, the Chrome profiles Personal, Work and Acme Corp (each a Chrome icon with the profile's badge), Safari and Chrome Incognito, each with a number key, under the link being opened. Work is highlighted, with its account shown underneath"></p>

> **This is a downstream fork** of [Tiago Moraes's BrowBro](https://github.com/tiagomoraes/browbro),
> maintained at [crazycyke/browbro](https://github.com/crazycyke/browbro). It adds rules,
> link cleanup, settings sync and more (see below). Report problems with this version here,
> not to the original project. The original's signed DMG, Homebrew cask and Mac App Store
> listing install Tiago's version, not this one.

## What it does

**Picking a browser**
- A keyboard-first picker at the cursor, as a list, a row of icons or a ring around the cursor:
  press a number or your own key per browser, or click. Press **?** for all the shortcuts.
- ⌘-click a browser in the picker to always open that site there, or right-click it for more:
  a private window, the background, a rule for the site or the app the link came from.
- Open a copied link from anywhere with your own shortcut, or select a link and use
  right-click → Services → **Open Link in BrowBro**.
- Browsers and their profiles side by side: Chrome, Brave, Edge and Vivaldi profiles, plus
  private / incognito windows if you want them.
- Hold ⇧ while choosing to open the link in the background, without bringing the browser forward.
- Copy the link from the picker instead of opening it (⌘C or the copy button).
- "Ask only when I hold a key": plain clicks go straight to your usual browser; hold ⌥ (or ⌘ / ⇧)
  to get the picker.
- Opens on the Space and display you're looking at, instead of jumping to another desktop.
- "Next link only" from the menu bar: send just the next link somewhere else.

**Rules**
- Always open matching links in a chosen browser or profile, e.g. `meet.google.com` → Chrome Work.
- Match by site (subdomains, ports and paths), by the app the link came from (e.g. everything
  from Slack → Chrome Work), or both. A rule can also "ask every time", showing the picker.
- Rules can open other apps too, such as Zoom or Spotify links in their own apps.
- **Test a link** in Settings shows what would happen to a link, without opening it.

**Link cleanup**
- Removes tracking parameters (`utm_*`, `fbclid`, `gclid` and similar). The list is yours to
  edit: switch built-in entries off, or add your own, for every site or only some.
- Unwraps redirect links from Google, Outlook Safe Links, Facebook, YouTube, Slack, Proofpoint
  and others, so rules see the real site.
- Optionally expands short links (bit.ly, t.co, lnkd.in, …) and upgrades `http://` to `https://`.
- Rewrites: open one site as another, e.g. `x.com` → `xcancel.com`.

**Moving between Macs**
- Export your settings to a file and import it on another Mac.
- Or sync through a folder in iCloud Drive, OneDrive, Google Drive or Dropbox; the most
  recent change wins.

<p align="center">
  <img src="docs/images/settings-rules.png" width="49%" alt="Settings → Rules: site rules and a rule for every link from Slack, plus Test a link">
  <img src="docs/images/settings-links.png" width="49%" alt="Settings → Link Cleanup: unwrap redirects, expand short links, HTTPS, tracking removal, and rewrites">
</p>
<p align="center">
  <img src="docs/images/settings-general.png" width="49%" alt="Settings → General: default browser, behavior and update checks">
  <img src="docs/images/settings-sync.png" width="49%" alt="Settings → Sync &amp; Backup: export, import and folder sync">
</p>

Everything happens on your Mac. The only network request BrowBro makes for a link is short-link
expansion, which is off by default.

## Install

Requires an Apple silicon Mac and macOS 14 (Sonoma) or later.

### Download a release

1. Download `BrowBro-<version>.zip` from the
   [latest release](https://github.com/crazycyke/browbro/releases/latest) and double-click it
   in Finder to unzip. (The Terminal `unzip` command damages the app; use `ditto -x -k` instead.)
2. Move **BrowBro.app** to **Applications**.
3. Open it. This build isn't notarised by Apple, so macOS blocks it the first time:
   open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   (Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/BrowBro.app`.)

Release builds don't install updates themselves, but BrowBro checks GitHub when it starts and once a
day, and tells you when a new version is out (menu bar and Settings → General). To update, download
the new release and replace the app; your settings are kept. Settings → About → **Version history**
lists what changed in each release.

### Build from source

You need Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/crazycyke/browbro.git
cd browbro
./build.sh
```

`build.sh` compiles BrowBro, installs it to `/Applications` and starts it. On a Mac without
Xcode it builds with the Command Line Tools (ad-hoc signed, no auto-updates). With Xcode
installed it uses `xcodebuild` instead, which also needs [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`) and an Apple development signing identity.

`develop` is the default branch and has the latest changes; `main` holds released versions.

## First run

1. BrowBro offers to become your default browser. You can undo this at any time from
   Settings → General ("Restore previous browser").
2. To see Chrome, Brave, Edge or Vivaldi profiles, grant access to that browser's folder in
   Settings → Browsers & Profiles. BrowBro reads only that folder, not your whole disk.
3. Arrange the picker in Settings → Picker, and add rules in Settings → Rules.

Setting up a second Mac? Use Settings → Sync & Backup. The default browser and folder access
are set up separately on each Mac.

## Send a page from your browser

**Chrome, Edge, Brave, Vivaldi and Arc:** the [Open in BrowBro](extensions/chromium) extension
adds a toolbar button (with an optional keyboard shortcut) and **Open Link in BrowBro** /
**Open Page in BrowBro** to the right-click menu. Load it with **Developer mode → Load
unpacked** from `extensions/chromium`; see its [README](extensions/chromium/README.md).

**Safari, Firefox or any browser:** add a bookmark with this as its address, and click it to
send the page you're on to BrowBro's picker:

```text
javascript:location.href='browbro://pick?url='+encodeURIComponent(location.href)
```

In Safari you can also use the Share menu with a shortcut (see below).

## Shortcuts, scripts and other apps

Any app that can open a link can drive BrowBro with a `browbro://` link:

| Link | What it does |
| --- | --- |
| `browbro://open?url=LINK` | Handles the link as if you'd clicked it (rules, then the picker). |
| `browbro://open?url=LINK&in=Work` | Opens it in the browser or profile named **Work**, no picker. |
| `browbro://pick?url=LINK` | Always shows the picker. |

- `in` is a name as shown in the picker ("Work", "Google Chrome", "Safari"), ignoring capitals.
  If two have the same name, add the browser: `Work (Google Chrome)`. If nothing matches, the
  picker shows instead.
- Add `&background=1` to open without bringing the browser forward, or `&private=1` for a
  private or Incognito window (Chrome, Brave, Vivaldi).
- `LINK` must be an `http` or `https` link, URL-encoded. Link cleanup applies as usual.

**Shortcuts:** use **URL Encode** on the link, then **Open URLs** with
`browbro://open?in=Work&url=` followed by the encoded link. To send a page from Safari's Share
menu, make a shortcut that receives URLs from the Share Sheet and opens
`browbro://pick?url=` plus the encoded Shortcut Input.

**Terminal or scripts:**

```sh
open "browbro://open?in=Work&url=https%3A%2F%2Fexample.com"
```

## Contributing

Work happens on `develop`; `main` is for releases. See [CONTRIBUTING.md](CONTRIBUTING.md) and
[CHANGELOG.md](CHANGELOG.md). `scripts/check-links.sh` runs the link-handling self-checks.

The original project's Mac App Store target (`BrowBroMAS`), Sparkle updates and marketing site
([`site/`](site/)) are still in the repo but aren't used for this fork's releases. See
[docs/MAS.md](docs/MAS.md) and [docs/UPDATES.md](docs/UPDATES.md) for how they work.

## Credits and licence

BrowBro was created by [Tiago Moraes](https://github.com/tiagomoraes/browbro). This fork builds
on that work. The short-link domain list is based on [Finicky](https://github.com/johnste/finicky)'s.
MIT licence; see [LICENSE](LICENSE).
