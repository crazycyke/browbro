import SwiftUI
import AppKit
import UniformTypeIdentifiers
import os

private let settingsLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "settings")

/// BrowBro Settings: default-browser status with restore, browser-profile
/// access (Chrome, Brave, …), the picker catalog (reorder + show/hide), URL
/// rules, and behavior toggles.
struct SettingsView: View {
    @State private var catalog = TargetCatalog.shared
    @State private var rules = RuleStore.shared
    #if SPARKLE
    @State private var updater = UpdaterController.shared
    @State private var reminder = UpdateReminder.shared
    #endif
    @State private var isDefault = DefaultBrowser.isBrowBro
    @State private var profileAccess: Set<String> = []   // bundle ids with readable Local State
    /// Why the last "Grant access…" didn't take, by bundle id, shown in that browser's row.
    @State private var grantErrors: [String: String] = [:]
    @State private var working = false
    @State private var defaultError: String?

    @AppStorage(Preferences.rememberLastKey) private var rememberLast = false
    @AppStorage(Preferences.cleanLinksKey) private var cleanLinks = true
    @AppStorage(Preferences.unwrapRedirectsKey) private var unwrapRedirects = true
    @AppStorage(Preferences.upgradeToHTTPSKey) private var upgradeToHTTPS = false
    @AppStorage(Preferences.expandShortLinksKey) private var expandShortLinks = false
    @State private var rewrites = RewriteStore.shared
    @State private var tracking = TrackingStore.shared
    @State private var showBuiltInTracking = false
    /// The built-in tracking parameter being edited in place, by original name.
    @State private var editingBuiltIn: String?
    /// A removal waiting for the user to confirm it.
    @State private var pendingRemoval: PendingRemoval?
    @AppStorage(Preferences.skipSingleKey) private var skipSingle = false
    @AppStorage(Preferences.requireModifierKey) private var requireModifier = false
    @AppStorage(Preferences.triggerModifierKey) private var triggerModifier: TriggerModifier = .option
    @AppStorage(Preferences.defaultTargetKey) private var defaultTargetID = ""
    @AppStorage(Preferences.privateWindowsEnabledKey) private var privateWindowsEnabled = false
    @AppStorage(Preferences.openInCurrentSpaceKey) private var openInCurrentSpace = true
    @AppStorage(Preferences.currentDisplayOnlyKey) private var currentDisplayOnly = false
    @AppStorage(Preferences.pickerStyleKey) private var pickerStyle: PickerStyle = .list
    @AppStorage(Preferences.pickerBackgroundKey) private var pickerBackground: PickerBackground = .standard
    @State private var automationHint = false
    /// Counts switch changes, so a late Automation answer cannot undo a newer one.
    @State private var automationRequest = 0
    @State private var launchAtLogin = false
    @State private var quickKeysRevision = 0
    #if !APPSTORE
    @State private var sync = SettingsSync.shared
    #endif
    #if !SPARKLE && !APPSTORE
    @State private var releases = ReleaseCheck.shared
    #endif

    @State private var draggingID: String?
    @State private var draggingRuleID: UUID?
    @FocusState private var focusedRuleID: UUID?

    /// The page shown on the right, remembered between openings.
    @AppStorage("settingsPage") private var page: SettingsPage = .general

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $page)
            BB.separator.frame(width: BB.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: BB.padPanel) {
                    Text(page.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(BB.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    pageContent(page)
                }
                // Same width on every page: fill, but no wider than reads well.
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxWidth: 640)
                .padding(.horizontal, BB.padPanel + 4)
                .padding(.top, 40)          // below the traffic-light band
                .padding(.bottom, BB.padPanel)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .id(page)   // each page starts at the top
            .background(BB.surfaceRaised)
        }
        // Full-size content: the sidebar runs under the traffic lights.
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 680, idealWidth: 780, maxWidth: .infinity,
               minHeight: 440, idealHeight: 620, maxHeight: .infinity)
        .onAppear(perform: refresh)
        // The window is reused: show() on an open window only brings it
        // forward, and the user may come back from System Settings having
        // changed the default browser or login items. Re-read on every focus.
        .onWindowBecomesKey(perform: refresh)
        .alert(pendingRemoval?.title ?? "",
               isPresented: Binding(get: { pendingRemoval != nil },
                                    set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { removal in
            Button(removal.confirm, role: .destructive) { removal.action() }
            Button("Cancel", role: .cancel) {}
        } message: { removal in
            Text(removal.message)
        }
    }

    /// Ask before removing something. Blank entries (nothing typed yet) go
    /// straight away: there's nothing to lose.
    private func confirmRemoval(_ title: String, _ message: String, confirm: String = "Remove",
                                skipIf blank: Bool = false, action: @escaping () -> Void) {
        if blank { action(); return }
        pendingRemoval = PendingRemoval(title: title, message: message, confirm: confirm, action: action)
    }

    /// "Chrome Work", "Ask every time" or "Zoom" for a rule's target id.
    private func targetName(_ id: String) -> String {
        if id == URLRule.askTargetID { return "the picker (Ask every time)" }
        return catalog.all.first { $0.id == id }?.name
            ?? LaunchTarget.installedApp(forTargetID: id)?.name
            ?? "its browser"
    }

    private func ruleSummary(_ rule: URLRule) -> String {
        let site = rule.pattern.trimmingCharacters(in: .whitespaces)
        let what = switch (site.isEmpty, rule.sourceName) {
        case (false, let app?): "Links to \(site) from \(app)"
        case (false, nil): "Links to \(site)"
        case (true, let app?): "Links from \(app)"
        case (true, nil): "Matching links"
        }
        return "\(what) will no longer open in \(targetName(rule.targetID)) automatically."
    }

    @ViewBuilder
    private func pageContent(_ page: SettingsPage) -> some View {
        switch page {
        case .general:
            defaultBrowserGroup
            behaviorGroup
            openLinkGroup
            #if SPARKLE
            updatesGroup
            #elseif !APPSTORE
            releasesGroup
            #endif
        case .browsers:
            ForEach(ChromeAccess.installedBrowsers, id: \.bundleID) { browser in
                profilesGroup(browser)
            }
            privateWindowsGroup
        case .picker:
            pickerStyleGroup
            catalogGroup
            quickKeysGroup
        case .rules:
            rulesGroup
            SettingsGroup(title: "Test a link", hint: "nothing is opened") {
                LinkTester(catalog: catalog)
            }
        case .links:
            linkCleanupGroup
            trackingGroup
            rewritesGroup
        case .sync:
            #if !APPSTORE
            transferGroup
            #endif
        case .about:
            aboutGroup
            versionFooter
        }
    }

    private func refresh() {
        #if !APPSTORE
        sync.pull()
        #endif
        DefaultBrowser.capturePriorDefault()
        catalog.refresh()
        catalogDidRefresh()
        isDefault = DefaultBrowser.isBrowBro
        if isDefault { defaultError = nil }
        profileAccess = Set(ChromeAccess.installedBrowsers.filter(ChromeAccess.canReadLocalState).map(\.bundleID))
        launchAtLogin = LoginItem.isEnabled
        settingsLog.debug("status refreshed: default=\(isDefault, privacy: .public) profiles=\(profileAccess.count, privacy: .public) login=\(launchAtLogin, privacy: .public)")
    }

    /// Call after every `catalog.refresh()` in this view. Seeds "open plain
    /// clicks in" on first run with the browser that was the default before
    /// BrowBro when it's in the catalog — that's what a plain click opening
    /// "your default browser" means. A saved choice that is only missing for
    /// now (Private Windows off, Chrome unreadable) is never overwritten: the
    /// picker falls back at use time, and the row below says which browser.
    private func catalogDidRefresh() {
        if defaultTargetID.isEmpty, let seed = catalog.plainClickTarget() {
            defaultTargetID = seed.id
        }
    }

    /// What a plain click opens right now, fallbacks included.
    private var plainClickTarget: LaunchTarget? {
        TargetCatalog.resolvePlainClick(saved: defaultTargetID,
                                        priorDefault: DefaultBrowser.capturedPriorDefault,
                                        all: catalog.all, visible: catalog.visible)
    }

    /// A plain-click choice is saved but not discovered at the moment.
    private var plainClickChoiceMissing: Bool {
        !defaultTargetID.isEmpty && !catalog.all.contains { $0.id == defaultTargetID }
    }

    // MARK: Default browser

    private var defaultBrowserGroup: some View {
        SettingsGroup(title: "Default browser") {
            SettingsRow(
                leading: {
                    Circle()
                        .fill(isDefault ? BB.success : BB.warning)
                        .frame(width: 8, height: 8)
                },
                label: isDefault ? "BrowBro is your default browser" : "BrowBro is not the default",
                description: isDefault
                    ? "New links route through the picker."
                    : "macOS opens links elsewhere until you switch.",
                trailing: {
                    if isDefault {
                        if DefaultBrowser.priorDefaultApp() != nil {
                            Button("Restore previous") {
                                Task {
                                    try? await DefaultBrowser.restorePriorDefault()
                                    isDefault = DefaultBrowser.isBrowBro
                                }
                            }
                            .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
                        }
                    } else {
                        Button(working ? "Setting…" : "Set as default") {
                            Task {
                                working = true
                                defer { working = false }
                                defaultError = await DefaultBrowser.setAsDefaultReportingFailure()
                                isDefault = DefaultBrowser.isBrowBro
                            }
                        }
                        .buttonStyle(BBButtonStyle(variant: .primary, size: .sm))
                        .disabled(working)
                    }
                })
            if let defaultError, !isDefault {
                VStack(alignment: .leading, spacing: 6) {
                    Label(defaultError, systemImage: "exclamationmark.triangle.fill")
                        .font(BBFont.rowSub)
                        .foregroundStyle(BB.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open System Settings…") { DefaultBrowser.openSystemSettings() }
                        .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
            }
        }
    }

    // MARK: Browser profiles

    private func profilesGroup(_ browser: ChromiumBrowser) -> some View {
        let access = profileAccess.contains(browser.bundleID)
        let grantError = grantErrors[browser.bundleID]
        return SettingsGroup(title: "\(browser.label) profiles") {
            SettingsRow(
                leading: {
                    Image(systemName: grantError != nil ? "exclamationmark.shield"
                          : access ? "checkmark.shield" : "shield")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(grantError != nil ? BB.warning
                                         : access ? BB.success : BB.iconSecondary)
                },
                label: access ? "Access granted" : "Grant access to \(browser.label) profiles",
                description: grantError ?? (access
                    ? "BrowBro reads your \(browser.label) profiles to route links per profile."
                    : "BrowBro needs to read \(browser.label)'s data folder to list your profiles."),
                trailing: {
                    if access {
                        Button("Re-grant…") { grant(browser) }
                            .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
                    } else {
                        Button("Grant access…") { grant(browser) }
                            .buttonStyle(BBButtonStyle(variant: .primary, size: .sm))
                    }
                })
            // The folder BrowBro reads profiles from (or expects to, before access).
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(access ? "Reading" : "Looks in")
                    .font(BBFont.caption)
                    .foregroundStyle(BB.textTertiary)
                Text(ChromeAccess.displayPath(browser))
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(BB.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(ChromeAccess.supportFolder(browser).path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
        }
    }

    private func grant(_ browser: ChromiumBrowser) {
        switch ChromeAccess.requestAccess(browser) {
        case .granted:
            grantErrors[browser.bundleID] = nil
        case .cancelled:
            break
        case .wrongFolder(let name):
            let folder = browser.dataFolder
            grantErrors[browser.bundleID] = "“\(name)” isn't \(browser.label)'s folder. Choose the one named “\(folder.lastPathComponent)” in \(folder.deletingLastPathComponent().lastPathComponent)."
        case .unreadable:
            grantErrors[browser.bundleID] = "That's the right folder, but BrowBro still can't read \(browser.label)'s profile list."
        }
        refresh()
    }

    // MARK: Shown in the picker

    /// List, Row or Ring.
    private var pickerStyleGroup: some View {
        SettingsGroup(title: "Style", hint: "press ? in the picker for shortcuts") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(PickerStyle.allCases) { style in
                        PickerStyleCard(style: style, selected: pickerStyle == style) {
                            pickerStyle = style
                        }
                    }
                }
                Text(pickerStyleDescription)
                    .font(BBFont.rowSub)
                    .foregroundStyle(BB.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            BBDivider(inset: 12)
            SettingsRow(
                label: "Background",
                description: pickerBackground == .glass
                    ? "Dark and see-through: the wallpaper and windows behind show through."
                    : "Follows light or dark mode.",
                trailing: {
                    Picker("Background", selection: $pickerBackground) {
                        ForEach(PickerBackground.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                })
        }
    }

    private var pickerStyleDescription: String {
        switch pickerStyle {
        case .list: "A list with names, next to the cursor."
        case .row: "Named icons in a row, wrapping after \(RowStrip.maxColumns); the highlighted one's account shows underneath."
        case .ring: "Named icons in a circle around the cursor. With more than \(PickerStyle.ringLimit), a row is shown instead."
        }
    }

    private var catalogGroup: some View {
        let shownCount = catalog.visible.count
        let total = catalog.all.count
        return SettingsGroup(
            title: "Shown in the picker",
            hint: total > 1 ? "drag to reorder" : "\(shownCount) of \(total) shown"
        ) {
            if catalog.all.isEmpty {
                SettingsRow(label: "No targets yet",
                            description: "Detected browsers will appear here.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(catalog.all.enumerated()), id: \.element.id) { index, target in
                        CatalogRow(
                            target: target,
                            hidden: catalog.hidden.contains(target.id),
                            isLast: index == catalog.all.count - 1,
                            onToggle: { catalog.toggleHidden(target.id) },
                            onMove: { catalog.move(target.id, by: $0) }
                        )
                        .opacity(draggingID == target.id ? 0.4 : 1)
                        .onDrag {
                            draggingID = target.id
                            // A drag that ends anywhere but on a row (outside
                            // the list, Esc, another app) never reaches
                            // performDrop; don't leave the row dimmed.
                            DragEndWatcher.watch { draggingID = nil }
                            return NSItemProvider(object: target.id as NSString)
                        }
                        .onDrop(of: [.plainText],
                                delegate: CatalogDropDelegate(targetID: target.id,
                                                              draggingID: $draggingID,
                                                              catalog: catalog))
                    }
                }
            }
        }
    }

    // MARK: Rules

    /// Host-based routing: a matching link skips the picker and opens in the
    /// chosen target. First enabled match wins; new rules insert at the top.
    private var rulesGroup: some View {
        SettingsGroup(title: "Rules", hint: rules.rules.isEmpty ? nil
                : (rules.rules.count > 1 ? "first match wins · drag to reorder" : "first match wins")) {
            if rules.rules.isEmpty {
                SettingsRow(
                    label: "No rules yet",
                    description: "Always open matching links in a chosen browser — e.g. meet.google.com in Work, or every link from Slack.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rules.rules.enumerated()), id: \.element.id) { index, rule in
                        RuleRow(
                            rule: rule,
                            catalog: catalog,
                            isLast: index == rules.rules.count - 1,
                            focusedID: $focusedRuleID,
                            onPattern: { rules.setPattern(rule.id, $0) },
                            onTarget: { rules.setTarget(rule.id, $0) },
                            onSource: { rules.setSource(rule.id, bundleID: $0, name: $1) },
                            onToggle: { rules.setEnabled(rule.id, $0) },
                            onDelete: {
                                confirmRemoval("Remove this rule?", ruleSummary(rule),
                                               skipIf: rule.pattern.trimmingCharacters(in: .whitespaces).isEmpty
                                                   && rule.sourceBundleID == nil) {
                                    rules.remove(id: rule.id)
                                }
                            },
                            onDragStart: {
                                draggingRuleID = rule.id
                                DragEndWatcher.watch { draggingRuleID = nil }
                                return NSItemProvider(object: rule.id.uuidString as NSString)
                            })
                        .opacity(draggingRuleID == rule.id ? 0.4 : 1)
                        .onDrop(of: [.plainText],
                                delegate: RuleDropDelegate(ruleID: rule.id,
                                                           draggingID: $draggingRuleID,
                                                           store: rules))
                    }
                }
            }
            BBDivider().padding(.leading, 12)
            Button {
                let targetID = catalog.visible.first?.id ?? catalog.all.first?.id ?? ""
                let rule = URLRule(pattern: "", targetID: targetID)
                rules.add(rule)
                focusedRuleID = rule.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add a rule")
                }
            }
            .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .disabled(catalog.all.isEmpty)
        }
        .animation(BBMotion.easeOut(BBMotion.panel), value: rules.rules.count)
    }

    // MARK: Link cleanup

    /// What happens to a link before routing, in the order it happens.
    private var linkCleanupGroup: some View {
        SettingsGroup(title: "Link cleanup") {
            SettingsRow(
                label: "Unwrap redirect links",
                description: "Open the real link inside Google, Outlook Safe Links, Facebook and similar redirects. Nothing is fetched.",
                trailing: { BBSwitch(isOn: $unwrapRedirects, label: "Unwrap redirect links") })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Expand short links",
                description: "Follow bit.ly, t.co, lnkd.in and other short links to where they go, so rules match the real site. Contacts the shortener first.",
                trailing: { BBSwitch(isOn: $expandShortLinks, label: "Expand short links") })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Always use HTTPS",
                description: "Open http:// links as https://. Local addresses and links with a port are left alone.",
                trailing: { BBSwitch(isOn: $upgradeToHTTPS, label: "Always use HTTPS") })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Remove tracking from links",
                description: "Strip utm_, fbclid, gclid and similar parameters before a link opens. Edit the list below.",
                trailing: { BBSwitch(isOn: $cleanLinks, label: "Remove tracking from links") })
        }
    }

    // MARK: Tracking parameters

    /// What "Remove tracking from links" removes: the user's own entries, then
    /// the built-in list with a switch for each.
    private var trackingGroup: some View {
        SettingsGroup(title: "Tracking parameters",
                      hint: cleanLinks ? "name, or prefix*" : "Remove tracking is off") {
            if tracking.custom.isEmpty {
                SettingsRow(
                    label: "Your parameters",
                    description: "Add a parameter to remove: an exact name like trk, or a prefix like hs_*. List sites to remove it only there. Built-in ones are below: ✎ edits one in place.")
            } else {
                ForEach(Array(tracking.custom.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { BBDivider().padding(.leading, 12) }
                    TrackingRow(
                        entry: entry,
                        onName: { value in tracking.update(entry.id) { $0.name = value } },
                        onSites: { value in tracking.update(entry.id) { $0.sites = value } },
                        onToggle: { value in tracking.update(entry.id) { $0.enabled = value } },
                        onDelete: {
                            let name = entry.name.trimmingCharacters(in: .whitespaces)
                            confirmRemoval("Remove \(name)?", "\(name) will be left in links again.",
                                           skipIf: name.isEmpty) {
                                tracking.remove(id: entry.id)
                            }
                        })
                }
            }
            BBDivider().padding(.leading, 12)
            Button {
                tracking.add()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add a parameter")
                }
            }
            .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            BBDivider()
            Button {
                withAnimation(BBMotion.easeOut(BBMotion.panel)) { showBuiltInTracking.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showBuiltInTracking ? 90 : 0))
                    Text("Built-in list")
                        .font(.system(size: 13, weight: .medium))
                    Text(builtInTrackingSummary)
                        .font(BBFont.rowSub)
                        .foregroundStyle(BB.textSecondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(BB.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if showBuiltInTracking {
                ForEach(LinkCleaner.builtIn.filter { !tracking.removedBuiltIns.contains($0.name) }) { original in
                    BBDivider().padding(.leading, 12)
                    BuiltInTrackingRow(
                        original: original,
                        entry: tracking.config.effective(original),
                        edited: tracking.isEdited(original),
                        editing: editingBuiltIn == original.name,
                        onEdit: { editingBuiltIn = editingBuiltIn == original.name ? nil : original.name },
                        onName: { tracking.editBuiltIn(original, name: $0) },
                        onSites: { tracking.editBuiltIn(original, sites: $0) },
                        onReset: { tracking.resetBuiltIn(original) },
                        onToggle: { tracking.setBuiltIn(original.name, enabled: $0) },
                        onRemove: {
                            let name = tracking.config.effective(original).name
                            confirmRemoval("Remove \(name) from the built-in list?",
                                           "\(name) will be left in links. \"Restore the original built-in list\" brings it back.") {
                                if editingBuiltIn == original.name { editingBuiltIn = nil }
                                tracking.removeBuiltIn(original)
                            }
                        })
                }
                if tracking.builtInsChanged {
                    BBDivider().padding(.leading, 12)
                    Button("Restore the original built-in list") {
                        confirmRemoval("Restore the original built-in list?",
                                       "Your edits to built-in parameters are undone, removed ones come back and all are switched on. Your own parameters aren't affected.",
                                       confirm: "Restore") {
                            editingBuiltIn = nil
                            tracking.restoreBuiltIns()
                        }
                    }
                    .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
            }
        }
        .opacity(cleanLinks ? 1 : 0.6)
        .animation(BBMotion.easeOut(BBMotion.panel), value: tracking.custom.count)
        .animation(BBMotion.easeOut(BBMotion.panel), value: tracking.removedBuiltIns.count)
    }

    private var builtInTrackingSummary: String {
        let shown = tracking.config.builtIns
        let on = shown.filter(\.enabled).count
        return on == shown.count ? "\(shown.count) parameters" : "\(on) of \(shown.count) on"
    }

    // MARK: Rewrites

    /// Swap one site for another before routing, e.g. x.com → xcancel.com.
    private var rewritesGroup: some View {
        SettingsGroup(title: "Rewrites", hint: rewrites.rules.isEmpty ? nil : "first match wins") {
            if rewrites.rules.isEmpty {
                SettingsRow(
                    label: "No rewrites yet",
                    description: "Open one site as another, keeping the rest of the link — e.g. x.com as xcancel.com.")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rewrites.rules.enumerated()), id: \.element.id) { index, rule in
                        RewriteRow(
                            rule: rule,
                            isLast: index == rewrites.rules.count - 1,
                            onFrom: { value in rewrites.update(rule.id) { $0.fromHost = value } },
                            onTo: { value in rewrites.update(rule.id) { $0.toHost = value } },
                            onToggle: { value in rewrites.update(rule.id) { $0.enabled = value } },
                            onDelete: {
                                let from = rule.fromHost.trimmingCharacters(in: .whitespaces)
                                let to = rule.toHost.trimmingCharacters(in: .whitespaces)
                                confirmRemoval("Remove the rewrite \(from) → \(to)?",
                                               "Links to \(from) will open as they are.",
                                               skipIf: from.isEmpty && to.isEmpty) {
                                    rewrites.remove(id: rule.id)
                                }
                            })
                    }
                }
            }
            BBDivider().padding(.leading, 12)
            Button {
                rewrites.add(RewriteRule(fromHost: "", toHost: ""))
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add a rewrite")
                }
            }
            .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .animation(BBMotion.easeOut(BBMotion.panel), value: rewrites.rules.count)
    }

    // MARK: Picker quick keys

    private var quickKeysGroup: some View {
        let _ = quickKeysRevision
        return SettingsGroup(title: "Picker keys", hint: "choose a key for each target") {
            ForEach(Array(catalog.all.enumerated()), id: \.element.id) { index, target in
                if index > 0 { BBDivider().padding(.leading, 12) }
                QuickKeySettingRow(
                    target: target,
                    keyLabel: Preferences.quickKey(for: target.id, at: index) ?? "—",
                    onChange: { key in assignQuickKey(key, to: target.id) })
            }
        }
    }

    private func assignQuickKey(_ key: String?, to targetID: String) {
        var assignments = Preferences.targetQuickKeys
        if let key {
            // Keep each direct-pick key unique. The displaced target returns to
            // its position-based default, avoiding ambiguous key presses.
            let displacedIDs = assignments.compactMap { id, assigned in
                id != targetID && assigned.caseInsensitiveCompare(key) == .orderedSame ? id : nil
            }
            for id in displacedIDs {
                assignments.removeValue(forKey: id)
            }
            assignments[targetID] = key
        } else {
            assignments.removeValue(forKey: targetID)
        }
        Preferences.targetQuickKeys = assignments
        quickKeysRevision += 1
    }

    // MARK: Private windows

    /// The Private Windows feature: a master switch, then one opt-in row per
    /// private-capable target. Variants are derived at discovery (ADR-0001),
    /// so every toggle just refreshes the catalog.
    private var privateWindowsGroup: some View {
        SettingsGroup(title: "Private windows") {
            SettingsRow(
                leading: {
                    Image(systemName: "sunglasses.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BB.iconSecondary)
                },
                label: "Open links in private windows",
                description: "Add picker entries that open a browser's incognito or private window.",
                trailing: { BBSwitch(isOn: $privateWindowsEnabled, label: "Open links in private windows") })
            if privateWindowsEnabled {
                ForEach(privateCapableBases) { base in
                    BBDivider().padding(.leading, 12)
                    PrivateOptInRow(
                        base: base,
                        dialect: PrivateWindow.capability(for: base.bundleID)?.dialect ?? "Private",
                        enabled: Preferences.privateEnabledTargets.contains(base.id),
                        onToggle: { togglePrivateVariant(base.id) })
                }
            }
        }
        .animation(BBMotion.easeOut(BBMotion.panel), value: privateWindowsEnabled)
        .onChange(of: privateWindowsEnabled) { _, _ in
            catalog.refresh()
            catalogDidRefresh()
        }
    }

    /// Base (non-variant) targets that can open a Private Window, in catalog order.
    private var privateCapableBases: [LaunchTarget] {
        catalog.all.filter { !$0.isPrivate && PrivateWindow.capability(for: $0.bundleID) != nil }
    }

    private func togglePrivateVariant(_ baseID: String) {
        var enabled = Set(Preferences.privateEnabledTargets)
        if enabled.contains(baseID) {
            enabled.remove(baseID)
        } else {
            enabled.insert(baseID)
        }
        Preferences.privateEnabledTargets = Array(enabled)
        catalog.refresh()
        catalogDidRefresh()
    }

    // MARK: Behavior

    /// The copied-link shortcut and the Services menu item.
    private var openLinkGroup: some View {
        SettingsGroup(title: "Open a link yourself") {
            SettingsRow(
                label: "Open copied link",
                description: OpenLinkHotKey.shared.registrationFailed
                    ? "macOS refused this shortcut; another app may already use it. Try a different one."
                    : "Press the shortcut anywhere to open the link on the clipboard. The picker always shows.",
                trailing: { ShortcutRecorder() })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Services menu",
                description: "Select a link, or text containing one, in any app, then right-click → Services → Open Link in BrowBro. If it's missing, turn it on in System Settings → Keyboard → Keyboard Shortcuts → Services.")
        }
    }

    private var behaviorGroup: some View {
        SettingsGroup(title: "Behavior") {
            SettingsRow(
                label: "Ask only when I hold a key",
                description: "Plain clicks open \(plainClickTarget?.name ?? "the browser you choose") right away. Hold \(triggerModifier.symbol) to pop the picker.",
                trailing: { BBSwitch(isOn: $requireModifier, label: "Ask only when I hold a key") })
            if requireModifier {
                BBDivider().padding(.leading, 12)
                SettingsRow(
                    label: "Trigger key",
                    description: "Held while you click a link.",
                    trailing: { ModifierPicker(selection: $triggerModifier) })
                BBDivider().padding(.leading, 12)
                SettingsRow(
                    label: "Open plain clicks in",
                    description: plainClickChoiceMissing
                        ? "Your pick isn't available right now, so plain clicks open \(plainClickTarget?.name ?? "another browser") until it's back."
                        : "The browser a link opens in when you don't hold \(triggerModifier.symbol).",
                    trailing: { defaultTargetPicker })
            }
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Remember last used",
                description: "Pre-highlight whatever you picked last time.",
                trailing: { BBSwitch(isOn: $rememberLast, label: "Remember last used") })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Skip picker for a single target",
                description: "If only one browser is shown, just open it.",
                trailing: { BBSwitch(isOn: $skipSingle, label: "Skip picker for a single target") })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Open the link on a currently visible Space",
                description: Self.visibleSpaceDescription,
                trailing: { BBSwitch(isOn: $openInCurrentSpace, label: "Open the link on a currently visible Space") })
            #if !APPSTORE
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Only on the current display",
                description: "Use the display of the frontmost window. Asks to control your browsers. Works with Chromium-based browsers (Chrome, Edge, Brave, \u{2026}) and Safari. Firefox opens a new window as before.",
                trailing: {
                    BBSwitch(isOn: Binding(
                        get: { currentDisplayOnly },
                        set: { newValue in
                            currentDisplayOnly = newValue
                            automationHint = false
                            automationRequest += 1
                            if newValue { askForAutomation() }
                        }), label: "Only on the current display")
                    .disabled(!openInCurrentSpace)
                })
            .opacity(openInCurrentSpace ? 1 : 0.5)
            if automationHint {
                SettingsRow(
                    label: "Allow BrowBro to control your browsers",
                    description: "In Automation, then turn \u{201C}Only on the current display\u{201D} on again.",
                    trailing: {
                        Button("Open System Settings") { NSWorkspace.shared.open(BrowserScript.settingsURL) }
                            .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
                    })
            }
            #endif
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Launch at login",
                description: "Keep BrowBro ready so the picker is instant.",
                trailing: {
                    BBSwitch(isOn: Binding(
                        get: { launchAtLogin },
                        set: { newValue in
                            try? LoginItem.set(enabled: newValue)
                            launchAtLogin = LoginItem.isEnabled
                        }), label: "Launch at login")
                })
        }
        .animation(BBMotion.easeOut(BBMotion.panel), value: requireModifier)
    }

    #if !APPSTORE
    /// Asks for Automation for each shown, running, scriptable browser. If every
    /// one is refused and no shown scriptable browser is stopped, turns "Only on
    /// the current display" off and shows the hint.
    /// A browser that is not running is asked on its first link.
    private func askForAutomation() {
        let scriptable = Set(catalog.visible.map(\.bundleID)).filter { BrowserScript.family(of: $0) != nil }
        let running = scriptable.filter { !SpaceWindows.pids(of: $0).isEmpty }
        guard !running.isEmpty else { return }
        let anyStopped = running.count < scriptable.count
        let request = automationRequest
        DispatchQueue.global(qos: .userInitiated).async {
            // A consent prompt blocks; stop asking when the switch changed meanwhile.
            let granted = running.map {
                DispatchQueue.main.sync { request == automationRequest } && BrowserScript.mayControl($0, ask: true)
            }.contains(true)
            DispatchQueue.main.async {
                guard request == automationRequest else { return }
                currentDisplayOnly = granted || anyStopped
                automationHint = !(granted || anyStopped)
            }
        }
    }
    #endif

    #if APPSTORE
    private static let visibleSpaceDescription = "Use a browser window you can see, or open a new one, so macOS does not switch desktops."
    #else
    private static let visibleSpaceDescription = "Use a browser window you can see, or open a new one, so macOS does not switch desktops. Prefers a window on the current display; asks once to control each browser."
    #endif

    /// Native popup to choose which browser a plain click opens in (modifier
    /// mode). Lists the whole catalog so a hidden target can still be the default,
    /// plus a placeholder for a saved choice that isn't discovered right now —
    /// the selection must always have a tag, and the choice must survive.
    private var defaultTargetPicker: some View {
        Picker("Open plain clicks in", selection: $defaultTargetID) {
            if plainClickChoiceMissing {
                Text("Unavailable right now").tag(defaultTargetID)
            }
            ForEach(catalog.all) { target in
                Text(menuLabel(target)).tag(target.id)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .tint(BB.accent)
        .fixedSize()
    }

    /// The menu shows names only. A non-Chrome profile adds its browser, so
    /// "Work" in Chrome and "Work" in Brave stay apart.
    private func menuLabel(_ target: LaunchTarget) -> String {
        guard case .chromeProfile = target.kind, target.bundleID != ChromiumBrowser.chrome.bundleID,
              let browser = ChromiumBrowser.all.first(where: { $0.bundleID == target.bundleID })
        else { return target.name }
        return "\(target.name) (\(browser.label))"
    }

    // MARK: Updates

    #if SPARKLE
    private var updatesGroup: some View {
        SettingsGroup(title: "Updates") {
            SettingsRow(
                leading: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BB.iconSecondary)
                },
                label: reminder.pendingVersion.map { "BrowBro \($0) is available" } ?? "Check for updates",
                description: "BrowBro installs updates in place — no reinstall, no drag to Applications.",
                trailing: {
                    Button(reminder.pendingVersion == nil ? "Check Now" : "Review…") { updater.checkForUpdates() }
                        .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
                        .disabled(!updater.canCheckForUpdates)
                })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Automatically check for updates",
                description: "Check in the background and let me know when a new version is ready.",
                trailing: {
                    BBSwitch(isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }),
                             label: "Automatically check for updates")
                })
        }
    }
    #endif

    #if !SPARKLE && !APPSTORE
    /// New versions of this fork are announced on GitHub, not installed in place.
    private var releasesGroup: some View {
        SettingsGroup(title: "Updates") {
            SettingsRow(
                leading: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BB.iconSecondary)
                },
                label: releases.available.map { "BrowBro \($0.version) is available" } ?? "BrowBro \(ReleaseCheck.currentVersion)",
                description: releaseStatus,
                trailing: {
                    if releases.available != nil {
                        Button("Open on GitHub…") { releases.openRelease() }
                            .buttonStyle(BBButtonStyle(variant: .primary, size: .sm))
                    } else {
                        Button(releases.checking ? "Checking…" : "Check Now") {
                            Task { await releases.check() }
                        }
                        .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
                        .disabled(releases.checking)
                    }
                })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Check for new versions",
                description: "When BrowBro starts and once a day, ask GitHub for the latest release. Nothing is downloaded.",
                trailing: {
                    BBSwitch(isOn: Binding(get: { releases.automatic }, set: { releases.automatic = $0 }),
                             label: "Check for new versions")
                })
        }
    }

    private var releaseStatus: String {
        if releases.available != nil {
            return "Download it from the release page and replace the app in Applications. Your settings are kept."
        }
        if let error = releases.lastError { return error }
        if let at = releases.lastChecked {
            return "Up to date. Last checked \(at.formatted(date: .abbreviated, time: .shortened))."
        }
        return "Not checked yet."
    }
    #endif

    // MARK: Version footer

    /// The at-a-glance "which build am I on" line, kept quiet at the very bottom.
    private var versionFooter: some View {
        Text(Self.versionString)
            .font(BBFont.caption)
            .foregroundStyle(BB.textQuaternary)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }

    /// "BrowBro 0.1.4 (4)" — short version with the build number in parentheses.
    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        #if APPSTORE
        return "BrowBro \(short) (\(build)) · Mac App Store"
        #else
        return "BrowBro \(short) (\(build))"
        #endif
    }

    // MARK: Move & sync settings

    #if !APPSTORE
    /// Export / import a settings file, or keep one in a cloud-synced folder.
    private var transferGroup: some View {
        SettingsGroup(title: "Move & sync settings", hint: "rules, cleanup, picker, behavior") {
            SettingsRow(
                label: "Copy to another Mac",
                description: "Save your settings to a file, then import it on the other Mac. Default browser and browser-folder access stay per Mac.",
                trailing: {
                    HStack(spacing: 6) {
                        Button("Export…") { SettingsTransfer.export() }
                        Button("Import…") {
                            SettingsTransfer.importFromFile()
                            afterSettingsReplaced()
                        }
                    }
                    .controlSize(.small)
                })
            BBDivider().padding(.leading, 12)
            SettingsRow(
                label: "Sync through a folder",
                description: syncDescription,
                trailing: {
                    HStack(spacing: 6) {
                        Button(sync.folder == nil ? "Choose Folder…" : "Change…") {
                            sync.chooseFolder()
                            afterSettingsReplaced()
                        }
                        if sync.folder != nil {
                            Button("Stop") { sync.stopSyncing() }
                        }
                    }
                    .controlSize(.small)
                })
        }
    }

    private var syncDescription: String {
        if let error = sync.lastError { return error }
        guard let folder = sync.folder else {
            return "Pick a folder in iCloud Drive, OneDrive, Google Drive or Dropbox on each Mac. BrowBro keeps one settings file there; the most recent change wins."
        }
        var text = "Syncing with “\(Self.friendlyPath(folder))”."
        if let at = sync.lastSyncedAt {
            text += " Last synced \(at.formatted(date: .abbreviated, time: .shortened))."
        }
        return text
    }

    /// `~/Library/CloudStorage/OneDrive-Personal/BrowBro` → `OneDrive-Personal › BrowBro`.
    private static func friendlyPath(_ url: URL) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for prefix in [home + "/Library/CloudStorage/", home + "/Library/Mobile Documents/com~apple~CloudDocs/"] where path.hasPrefix(prefix) {
            let rest = path.dropFirst(prefix.count).split(separator: "/").joined(separator: " › ")
            return prefix.contains("CloudDocs") ? "iCloud Drive › " + rest : rest
        }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// Settings may have changed underneath the view: re-read what isn't @AppStorage.
    private func afterSettingsReplaced() {
        refresh()
        quickKeysRevision += 1
    }
    #endif

    // MARK: About this version

    /// This build comes from a downstream fork, not the original project:
    /// say so, and link both repos.
    private var aboutGroup: some View {
        SettingsGroup(title: "About this version") {
            SettingsRow(
                label: "A downstream fork",
                description: "This BrowBro is a fork of Tiago Moraes's original project, with extra features and fixes. Report problems with this version to the fork, not the original.")
            BBDivider().padding(.leading, 12)
            SupportLinkRow(
                symbol: "arrow.triangle.branch",
                tile: Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255),
                label: "This fork on GitHub",
                description: "github.com/crazycyke/browbro",
                url: BBLinks.forkRepo)
            BBDivider().padding(.leading, 12)
            SupportLinkRow(
                symbol: "clock.arrow.circlepath",
                tile: Color(red: 0x14 / 255, green: 0xB8 / 255, blue: 0xA6 / 255),
                label: "Version history",
                description: "What changed in each release, on GitHub",
                url: BBLinks.forkReleases)
            BBDivider().padding(.leading, 12)
            SupportLinkRow(
                symbol: "house.fill",
                tile: Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255),
                label: "Original project on GitHub",
                description: "github.com/tiagomoraes/browbro",
                url: BBLinks.repo)
        }
    }
}

private struct QuickKeySettingRow: View {
    let target: LaunchTarget
    let keyLabel: String
    let onChange: (String?) -> Void
    @State private var isRecording = false
    @State private var keyView = KeyCaptureView()

    var body: some View {
        SettingsRow(
            label: target.name,
            description: isRecording ? "Press a letter, number or punctuation key." : "Press this key to open directly.",
            trailing: {
                Button {
                    isRecording.toggle()
                } label: {
                    Text(isRecording ? "Press a key…" : keyLabel.uppercased())
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .frame(minWidth: 72, minHeight: 26)
                }
                .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
                .background(KeyCaptureRepresentable(view: keyView))
                .onChange(of: isRecording) { _, recording in
                    keyView.isRecording = recording
                    keyView.onKey = { key in
                        onChange(key)
                        isRecording = false
                    }
                    keyView.onCancel = { isRecording = false }
                    if recording {
                        NSApp.activate(ignoringOtherApps: true)
                        DispatchQueue.main.async { keyView.window?.makeFirstResponder(keyView) }
                    } else {
                        DispatchQueue.main.async { keyView.window?.makeFirstResponder(nil) }
                    }
                }
            })
    }
}

private struct KeyCaptureRepresentable: NSViewRepresentable {
    let view: KeyCaptureView

    func makeNSView(context: Context) -> KeyCaptureView { view }

    func updateNSView(_ nsView: KeyCaptureView, context: Context) {}
}

private final class KeyCaptureView: NSView {
    var onKey: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var isRecording = false

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            onCancel?()
            return
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1,
              key.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(.punctuationCharacters).contains($0) })
        else {
            onCancel?()
            return
        }
        onKey?(key)
    }
}

// MARK: - Support link row
// A whole-row external link: colored icon tile (the System Settings idiom),
// hover fill, pointer cursor, and a quiet ↗ so it reads as "leaves the app".

private struct SupportLinkRow: View {
    let symbol: String
    let tile: Color
    let label: String
    let description: String
    let url: URL
    @State private var hovered = false

    var body: some View {
        Button {
            // The user is working inside Settings; the routed URL must not
            // demote the window they just clicked in.
            SettingsWindowController.shared.invalidateOrderSnapshot()
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tile)
                    .frame(width: 22, height: 22)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(BB.textPrimary)
                    Text(description)
                        .font(BBFont.rowSub)
                        .foregroundStyle(BB.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovered ? BB.textSecondary : BB.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(hovered ? BB.fillHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) — opens in your browser")
        .onHover { inside in
            hovered = inside
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
    }
}

// MARK: - Group + row building blocks (Settings.jsx Group/Row)

/// Records the copied-link shortcut: click, then press a key with ⌘, ⌥ or ⌃.
/// Esc cancels; the × button clears it.
private struct ShortcutRecorder: View {
    @State private var recording = false
    @State private var monitor: Any?
    private var hotKey: OpenLinkHotKey { OpenLinkHotKey.shared }

    var body: some View {
        HStack(spacing: 6) {
            Button(recording ? "Type a shortcut…" : (hotKey.shortcut?.display ?? "Record Shortcut")) {
                recording ? stop() : start()
            }
            .buttonStyle(BBButtonStyle(variant: recording ? .primary : .secondary, size: .sm))
            .help("Click, then press a key with ⌘, ⌥ or ⌃. Esc cancels.")
            if hotKey.shortcut != nil && !recording {
                Button { hotKey.set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(BB.textTertiary)
                    .help("Remove the shortcut")
                    .accessibilityLabel("Remove the shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        hotKey.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }                  // esc: cancel
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.intersection([.command, .option, .control]).isEmpty else {
                NSSound.beep()                                             // needs ⌘, ⌥ or ⌃
                return nil
            }
            let display = OpenLinkHotKey.display(keyCode: event.keyCode,
                                                 characters: event.charactersIgnoringModifiers,
                                                 modifiers: mods)
            hotKey.set(.init(keyCode: UInt32(event.keyCode), modifiers: mods.rawValue, display: display))
            stop(resume: false)
            return nil
        }
    }

    private func stop(resume: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording && resume { hotKey.resume() }
        recording = false
    }
}

/// A clickable thumbnail of one picker style, for Settings → Picker.
private struct PickerStyleCard: View {
    let style: PickerStyle
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                sketch
                    .frame(maxWidth: .infinity)
                    .frame(height: 76)
                    .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : BB.separator, lineWidth: selected ? 2 : 1))
                Text(style.label)
                    .font(BBFont.rowSub)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? BB.textPrimary : BB.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.label) style")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var ink: Color { BB.textTertiary.opacity(0.7) }
    private var highlight: Color { Color.accentColor }

    @ViewBuilder private var sketch: some View {
        switch style {
        case .list:
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(ink.opacity(0.5)).frame(width: 46, height: 3)
                ForEach(0..<4, id: \.self) { i in
                    HStack(spacing: 5) {
                        Circle().fill(i == 1 ? highlight : ink).frame(width: 9, height: 9)
                        Capsule().fill(i == 1 ? highlight : ink).frame(width: i % 2 == 0 ? 38 : 30, height: 3)
                    }
                }
            }
        case .row:
            VStack(spacing: 7) {
                ForEach(0..<2, id: \.self) { line in
                    HStack(spacing: 7) {
                        ForEach(0..<4, id: \.self) { i in
                            let on = line == 0 && i == 1
                            VStack(spacing: 3) {
                                Circle().fill(on ? highlight : ink).frame(width: 11, height: 11)
                                Capsule().fill(on ? highlight : ink).frame(width: 13, height: 2.5)
                            }
                        }
                    }
                }
            }
        case .ring:
            ZStack {
                Circle().strokeBorder(ink.opacity(0.5), lineWidth: 1).frame(width: 66, height: 66)
                ForEach(0..<6, id: \.self) { i in
                    let angle = -Double.pi / 2 + Double(i) * Double.pi / 3
                    Circle().fill(i == 1 ? highlight : ink).frame(width: 10, height: 10)
                        .offset(x: cos(angle) * 24, y: sin(angle) * 24)
                }
                Capsule().fill(ink.opacity(0.5)).frame(width: 18, height: 3)
            }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel(text: title)
                Spacer()
                if let hint {
                    Text(hint)
                        .font(BBFont.caption)
                        .foregroundStyle(BB.textQuaternary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .background(BB.surfaceSunken, in: RoundedRectangle(cornerRadius: BB.radiusMD, style: .continuous))
        }
    }
}

private struct SettingsRow<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    let label: String
    var description: String? = nil
    @ViewBuilder var trailing: Trailing

    init(@ViewBuilder leading: () -> Leading = { EmptyView() },
         label: String,
         description: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.leading = leading()
        self.label = label
        self.description = description
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(BB.textPrimary)
                if let description {
                    Text(description)
                        .font(BBFont.rowSub)
                        .foregroundStyle(BB.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

// MARK: - Tracking parameter row (name + sites + enable + delete)

private struct TrackingRow: View {
    let entry: TrackingParameter
    let onName: (String) -> Void
    let onSites: (String) -> Void
    let onToggle: (Bool) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            field("trk or hs_*", text: entry.name, set: onName,
                  help: "Parameter to remove. End with * to remove every parameter starting with it.")
                .frame(width: 150)
            field("every site", text: entry.sites, set: onSites,
                  help: "Only on these sites, separated by commas. Subdomains count. Empty: every site.")
            BBSwitch(isOn: Binding(get: { entry.enabled }, set: onToggle),
                     label: entry.name.isEmpty ? "Parameter enabled" : "Remove \(entry.name)", size: .sm)
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(BB.iconSecondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .help("Remove this parameter from the list")
            .accessibilityLabel("Remove this parameter from the list")
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
        .opacity(entry.enabled ? 1 : 0.55)
    }

    private func field(_ placeholder: String, text: String, set: @escaping (String) -> Void,
                       help: String) -> some View {
        TextField(placeholder, text: Binding(get: { text }, set: set))
            .font(BBFont.url)
            .textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                    .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
            .help(help)
            .frame(maxWidth: .infinity)
    }
}

/// A removal waiting for confirmation in Settings.
private struct PendingRemoval: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirm: String
    let action: () -> Void
}

/// A built-in tracking parameter: name and sites, ✎ to edit them in place,
/// on/off, and × to remove it from the list.
private struct BuiltInTrackingRow: View {
    let original: TrackingParameter
    let entry: TrackingParameter
    let edited: Bool
    let editing: Bool
    let onEdit: () -> Void
    let onName: (String) -> Void
    let onSites: (String) -> Void
    let onReset: () -> Void
    let onToggle: (Bool) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if editing {
                field("name or prefix*", text: entry.name, set: onName)
                    .frame(width: 150)
                field("every site", text: entry.sites, set: onSites)
                if edited {
                    Button("Reset", action: onReset)
                        .buttonStyle(BBButtonStyle(variant: .ghost, size: .sm))
                        .help("Back to the original: \(original.name), \(original.sites.isEmpty ? "every site" : original.sites)")
                }
                Button("Done", action: onEdit)
                    .buttonStyle(BBButtonStyle(variant: .secondary, size: .sm))
            } else {
                Text(entry.name)
                    .font(BBFont.url)
                    .foregroundStyle(BB.textPrimary)
                Text(entry.sites.isEmpty ? "every site" : entry.sites)
                    .font(BBFont.rowSub)
                    .foregroundStyle(BB.textSecondary)
                    .lineLimit(1)
                if edited {
                    Text("edited")
                        .font(BBFont.caption)
                        .foregroundStyle(BB.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(BB.fillQuiet, in: Capsule())
                        .help("Originally \(original.name), \(original.sites.isEmpty ? "every site" : original.sites)")
                }
                Spacer()
                iconButton("pencil", help: "Edit \(entry.name)", action: onEdit)
            }
            BBSwitch(isOn: Binding(get: { entry.enabled }, set: onToggle),
                     label: "Remove \(entry.name)", size: .sm)
            iconButton("xmark", help: "Remove \(entry.name) from the list", action: onRemove)
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10))
        .opacity(entry.enabled || editing ? 1 : 0.55)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(BB.iconSecondary)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .help(help)
        .accessibilityLabel(help)
    }

    private func field(_ placeholder: String, text: String, set: @escaping (String) -> Void) -> some View {
        TextField(placeholder, text: Binding(get: { text }, set: set))
            .font(BBFont.url)
            .textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                    .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Rule row (pattern + target + enable + delete)

private struct RewriteRow: View {
    let rule: RewriteRule
    let isLast: Bool
    let onFrom: (String) -> Void
    let onTo: (String) -> Void
    let onToggle: (Bool) -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                hostField("x.com", text: rule.fromHost, set: onFrom, help: "Site to replace. Subdomains and www. count.")
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(BB.iconSecondary)
                hostField("xcancel.com", text: rule.toHost, set: onTo, help: "Site to open instead. The path and query are kept.")
                BBSwitch(isOn: Binding(get: { rule.enabled }, set: onToggle),
                         label: rule.fromHost.isEmpty ? "Rewrite enabled" : "Rewrite for \(rule.fromHost) enabled",
                         size: .sm)
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BB.iconSecondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .help("Remove rewrite")
                .accessibilityLabel("Remove rewrite")
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
            .opacity(rule.enabled ? 1 : 0.55)

            if !isLast {
                BBDivider().padding(.leading, 12)
            }
        }
    }

    private func hostField(_ placeholder: String, text: String, set: @escaping (String) -> Void,
                           help: String) -> some View {
        TextField(placeholder, text: Binding(get: { text }, set: set))
            .font(BBFont.url)
            .textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                    .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
            .help(help)
            .frame(maxWidth: .infinity)
    }
}

private struct RuleRow: View {
    let rule: URLRule
    let catalog: TargetCatalog
    let isLast: Bool
    @FocusState.Binding var focusedID: UUID?
    let onPattern: (String) -> Void
    let onTarget: (String) -> Void
    /// Bundle id and name of the source app, or (nil, nil) for any app.
    let onSource: (String?, String?) -> Void
    let onToggle: (Bool) -> Void
    let onDelete: () -> Void
    let onDragStart: () -> NSItemProvider

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Drag from the grip only, so the text field keeps normal selection.
                GripDots()
                    .contentShape(Rectangle())
                    .cursor(.openHand)
                    .onDrag(onDragStart)
                    .help("Drag to reorder — first match wins")

                TextField(rule.sourceBundleID == nil ? "meet.google.com" : "any site", text: Binding(
                    get: { rule.pattern },
                    set: onPattern))
                    .font(BBFont.url)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                            .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
                    .help("Host to match — subdomains and www. count. Optional :port or path, e.g. localhost:3000 or github.com/org. Leave empty to match every site from the chosen app.")
                    .frame(maxWidth: .infinity)
                    .focused($focusedID, equals: rule.id)

                Picker("", selection: Binding(get: { rule.targetID }, set: { choice in
                    if choice == Self.chooseAppTag {
                        if let app = Self.chooseApp(message: "Choose the app that opens these links.") {
                            onTarget("app:\(app.bundleID)")
                        }
                    } else {
                        onTarget(choice)
                    }
                })) {
                    Text("Ask every time").tag(URLRule.askTargetID)
                    Divider()
                    ForEach(catalog.all) { target in
                        Text(target.name).tag(target.id)
                    }
                    if catalog.all.first(where: { $0.id == rule.targetID }) == nil,
                       !rule.targetID.isEmpty, !rule.asks {
                        // An app chosen with "Other app…", or a browser that's gone.
                        Text(LaunchTarget.installedApp(forTargetID: rule.targetID)?.name ?? "Missing target")
                            .tag(rule.targetID)
                    }
                    Divider()
                    Text("Other app…").tag(Self.chooseAppTag)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(BB.accent)
                .fixedSize()

                BBSwitch(isOn: Binding(get: { rule.enabled }, set: onToggle),
                         label: rule.pattern.isEmpty ? "Rule enabled" : "Rule for \(rule.pattern) enabled",
                         size: .sm)

                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BB.iconSecondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .help("Remove rule")
                .accessibilityLabel("Remove rule")
            }
            .padding(EdgeInsets(top: 8, leading: 6, bottom: 4, trailing: 10))
            .opacity(rule.enabled ? 1 : 0.55)

            HStack(spacing: 4) {
                Text("From")
                    .font(BBFont.caption)
                    .foregroundStyle(BB.textTertiary)
                sourceMenu
                Spacer(minLength: 0)
            }
            // Line up with the pattern field: grip width + spacing.
            .padding(EdgeInsets(top: 0, leading: 30, bottom: 8, trailing: 10))
            .opacity(rule.enabled ? 1 : 0.55)

            if !isLast {
                BBDivider().padding(.leading, 12)
            }
        }
    }

    /// Which app the link must come from: any app, a running app, or one
    /// picked from /Applications.
    private var sourceMenu: some View {
        Menu {
            Button("Any app") { onSource(nil, nil) }
            Divider()
            ForEach(runningRegularApps(), id: \.bundleID) { app in
                Button(app.name) { onSource(app.bundleID, app.name) }
            }
            Divider()
            Button("Choose an app…") {
                if let app = Self.chooseApp() { onSource(app.bundleID, app.name) }
            }
        } label: {
            Text(sourceLabel)
                .font(BBFont.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Only links clicked in this app match the rule")
        .accessibilityLabel("Source app: \(sourceLabel)")
    }

    private var sourceLabel: String {
        guard let id = rule.sourceBundleID else { return "Any app" }
        return rule.sourceName ?? id
    }

    /// The target menu's "Other app…" item; never saved.
    private static let chooseAppTag = "__choose-app__"

    /// Pick any installed app, running or not.
    private static func chooseApp(message: String = "Choose the app whose links this rule handles.")
        -> (bundleID: String, name: String)? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        return (id, LaunchTarget.appDisplayName(url))
    }
}

// MARK: - Catalog row (drag to reorder, switch to show/hide)

private struct CatalogRow: View {
    let target: LaunchTarget
    let hidden: Bool
    let isLast: Bool
    let onToggle: () -> Void
    /// Reorder by one slot (-1 up, +1 down): dragging has no VoiceOver or
    /// keyboard equivalent, so the row offers these as accessibility actions.
    let onMove: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    GripDots()
                    leading
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(BB.textPrimary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(BBFont.caption)
                            .foregroundStyle(BB.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(target.name), \(subtitle)")
                .accessibilityValue(hidden ? "Hidden" : "Shown")
                .accessibilityAction(named: "Move up") { onMove(-1) }
                .accessibilityAction(named: "Move down") { onMove(1) }
                Spacer(minLength: 8)
                BBSwitch(isOn: Binding(get: { !hidden }, set: { _ in onToggle() }),
                         label: "Show \(target.name) in the picker")
            }
            .padding(EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 10))
            .opacity(hidden ? 0.55 : 1)

            if !isLast {
                BBDivider().padding(.leading, 12)
            }
        }
        .contentShape(Rectangle())
        .cursor(.openHand)   // drag to reorder
    }

    @ViewBuilder private var leading: some View {
        Group {
            if case .chromeProfile = target.kind {
                ProfileSwatch(name: target.name, colorARGB: target.colorARGB, size: 22, pictureURL: target.pictureURL)
            } else {
                AppIconChip(appURL: target.appURL, size: 22)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if target.isPrivate {
                PrivateBadge(size: 11)
                    .offset(x: 2.5, y: 2.5)
            }
        }
    }

    private var subtitle: String {
        if target.isPrivate {
            if case .chromeProfile = target.kind {
                return target.subtitle.map { "Private window · \($0)" } ?? "Private window"
            }
            return "Private window"
        }
        if case .chromeProfile = target.kind {
            // Profiles of other browsers carry the browser name in the subtitle.
            guard target.bundleID == ChromiumBrowser.chrome.bundleID else { return target.subtitle ?? "Profile" }
            return target.subtitle.map { "Chrome · \($0)" } ?? "Chrome profile"
        }
        return "Web browser"
    }
}

// MARK: - Private Window opt-in row (switch adds/removes the variant)

private struct PrivateOptInRow: View {
    let base: LaunchTarget
    let dialect: String
    let enabled: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(base.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(BB.textPrimary)
                    .lineLimit(1)
                Text("Adds “\(base.name) \(dialect)” to the picker.")
                    .font(BBFont.caption)
                    .foregroundStyle(BB.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            BBSwitch(isOn: Binding(get: { enabled }, set: { _ in onToggle() }),
                     label: "Add \(base.name) \(dialect) to the picker")
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
    }

    @ViewBuilder private var leading: some View {
        if case .chromeProfile = base.kind {
            ProfileSwatch(name: base.name, colorARGB: base.colorARGB, size: 22, pictureURL: base.pictureURL)
        } else {
            AppIconChip(appURL: base.appURL, size: 22)
        }
    }
}

/// Six-dot drag handle (grip-vertical).
private struct GripDots: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: 2.8, height: 2.8)
                    }
                }
            }
        }
        .foregroundStyle(BB.iconSecondary)
        .frame(width: 16, height: 16)
    }
}

// MARK: - Modifier segmented control (⌘ ⌥ ⇧)
// The trigger-key chooser for "ask only when I hold a key". Styled from the
// tokens so the on-state reads as BrowBro Blue, not the system accent.
// No ⌃: Control-click is a secondary click, so the link never arrives.

private struct ModifierPicker: View {
    @Binding var selection: TriggerModifier

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TriggerModifier.allCases, id: \.self) { mod in
                let on = mod == selection
                Button {
                    selection = mod
                } label: {
                    Text(mod.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 22)
                        .foregroundStyle(on ? BB.onAccent : BB.textSecondary)
                        .background(
                            on ? BB.accentFill : BB.fillQuiet,
                            in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
                        .overlay {
                            if !on {
                                RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                                    .strokeBorder(BB.borderHairline, lineWidth: BB.hairline)
                            }
                        }
                }
                .buttonStyle(.plain)
                // The glyph alone reads as a symbol name, and the selected
                // segment is only told apart by color.
                .accessibilityLabel(mod.name)
                .accessibilityAddTraits(on ? .isSelected : [])
                .cursor(.pointingHand)
                .help(mod.name)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trigger key")
        .animation(BBMotion.easeOut(BBMotion.instant), value: selection)
    }
}

// MARK: - Sidebar pages

/// The Settings sidebar, in the style of System Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, browsers, picker, rules, links, sync, about

    var id: String { rawValue }

    /// The pages this build has (no sync in the Mac App Store build).
    static var available: [SettingsPage] {
        #if APPSTORE
        allCases.filter { $0 != .sync }
        #else
        allCases
        #endif
    }

    var title: String {
        switch self {
        case .general: "General"
        case .browsers: "Browsers & Profiles"
        case .picker: "Picker"
        case .rules: "Rules"
        case .links: "Link Cleanup"
        case .sync: "Sync & Backup"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .browsers: "globe"
        case .picker: "square.grid.2x2.fill"
        case .rules: "arrow.triangle.branch"
        case .links: "link"
        case .sync: "arrow.triangle.2.circlepath"
        case .about: "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .browsers: .blue
        case .picker: .purple
        case .rules: .orange
        case .links: .green
        case .sync: .teal
        case .about: .gray
        }
    }
}

/// The page list down the left, under the window's traffic lights.
private struct SettingsSidebar: View {
    @Binding var selection: SettingsPage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPage.available) { page in
                SettingsSidebarRow(page: page, isSelected: page == selection) {
                    selection = page
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 52)            // clear of the traffic lights
        .padding(.horizontal, 10)
        .frame(width: 200)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial)
    }
}

private struct SettingsSidebarRow: View {
    let page: SettingsPage
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: page.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(page.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(page.title)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.white : BB.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(isSelected ? Color.accentColor : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Window controller


/// Presents Settings in a manually managed window. Deliberately NOT a SwiftUI
/// `Settings` scene: for a MenuBarExtra-only app that scene is the app's only
/// window scene, and macOS sometimes presents it on its own when a clicked
/// link activates the app (reopen / state restoration) — leaving Settings
/// stranded behind the picker.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private override init() {}

    private var window: NSWindow?

    /// The window number (any app's) that sat directly in front of Settings
    /// the last time this app was about to be activated, plus when. Consumed
    /// by `restoreOrderAfterActivationRaise`.
    private var preRaiseNeighbor: (windowNumber: Int?, at: TimeInterval)?

    /// Snapshot the Settings window's place in the global z-order. Call at
    /// moments that precede a LaunchServices activation raise: the app's
    /// `willBecomeActive`, and right before the app opens a URL itself.
    func captureOrderSnapshot() {
        preRaiseNeighbor = nil
        guard let window, window.isVisible,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return }
        var previous: Int?
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let num = w[kCGWindowNumber as String] as? Int else { continue }
            if num == window.windowNumber {
                preRaiseNeighbor = (previous, ProcessInfo.processInfo.systemUptime)
                return
            }
            previous = num
        }
    }

    /// Undo the window server's activation raise. When another app opens a
    /// URL, LaunchServices activates BrowBro and the window server brings its
    /// front window — a background Settings window — above the sender. That
    /// raise happens below the NSWindow API (no ordering method is called), so
    /// it can't be blocked; instead, the URL handler calls this to put the
    /// window back under the neighbor captured just before activation. A user
    /// summoning Settings never routes a URL, so legitimate raises stay.
    func restoreOrderAfterActivationRaise() {
        guard let window, window.isVisible,
              let snap = preRaiseNeighbor,
              ProcessInfo.processInfo.systemUptime - snap.at < 3 else { return }
        preRaiseNeighbor = nil
        guard let neighbor = snap.windowNumber else { return }  // was frontmost anyway
        window.order(.below, relativeTo: neighbor)
    }

    /// Call when the user deliberately brings Settings forward (summoning it,
    /// clicking a link row inside it): a pending snapshot must not demote a
    /// window the user just chose to interact with.
    func invalidateOrderSnapshot() {
        preRaiseNeighbor = nil
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: hosting)
            // Explicitly full-size content with the system title hidden: the
            // view draws its own header (per the design), so the AppKit title
            // can never overlap the scrolled content.
            window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "BrowBro Settings"   // Mission Control / accessibility
            window.isRestorable = false         // never resurrect behind the picker
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Let the user resize freely above the view's minimum; remember
            // the size and place between launches.
            hosting.sizingOptions = [.minSize]
            window.setContentSize(NSSize(width: 780, height: 620))
            window.center()
            window.setFrameAutosaveName("BrowBroSettings")
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        invalidateOrderSnapshot()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

/// Live reorder while dragging over rule rows.
private struct RuleDropDelegate: DropDelegate {
    let ruleID: UUID
    @Binding var draggingID: UUID?
    let store: RuleStore

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != ruleID else { return }
        MainActor.assumeIsolated {
            store.move(draggingID, over: ruleID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

/// Ends a catalog drag that never reaches `performDrop` — released outside the
/// list or over another app, or cancelled with Esc. SwiftUI reports none of
/// those, so this watches the hardware instead: once the primary button is up,
/// the drag is over, whatever happened to it.
@MainActor
private enum DragEndWatcher {
    private static var task: Task<Void, Never>?

    static func watch(onEnd: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            onEnd()
        }
    }
}

/// Live reorder while dragging over rows.
private struct CatalogDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let catalog: TargetCatalog

    /// Only reorders that started in this list: a drag of ours carries one of
    /// the catalog's target ids and has set `draggingID` (cleared when it ends).
    /// Text dragged in from anywhere else has neither.
    func validateDrop(info: DropInfo) -> Bool {
        guard let draggingID, info.hasItemsConforming(to: [.plainText]) else { return false }
        return MainActor.assumeIsolated {
            catalog.all.contains { $0.id == draggingID }
        }
    }

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        // Drop callbacks arrive on the main thread; the catalog is main-actor bound.
        MainActor.assumeIsolated {
            catalog.move(draggingID, over: targetID)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

/// Apps with a Dock presence right now, by name (BrowBro itself excluded).
@MainActor
private func runningRegularApps() -> [(bundleID: String, name: String)] {
    var seen = Set<String>()
    return NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
        .compactMap { app -> (bundleID: String, name: String)? in
            guard let id = app.bundleIdentifier, let name = app.localizedName,
                  seen.insert(id).inserted else { return nil }
            return (id, name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

/// Settings → Test a link: runs a pasted link through the same cleanup and
/// rules a real click gets, and says what would happen. Nothing is opened.
private struct LinkTester: View {
    let catalog: TargetCatalog
    @State private var input = ""
    @State private var source: (bundleID: String, name: String)?
    @State private var expanded: URL?
    @State private var expanding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Paste a link", text: $input)
                .font(BBFont.url)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(BB.fillQuiet, in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                        .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
            HStack(spacing: 4) {
                Text("As if clicked in")
                    .font(BBFont.caption)
                    .foregroundStyle(BB.textTertiary)
                Menu {
                    Button("Any app") { source = nil }
                    Divider()
                    ForEach(runningRegularApps(), id: \.bundleID) { app in
                        Button(app.name) { source = app }
                    }
                } label: {
                    Text(source?.name ?? "Any app").font(BBFont.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer(minLength: 0)
            }
            if let report {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(report.lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(BBFont.rowSub)
                            .foregroundStyle(BB.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(report.outcome)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(BB.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .textSelection(.enabled)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
        .task(id: input) { await expandIfNeeded() }
    }

    private var parsed: URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), url.host != nil else { return nil }
        return url
    }

    private var report: (lines: [String], outcome: String)? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let url = parsed, LinkPolicy.isRoutable(url) else {
            return ([], "Not a web link, so BrowBro wouldn't open it.")
        }
        let options = LinkPipeline.Options.current
        var lines: [String] = []
        let first = LinkPipeline.transform(url, options: options)
        lines += first.steps
        var final = first.url
        if Preferences.expandShortLinks, ShortLinkResolver.isShortLink(first.url) {
            if expanding {
                lines.append("Expanding short link…")
            } else if let expanded, expanded != first.url {
                lines.append("Expanded short link → \(expanded.host ?? "")")
                let second = LinkPipeline.transform(expanded, options: options)
                lines += second.steps
                final = second.url
            } else {
                lines.append("Short link couldn't be expanded; used as is")
            }
        } else if ShortLinkResolver.isShortLink(first.url) {
            lines.append("Short link (turn on \u{201C}Expand short links\u{201D} to route by where it goes)")
        }
        if final != url { lines.append("Opens as \(final.absoluteString)") }

        if let rule = RuleStore.shared.match(final, sourceBundleID: source?.bundleID) {
            let what = [rule.pattern.isEmpty ? nil : rule.pattern,
                        rule.sourceName.map { "from \($0)" }].compactMap { $0 }.joined(separator: " ")
            if rule.asks {
                return (lines, "Rule \u{201C}\(what)\u{201D} shows the picker, even for a plain click.")
            }
            let target = catalog.all.first { $0.id == rule.targetID }
                ?? LaunchTarget.installedApp(forTargetID: rule.targetID)
            return (lines, "Rule \u{201C}\(what)\u{201D} opens it in \(target?.name ?? "a missing target") without asking.")
        }
        if Preferences.requireModifierForPicker {
            let plain = catalog.plainClickTarget()?.name ?? "the plain-click browser"
            return (lines, "No rule matches: a plain click opens it in \(plain); holding \(Preferences.triggerModifier.symbol) shows the picker.")
        }
        return (lines, "No rule matches: BrowBro shows the picker.")
    }

    private func expandIfNeeded() async {
        expanded = nil
        expanding = false
        guard Preferences.expandShortLinks, let url = parsed else { return }
        let first = LinkPipeline.transform(url, options: .current).url
        guard ShortLinkResolver.isShortLink(first) else { return }
        // Wait for typing to pause before contacting the shortener.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        expanding = true
        let result = await ShortLinkResolver.resolve(first)
        expanding = false
        guard !Task.isCancelled else { return }
        expanded = result
    }
}
