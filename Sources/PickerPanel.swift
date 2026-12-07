import AppKit
import SwiftUI
import os

private let pickerLog = Logger(subsystem: "cloud.tiagomoraes.browbro", category: "picker")

/// Borderless panel that can take key focus, so the picker is fully keyboard-driven.
/// Key events are forwarded to the view model; unhandled ones fall through.
final class PickerPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true { return }
        super.keyDown(with: event)
    }

    /// Command keys (⌘C) arrive here, not in `keyDown` — AppKit treats them as
    /// menu equivalents. Consume them so they don't fall through to the
    /// still-active source app (this panel is non-activating).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyDown?(event) == true { return true }
        // Swallow every other ⌘ shortcut too: ⌘Q or ⌘, must not reach
        // BrowBro's own menu while a link is waiting for a choice.
        if event.modifierFlags.contains(.command) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Presents the picker at the cursor and routes the choice to the launcher.
@MainActor
final class PickerController {
    static let shared = PickerController()
    private init() {}

    private var panel: PickerPanel?
    private var resignObserver: (any NSObjectProtocol)?

    /// Route `url`: open it directly, or pop the picker at the cursor.
    ///
    /// - Parameter forcePicker: Always show the picker, ignoring URL rules, the
    ///   hold-a-key gate and "skip picker for a single target". For explicit
    ///   re-routes (a recent link clicked in the menu) — the user is asking to choose.
    /// - Parameter triggerHeld: Whether the trigger key was held when the link
    ///   arrived, if the caller read it then; otherwise it's read now.
    func present(for url: URL, source: SourceApp? = nil, forcePicker: Bool = false,
                 triggerHeld heldAtArrival: Bool? = nil) {
        // Read the trigger key first: discovery below takes a moment, and the
        // key may already be released by the time it's done.
        let triggerHeld = heldAtArrival ?? Preferences.triggerModifier.isHeld

        dismiss(animated: false)

        // AppDelegate filters what macOS delivers; this also covers callers
        // that start here (menu recents), since the URL ends up on a browser's
        // argv either way.
        guard LinkPolicy.isRoutable(url) else {
            pickerLog.notice("refusing URL with unsupported scheme \(url.scheme ?? "none", privacy: .public)")
            return
        }

        let catalog = TargetCatalog.shared
        catalog.refresh()
        // A one-shot route from the menu-bar dropdown wins over every mode,
        // also when the chosen target is hidden.
        if let target = catalog.takeNextLinkTarget() {
            pickerLog.info("next-link override; opening \(target.name, privacy: .public)")
            launch(target, url: url)
            return
        }

        // Nothing visible can still mean targets exist: the only shown one was
        // "Chrome Incognito" and Private Windows got switched off, or Chrome's
        // profiles became unreadable. Dropping the link silently would be the
        // worst outcome, so offer everything rather than nothing.
        let targets = catalog.visible.isEmpty ? catalog.all : catalog.visible
        guard !targets.isEmpty else {
            pickerLog.info("no targets; skipping picker")
            return
        }
        if catalog.visible.isEmpty {
            pickerLog.info("no visible targets; falling back to all \(targets.count, privacy: .public)")
        }

        // A matching Rule always wins: skip the picker and open the chosen target.
        // If the saved target vanished, fall through so the user can still pick.
        // Web links only: a local file must never reach an app through a
        // rule that matches on the source app alone.
        let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        var forcePicker = forcePicker
        if !forcePicker, isWeb, let rule = RuleStore.shared.match(url, sourceBundleID: source?.bundleID) {
            if rule.asks {
                // "Ask every time": show the picker, whatever the mode.
                pickerLog.info("rule match \(rule.pattern, privacy: .public) from \(rule.sourceBundleID ?? "any app", privacy: .public) → ask")
                forcePicker = true
            } else if let target = catalog.all.first(where: { $0.id == rule.targetID })
                ?? LaunchTarget.installedApp(forTargetID: rule.targetID) {
                pickerLog.info("rule match \(rule.pattern, privacy: .public) from \(rule.sourceBundleID ?? "any app", privacy: .public) → \(target.name, privacy: .public)")
                launch(target, url: url)
                return
            } else {
                pickerLog.info("rule match \(rule.pattern, privacy: .public) but target missing; showing picker")
            }
        }

        // Modifier mode: a plain click opens the chosen default directly; the
        // picker only appears while the trigger key is held. A hidden or
        // temporarily undiscovered target can still be the default, so the
        // catalog resolves it (with a fallback) rather than this list.
        if !forcePicker && Preferences.requireModifierForPicker && !triggerHeld {
            let target = catalog.plainClickTarget() ?? targets[0]
            pickerLog.info("modifier mode, key not held; opening \(target.name, privacy: .public)")
            launch(target, url: url)
            return
        }

        // If only one target is shown, just open it (Settings: skip picker).
        if !forcePicker && targets.count == 1 && Preferences.skipSingle {
            launch(targets[0], url: url)
            return
        }

        pickerLog.info("present \(targets.count, privacy: .public) targets: \(targets.map(\.name).joined(separator: ", "), privacy: .public)")

        // Pre-highlight the last used target when the preference is on.
        var initialSelection = 0
        if Preferences.rememberLast,
           let last = Preferences.lastUsedTargetID,
           let index = targets.firstIndex(where: { $0.id == last }) {
            initialSelection = index
        }

        let model = PickerViewModel(url: url, targets: targets, source: source,
                                    initialSelection: initialSelection)
        model.onCommit = { [weak self] target, inBackground in
            self?.launch(target, url: url, inBackground: inBackground)
            self?.dismiss()
        }
        model.onCancel = { [weak self] in self?.dismiss() }
        model.onOpenSettings = { [weak self] in
            // The link isn't opened; it stays in the menu's recent links.
            self?.dismiss(animated: false)
            SettingsWindowController.shared.show()
        }
        model.onMakeRule = { [weak self] target in
            self?.makeRule(for: url, target: target)
            self?.launch(target, url: url)
            self?.dismiss()
        }
        model.onMakeSourceRule = { [weak self] target in
            guard let source else { return }
            self?.makeSourceRule(from: source, target: target)
            self?.launch(target, url: url)
            self?.dismiss()
        }

        let style = PickerView.effectiveStyle(Preferences.pickerStyle, count: targets.count)
        if style == .row { model.columns = RowStrip.columns(for: targets.count) }
        let hosting = NSHostingView(rootView: PickerView(model: model, style: style))
        var size = hosting.fittingSize
        switch style {
        case .list: size.width = 360
        case .ring:
            let d = RingPicker.diameter(for: targets.count)
            size = NSSize(width: d, height: d)
        case .row: break
        }
        if size.height < 60 { size.height = 120 }   // defensive: layout not ready
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        let panel = PickerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            // Non-activating: the panel takes key focus for the keyboard model
            // without activating the app — activation would raise every other
            // BrowBro window (a background Settings window) above the picker,
            // and would steal active status from the link's source app.
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.appearance = Preferences.pickerBackground.appearance
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.onKeyDown = { [weak model] event in model?.handleKeyDown(event) ?? false }

        position(panel, size: size, centered: style == .ring)
        // The shortcuts card changes the content's size: fit the panel to it,
        // keeping the top edge (or, for the ring, the center) where it was.
        model.onResize = { [weak panel, weak hosting] in
            guard let panel, let hosting else { return }
            DispatchQueue.main.async {
                var fit = hosting.fittingSize
                if style == .list { fit.width = 360 }
                if style == .ring && !model.showingHelp {
                    let d = RingPicker.diameter(for: model.targets.count)
                    fit = NSSize(width: d, height: d)
                }
                var frame = panel.frame
                if style == .ring {
                    frame.origin.x = frame.midX - fit.width / 2
                    frame.origin.y = frame.midY - fit.height / 2
                } else {
                    frame.origin.y = frame.maxY - fit.height
                }
                frame.size = fit
                if let visible = panel.screen?.visibleFrame {
                    frame.origin.y = max(frame.origin.y, visible.minY + 8)
                    frame.origin.x = min(max(frame.origin.x, visible.minX + 8), visible.maxX - fit.width - 8)
                }
                panel.setFrame(frame, display: true)
            }
        }
        self.panel = panel

        panel.makeKeyAndOrderFront(nil)

        // Click-away / focus-away dismissal: losing key status (click in another
        // app, the desktop, our own menu bar item, Cmd-Tab, …) cancels the picker.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
    }

    /// ⌘-click in the picker: links to this site always open in `target`.
    /// A path-less host rule, like one typed in Settings; an existing rule for
    /// the same site (from any app) is pointed at the new target instead.
    private func makeRule(for url: URL, target: LaunchTarget) {
        guard var host = url.host?.lowercased() else { return }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if let port = url.port { host += ":\(port)" }
        let store = RuleStore.shared
        if let existing = store.rules.first(where: {
            $0.pattern.lowercased() == host && $0.sourceBundleID == nil
        }) {
            store.setTarget(existing.id, target.id)
            store.setEnabled(existing.id, true)
        } else {
            store.add(URLRule(pattern: host, targetID: target.id))
        }
        pickerLog.info("rule added from the picker: \(host, privacy: .public) → \(target.name, privacy: .public)")
    }

    /// Right-click → "Always Open Links from <app> Here": every link from the
    /// app goes to `target`. Re-points an existing app-only rule for that app.
    private func makeSourceRule(from source: SourceApp, target: LaunchTarget) {
        guard let bundleID = source.bundleID else { return }
        let store = RuleStore.shared
        if let existing = store.rules.first(where: {
            $0.sourceBundleID == bundleID && $0.pattern.trimmingCharacters(in: .whitespaces).isEmpty
        }) {
            store.setTarget(existing.id, target.id)
            store.setEnabled(existing.id, true)
        } else {
            store.add(URLRule(pattern: "", targetID: target.id, sourceBundleID: bundleID, sourceName: source.name))
        }
        pickerLog.info("rule added from the picker: links from \(bundleID, privacy: .public) → \(target.name, privacy: .public)")
    }

    /// A `browbro://open?…&in=<target>` request: open `url` in the named target
    /// without the picker. Shows the picker instead if no target has that name.
    func open(_ url: URL, inTargetNamed name: String, background: Bool, privateWindow: Bool) {
        guard LinkPolicy.isRoutable(url) else { return }
        let catalog = TargetCatalog.shared
        catalog.refresh()
        guard var target = LaunchTarget.find(name, in: catalog.all) else {
            pickerLog.notice("browbro link names no known target; showing the picker")
            present(for: url, forcePicker: true)
            return
        }
        if privateWindow {
            if let variant = target.privateVariant() { target = variant }
            else { pickerLog.info("\(target.name, privacy: .public) has no private window; opening normally") }
        }
        pickerLog.info("browbro link → \(target.name, privacy: .public)")
        dismiss(animated: false)
        launch(target, url: url, inBackground: background)
    }

    private func launch(_ target: LaunchTarget, url: URL, inBackground: Bool = false) {
        BrowserLauncher.launch(target, url: url, activate: !inBackground)
        Preferences.lastUsedTargetID = target.id
        LinkStore.shared.recordOpen(url, in: target.name)
    }

    func dismiss(animated: Bool = true) {
        guard let panel else { return }
        if let observer = resignObserver {
            NotificationCenter.default.removeObserver(observer)
            resignObserver = nil
        }
        self.panel = nil

        if animated {
            // ~90ms fade, no bounce.
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = BBMotion.quick
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        } else {
            panel.orderOut(nil)
        }
    }

    /// Anchor the panel so its top-left sits near the cursor, clamped on-screen.
    /// `centered`: the ring sits around the cursor instead.
    private func position(_ panel: NSPanel, size: NSSize, centered: Bool = false) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.setFrameOrigin(mouse)
            return
        }
        var x = centered ? mouse.x - size.width / 2 : mouse.x
        var y = centered ? mouse.y - size.height / 2 : mouse.y - size.height   // screen coords are bottom-up
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
