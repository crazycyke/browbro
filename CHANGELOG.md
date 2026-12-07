# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.3] - 2026-12-07

### Added

- **`browbro://` links** for Shortcuts, scripts and other apps: `browbro://open?url=…` routes a
  link like a click, `&in=Work` opens it straight in that browser or profile (with
  `&background=1` or `&private=1` if wanted), and `browbro://pick?url=…` always shows the
  picker. Only http and https links are accepted, and link cleanup applies. See the README.
- **Open in BrowBro browser extension** for Chrome, Edge, Brave, Vivaldi and Arc
  (`extensions/chromium`): a toolbar button and right-click items that send the page or a
  link to BrowBro's picker. For Safari and Firefox, the README has a bookmarklet.

## [0.3.2] - 2026-12-07

### Changed

- **`si` is only removed on YouTube and Spotify**, where it's a share tag. On other sites
  it can be a real setting, so it's now kept there.

### Added

- **Settings asks before removing** a rule, a rewrite or a tracking parameter, and before
  restoring the built-in tracking list. Blank entries you've just added go without asking.
- **Right-click a browser in the picker** for more ways to open the link there: in the
  background, in a private or Incognito window (where the browser has one), "Always Open
  <site> Here", "Always Open Links from <app> Here", or Copy Link.
- **Open a copied link** (Settings → General → Open a link yourself): set a shortcut, press
  it in any app, and the link on the clipboard (or the first link in copied text) opens
  through BrowBro. The link is cleaned as usual and the picker always shows. Uses macOS's
  hot-key API, so no Accessibility permission is needed.
- **Edit the tracking parameters** (Settings → Link Cleanup → Tracking parameters): add your
  own (an exact name like `trk`, or a prefix like `hs_*`), optionally only on certain sites,
  and switch any built-in one off. Built-in ones can be edited in place (✎: change the name
  or the sites, Reset to undo) or removed (×); "Restore the original built-in list" undoes it all. Synced and exported with your other settings. Test a
  link shows which entry removed each parameter, e.g. "utm_source (utm_*)".
- **More built-in tracking parameters:** `srsltid` (Google Shopping) and `_gl` (Google
  Analytics linker).
- **Open Link in BrowBro** in the Services menu: select a link, or text containing one, in
  any app and choose it from right-click → Services.

## [0.3.1] - 2026-12-07

### Added

- **Picker styles** (Settings → Picker → Style): **List** (as before), **Row** (named icons
  side by side, wrapping after 6; the highlighted one's account shows underneath) or
  **Ring** (named icons in a circle around the cursor, growing with the number of targets;
  more than 12 show as a row). Names are shown on every tile so similar profiles, such as
  one Chrome profile per client, are easy to tell apart. In the ring the icons sit near the
  rim so their names stay clear of the link in the middle. Settings shows a small preview
  of each style to choose from.
- **Profile pictures.** Chrome, Brave, Edge and Vivaldi profiles show the account's picture
  (when the browser has saved one) instead of a coloured initial, in the picker and Settings.
  In Row and Ring a profile shows as its browser's icon with the picture as a badge, so you
  can see both the browser and the account.
- **Picker background** (Settings → Picker → Background): **Standard** follows light or
  dark mode; **Glass** is a dark, see-through blur that lets the wallpaper show through.
- **Settings and shortcuts from the picker.** The picker header has ⚙ (also ⌘,) to open
  Settings and **?** (also the ? key) for a card listing the picker's keys.
- **⌘-click a browser in the picker** to open the link there and always open that site
  there from now on (adds or updates a rule).
- **"Ask every time" as a rule target.** For example, every link from Slack shows the
  picker, even when plain clicks otherwise skip it.
- **New version check.** When BrowBro starts and once a day, it asks GitHub for this
  fork's latest release. If there's a newer one, the menu-bar icon gets a dot, the menu
  shows **Update available**, and Settings → General → Updates links to the release
  page. Nothing is downloaded. Turn it off with "Check for new versions".
- **Version history** in Settings → About opens the release notes on GitHub.
- **Screenshots in the README.**

### Fixed

- **Picker keys:** a custom key given to a hidden browser no longer leaves a number key
  that does nothing.
- **Redirect unwrapping** only trusts Google's own domains, not lookalikes such as
  `google.com.evil.example`.
- **Rules that match only on the source app** apply to web links, never to local files.
- **⌘Q and ⌘,** are ignored while the picker is open, so a waiting link isn't lost.
- **Test a link** no longer gets stuck on "Expanding short link…" while you type.
- **Short-link expansion** keeps the furthest link it reached, and the window-placement
  fallback runs on the main thread.

## [0.3.0] - 2026-12-07

### Added

- **Rules by source app.** Each rule has a "From" menu: any app, a running app, or one
  chosen from Applications. With a site and an app, both must match; with only an app,
  every link from that app goes to the chosen browser (e.g. Slack → Chrome Work). The
  source is the app that sent the link, or the frontmost app when macOS doesn't say.
- **Link cleanup** (Settings → Link cleanup). Before a link is routed, BrowBro can:
  unwrap redirect links from Google, Outlook Safe Links, Facebook, YouTube, Slack and
  Proofpoint (on by default, nothing fetched); expand short links such as bit.ly, t.co,
  lnkd.in and youtu.be so rules match the real site (off by default, since it contacts
  the shortener; at most 3 redirects within 1.5 s); and open `http://` links as
  `https://` (off by default; local addresses and ports are left alone). The shortener
  list is based on Finicky's (MIT).
- **Rewrites.** Open one site as another, keeping the rest of the link, e.g. `x.com` →
  `xcancel.com` or `reddit.com` → `old.reddit.com`. Subdomains and `www.` count.
- **Rules can open any app**, not only browsers: choose "Other app…" in a rule's menu,
  e.g. Zoom or Spotify links in their apps. The app must accept web links.
- **Open in the background.** Hold ⇧ while choosing in the picker (Return, a key, or a
  click) and the link opens without bringing the browser to the front. If ⇧ is your
  "hold a key" trigger, use ⌥ instead.
- **Test a link** (Settings). Paste a link, optionally pick the app it came from, and see
  each cleanup step, the final link and which rule would handle it. Nothing is opened.
- **Remove tracking from links** (Settings → Link cleanup, on by default). `utm_*`,
  `fbclid`, `gclid`, `msclkid` and similar parameters are stripped before a link is
  recorded, matched against rules, shown or opened.
- **Move & sync settings** (Settings). "Export…" saves your settings to one readable
  file, `BrowBro Settings.json`; "Import…" on another Mac replaces its settings with the
  file's. "Sync through a folder" keeps that file in a folder you choose in iCloud Drive,
  OneDrive, Google Drive or Dropbox: changes are written a couple of seconds after you
  make them, the folder is checked every 30 seconds and whenever Settings opens, and the
  most recent change wins. Rules, rewrites, link cleanup, the picker's order, visibility
  and keys, private windows and behavior travel; the default browser, login item,
  browser-folder access and history stay on each Mac. Not in the Mac App Store build.

### Changed

- **Settings has a sidebar**, like System Settings, instead of one long page: General,
  Browsers & Profiles, Picker, Rules, Link Cleanup, Sync & Backup and About. The window
  can be resized and remembers its size, place and last page.
- **README** describes this fork: what it adds, how to install a release or build from
  source, and first-run setup.
- **Settings → About this version** replaces "Support the project". It says this build
  is a downstream fork and links both the fork and the original repo, without donation
  links.
- **Menu bar: "BrowBro on GitHub ↗"** replaces "Support BrowBro ♥" and opens this fork's
  repo instead of the original project's donation page.

## [0.2.0] - 2026-12-07

### Changed

- **Bundle ID is now `cloud.tiagomoraes.browbro`.** The `so.aca.browbro` identity is
  retired. Existing 0.1.x DMG / Homebrew installs will not Sparkle-update across
  this change (macOS treats it as a different app). Re-download, or `brew
  reinstall --cask browbro`. TCC and default-browser status start over.

### Added

- **Rules.** Settings → Rules lets you always open matching links in a chosen
  browser or Chrome profile — e.g. `meet.google.com` in Work — skipping the
  picker. Host match (subdomains count; `*.` and `www.` are ignored); an
  optional `:port` and path prefix are supported. First enabled rule wins —
  drag to reorder. Re-opening a recent link from the menu still shows the picker.
- **Copy URL from the picker.** A copy button in the picker header, clicking the
  URL, or ⌘C puts the link on the clipboard without opening it.
- **"Set as default" explains a refusal.** If BrowBro still isn't the default
  afterwards (macOS can refuse locally built copies without asking), Settings
  and onboarding say so and offer System Settings → Desktop & Dock, instead of
  silently doing nothing.
- **Chrome folder shown in Settings.** The Chrome profiles section shows the
  folder BrowBro reads profiles from.
- **Mac App Store channel.** A second target, `BrowBroMAS`, builds the sandboxed,
  Sparkle-free binary the store requires (guideline 2.4.5). Chrome profile access
  persists via a security-scoped bookmark; profile / private-window launches go
  through `NSWorkspace` instead of `Process()`. Direct DMG + Homebrew + Sparkle
  builds are unchanged. See [docs/MAS.md](docs/MAS.md).
- **Next link only.** The menu-bar dropdown has a "Next link only" picker. Choose a
  browser or Chrome profile and the next link opens there, whatever the mode; then
  routing returns to normal.
- **Custom picker keys.** Assign a single-key shortcut to each browser or Chrome profile
  from Settings → Picker keys. The picker displays the assigned key and opens that target
  directly when pressed; unassigned targets keep their position-based 1–9 key where available.
- **Gentle update reminders.** When a background check finds an update, the menu-bar
  icon gets a dot and the menu shows **Update available** instead of an update window
  opening behind your other apps. Right after launch, the update window still appears
  as before.
- **Brave profiles.** BrowBro lists your Brave profiles in the picker, next to your Chrome
  profiles, and opens a link in the profile you choose. Microsoft Edge and Vivaldi profiles
  work the same way. Grant access to each browser's data folder once, in Settings. The Mac
  App Store build keeps one security-scoped bookmark per browser.
- **Open the link on a currently visible Space** (on by default). If the browser's
  last-used window is on a hidden desktop, BrowBro uses a browser window you can
  see, or opens a new window (Chromium and Firefox browsers), so macOS does not
  switch desktops. When BrowBro may control the browser (Automation), it opens the
  link in a specific visible window: a window on the display of the frontmost
  window comes first, also when the browser would use a window on another display.
  BrowBro asks once per browser for Automation, at the first link that needs it
  (direct build only).
- **Only on the current display** (off by default; asks to control your browsers
  only when you turn it on). Limits the search to the display of the frontmost
  window and opens a new window on that display. Works with Chromium-based browsers
  (Chrome, Edge, Brave, …) and Safari. Firefox opens a new window as before. Direct
  build only: the Mac App Store build opens a new window and does not script browsers.

### Removed

- **⌃ (Control) as a picker trigger key.** ⌃-click is a right-click on macOS, so a
  ⌃-click on a link opened the app's context menu and never reached BrowBro. A saved ⌃
  falls back to ⌥.

### Fixed

- **Readable menu labels.** Section headings, link details and shortcut hints in the
  menu-bar dropdown no longer disappear on a dark desktop. They use the system's label
  colors, which keep contrast on the menu's glass.
- **Links no longer vanish when the picker has nothing to show.** If every visible
  target disappears (say the only one was a private window and Private Windows was
  switched off), the picker offers every browser instead of dropping the link.
- **Only http, https and file links are routed.** Anything else is dropped before it
  reaches a browser, including strings a browser would read as a command-line switch.
- **Profile and private-window launches go through Launch Services** in the DMG /
  Homebrew build too, instead of starting the browser as BrowBro's child process. A
  browser started this way now asks for camera and microphone under its own name.
- **Picker number keys** work while ⌘ or ⇧ is still held, on the numeric keypad, and on
  layouts such as AZERTY.
- **Clicking a recent link in the menu always shows the picker**, including in hold-a-key
  mode.
- **Hidden and reordered targets are remembered** while they're temporarily missing
  (Private Windows off, Chrome folder unreadable), and a plain-click browser that's
  missing for the moment isn't replaced.
- **"Restore previous browser"** brings back the browser that was default most recently,
  not the first one BrowBro ever saw.
- **The plain-click browser starts as the browser you used before BrowBro**, not the
  alphabetically first one, and stays valid when private windows are switched off.
- **Settings and the menu refresh their status when reopened**, and "x seconds ago"
  times keep counting.
- **Settings drag-and-drop:** a cancelled drag no longer leaves a row dimmed as if hidden,
  and the open-hand cursor comes back after leaving a row's switch.
- **The picker header shows the port** (`localhost:3000` vs `localhost:5173`).
- **Onboarding says "Previously:"** once BrowBro is the default.
- **Accessibility:** switches, the plain-click browser menu, the trigger-key choices and
  picker rows are labelled for VoiceOver, and catalog rows have Move up / Move down
  actions.
- **Mac App Store build:** Chrome folder access is restored before the first link of a
  cold launch, the saved grant is read-only as the sandbox requires, and choosing a
  folder other than Chrome's (e.g. Chrome Beta) is refused with an explanation. The menu
  links to "BrowBro on GitHub" without a donation ask.

## [0.1.7] - 2026-08-27

### Changed

- **Signed and notarized by Apple.** Releases now ship with a Developer ID signature, the
  hardened runtime, and a stapled Apple notarization ticket. Downloading the DMG and dragging
  BrowBro to Applications just works — no "unidentified developer" block, no trip through
  System Settings, no Terminal incantation. macOS will ask once more for permission to read
  other apps' data (that's how it finds your Chrome profiles), because the app now carries a
  different signing identity than earlier builds.

## [0.1.6] - 2026-07-07

### Added

- **Private windows.** A new **Settings → Private windows** switch adds picker entries that
  open links in a browser's incognito/private window — per browser and even per Chrome
  profile ("Work Incognito" opens that profile's incognito window). Supported for Chrome,
  Chromium, Brave, Edge, Vivaldi, Opera, and Firefox; entries wear a sunglasses badge so a
  private pick is unmistakable. Safari is not supported (it offers no way to open a private
  window programmatically).

## [0.1.5] - 2026-07-06

### Added

- **Hold a key to pick.** A new **Settings → Behavior** option, "Ask only when I hold a key",
  makes a plain click open your default browser straight away and only pops the picker when you
  hold a modifier while clicking. Choose the trigger key (⌘ / ⌥ / ⌃ / ⇧, default ⌥) and which
  browser plain clicks open in. The picker's always-on behavior is unchanged when the option
  is off.

## [0.1.4] - 2026-07-05

### Added

- **In-app updates.** BrowBro now updates itself (via [Sparkle](https://sparkle-project.org)),
  so DMG and Homebrew installs no longer need a manual re-download. **Settings → Updates** has a
  **Check Now** button and an **Automatically check for updates** toggle, and the menu-bar
  dropdown gains a **Check for Updates…** item. Updates are verified with an EdDSA signature and
  installed in place — and, unlike a manual download, they skip the first-run "Open Anyway"
  prompt. See [docs/UPDATES.md](docs/UPDATES.md).
- A **version indicator** in Settings: the current version and build show at the bottom of the
  window ("BrowBro 0.1.4 (4)").

## [0.1.3] - 2026-07-05

### Added

- Support the project from inside the app: a **Support the project** group in Settings
  (Sponsor on GitHub, Buy me a coffee, Star the repo) and a **Support BrowBro** item in the
  menu-bar dropdown. Any amount helps — no tiers, no minimums.

### Fixed

- A background Settings window no longer jumps to the front every time a link is routed.
  Opening a link activates BrowBro (it's the default handler) and the window server would
  raise its front window; the routed-link path now restores the window to its prior stacking
  order. The picker is also non-activating now, so the app you clicked the link in keeps focus.
- Restored the **Settings…** (⌘,) menu command.

## [0.1.2] - 2026-07-04

### Changed

- The DMG's mounted volume now shows the BrowBro icon (instead of the generic disk icon).

### Added

- Notarization pipeline: `packaging/notarize/notarize-release.sh` and `docs/NOTARIZING.md`
  for producing a signed + notarized DMG once a Developer ID certificate is available. Opt-in;
  the default build is unchanged. The app itself is unchanged from 0.1.0.

## [0.1.1] - 2026-07-04

### Changed

- Styled the DMG installer window: a branded background with the BrowBro wordmark and a
  drag-BrowBro-onto-Applications arrow, replacing the bare Finder window. Retina background,
  reproducible via `packaging/dmg/`. The app itself is unchanged from 0.1.0.

## [0.1.0] - 2026-07-04

First public preview. Universal (Apple Silicon + Intel) build, code-signed but not
yet notarized, so the first launch needs a manual "Open Anyway" (see the release notes).

### Added

- The cursor picker: a keyboard-first popover at the click point. `1`–`9` opens a target
  directly, `↑`/`↓` and first-letter jumps move the highlight, `Enter` opens, `Esc` cancels.
  Browsers and Chrome profiles appear as peers in one flat list, with profile color swatches
  and quick-key badges.
- Menu-bar dropdown: default-browser status at a glance, one-click "Set as default browser"
  when needed, recent links that re-open the picker, and Settings/Quit actions.
- Settings window: default-browser status with one-click restore of the previous default,
  Chrome-profile access management, a "Shown in the picker" catalog with drag-to-reorder and
  show/hide per target, and behavior toggles (remember last used, skip picker for a single
  target, launch at login).
- First-run onboarding with a transparent, reversible default-browser takeover.
- BrowBro brand: the unibrow logomark, a monochrome menu-bar template glyph, the blue-squircle
  app icon, and a full set of native design tokens (adaptive light/dark) from the BrowBro
  Design System.
- Marketing website (static, in `site/`) published to GitHub Pages at browbro.tiagomoraes.cloud.
- Project scaffolding: Gitflow branching model, contribution guidelines, issue/PR templates.

[Unreleased]: https://github.com/crazycyke/browbro/compare/v0.3.3...HEAD
[0.3.3]: https://github.com/crazycyke/browbro/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/crazycyke/browbro/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/crazycyke/browbro/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/crazycyke/browbro/releases/tag/v0.3.0
[0.1.5]: https://github.com/tiagomoraes/browbro/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/tiagomoraes/browbro/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/tiagomoraes/browbro/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/tiagomoraes/browbro/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/tiagomoraes/browbro/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/tiagomoraes/browbro/releases/tag/v0.1.0
