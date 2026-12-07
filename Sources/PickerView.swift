import SwiftUI
import AppKit

/// The cursor-anchored picker: a vibrancy popover with a slim URL header and
/// the targets (browsers and Chrome profiles as peers) in the chosen style.
struct PickerView: View {
    let model: PickerViewModel
    let style: PickerStyle
    @State private var appeared = false

    /// The style actually drawn: a ring holds at most `PickerStyle.ringLimit`.
    static func effectiveStyle(_ style: PickerStyle, count: Int) -> PickerStyle {
        style == .ring && count > PickerStyle.ringLimit ? .row : style
    }

    var body: some View {
        Group {
            switch style {
            case .list: card(width: 360) { targetList }
            case .row: card(width: rowWidth) { RowStrip(model: model) }
            case .ring: RingPicker(model: model)
            }
        }
        // Appears in ~120ms, opacity + scale; never bouncy.
        .scaleEffect(appeared ? 1 : 0.965, anchor: style == .ring ? .center : .topLeading)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(BBMotion.easeOut(BBMotion.fast)) { appeared = true }
        }
    }

    /// List and Row: header, then the targets or the shortcuts card.
    private func card<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            UrlHeaderView(url: model.url, source: model.source,
                          copied: model.copied, onCopy: { model.copyURL() },
                          onSettings: { model.onOpenSettings?() },
                          onHelp: { model.toggleHelp() })
            BBDivider(inset: 6)
                .padding(.vertical, 2)
            if model.showingHelp {
                PickerHelpCard()
            } else {
                content()
            }
        }
        .padding(BB.padPopover)
        .frame(width: width)
        .background(PickerBackdrop())
        .clipShape(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous)
                .strokeBorder(PickerBackdrop.rim, lineWidth: BB.hairline))
    }

    /// One line of up to `RowStrip.maxColumns` tiles; never narrower than the header needs.
    private var rowWidth: CGFloat {
        let columns = CGFloat(RowStrip.columns(for: model.targets.count))
        return max(360, columns * RowStrip.tileWidth + BB.padPopover * 2 + 8)
    }

    @ViewBuilder private var targetList: some View {
        let rows = VStack(spacing: BB.gapRow) {
            ForEach(Array(model.targets.enumerated()), id: \.element.id) { index, target in
                TargetRowView(
                    target: target,
                    quickKey: model.quickKey(at: index),
                    selected: index == model.selectedIndex,
                    onHoverSelect: { model.select(index) },
                    onTap: { model.click(at: index) }
                )
                .contextMenu { TargetMenu(model: model, index: index) }
                .id(index)
            }
        }

        if model.targets.count > 12 {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) { rows }
                    .frame(height: 460)
                    .onChange(of: model.selectedIndex) { _, index in
                        proxy.scrollTo(index)
                    }
            }
        } else {
            rows
        }
    }
}

/// A target's icon (app icon or profile swatch) at any size, with the
/// private-window badge when it applies.
struct TargetGlyph: View {
    let target: LaunchTarget
    var size: CGFloat = 26
    /// Row and Ring: a profile shows as its browser's icon with the profile's
    /// picture (or colour and initial) as a badge on the lower-left corner,
    /// so you can see both which browser and whose account.
    var badged = false

    var body: some View {
        Group {
            if case .chromeProfile = target.kind {
                if badged {
                    AppIconChip(appURL: target.appURL, size: size)
                        .overlay(alignment: .bottomLeading) {
                            ProfileSwatch(name: target.name, colorARGB: target.colorARGB,
                                          size: size * 0.56, pictureURL: target.pictureURL)
                                .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                                .offset(x: -size * 0.14, y: size * 0.02)
                        }
                } else {
                    ProfileSwatch(name: target.name, colorARGB: target.colorARGB, size: size,
                                  pictureURL: target.pictureURL)
                }
            } else {
                AppIconChip(appURL: target.appURL, size: size)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if target.isPrivate {
                PrivateBadge(size: max(13, size * 0.42))
                    .offset(x: size * 0.1, y: size * 0.1)
            }
        }
    }
}

/// Row style: icon tiles, each named, wrapping after `maxColumns` into a
/// grid (12 profiles show as two rows of six). The highlighted target's
/// name and detail (e.g. the account) show underneath.
struct RowStrip: View {
    let model: PickerViewModel
    static let tileWidth: CGFloat = 86
    static let maxColumns = 6

    static func columns(for count: Int) -> Int { max(1, min(count, maxColumns)) }

    var body: some View {
        let columns = Self.columns(for: model.targets.count)
        let lines = stride(from: 0, to: model.targets.count, by: columns).map {
            Array($0..<min($0 + columns, model.targets.count))
        }
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.first) { line in
                    HStack(spacing: 0) {
                        ForEach(line, id: \.self) { index in
                            tile(model.targets[index], index: index)
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
            selectedCaption
        }
        .padding(.top, 4)
    }

    private func tile(_ target: LaunchTarget, index: Int) -> some View {
        let selected = index == model.selectedIndex
        return VStack(spacing: 4) {
            TargetGlyph(target: target, size: 44, badged: true)
                .overlay(alignment: .topTrailing) {
                    if let key = model.quickKey(at: index) {
                        KeyCap(text: key, onAccent: selected)
                            .offset(x: 10, y: -6)
                    }
                }
            Text(target.name)
                .font(BBFont.caption)
                .fontWeight(.medium)
                .foregroundStyle(selected ? BB.onAccent : BB.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .padding(.top, 8)
        .frame(width: Self.tileWidth - 6, height: 92)
        .background(selected ? BB.accentFill : .clear,
                    in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
        .frame(width: Self.tileWidth)
        .contentShape(Rectangle())
        .onTapGesture { model.click(at: index) }
        .contextMenu { TargetMenu(model: model, index: index) }
        .onHover { inside in
            if inside { model.select(index) }
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help([target.name, target.subtitle].compactMap { $0 }.joined(separator: " — "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([target.name, target.subtitle].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.click(at: index) }
        .animation(BBMotion.easeOut(BBMotion.instant), value: selected)
    }

    private var selectedCaption: some View {
        let target = model.targets.indices.contains(model.selectedIndex) ? model.targets[model.selectedIndex] : nil
        return Text(target.map { [$0.name, $0.subtitle].compactMap { $0 }.joined(separator: " · ") } ?? " ")
            .font(BBFont.rowSub)
            .foregroundStyle(BB.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 2)
    }
}

/// Ring style: icons in a circle around the cursor; the link, the highlighted
/// target and the header buttons in the middle.
struct RingPicker: View {
    let model: PickerViewModel
    /// Bigger rings for more targets, so the names around it don't collide.
    static func diameter(for count: Int) -> CGFloat {
        switch count {
        case ...5: 400
        case 6: 420
        case 7...8: 440
        default: 480
        }
    }
    private var diameter: CGFloat { Self.diameter(for: model.targets.count) }
    /// Icons sit near the rim: room for the icon's lower half and a
    /// two-line name below it, plus a margin where the circle curves in.
    private var radius: CGFloat { diameter / 2 - 66 }
    /// The middle (link, highlighted name, buttons) stays inside the ring of
    /// names: a side tile's name reaches about 58pt in from its icon's centre.
    private var centerWidth: CGFloat { min(2 * (radius - 58), 152) }

    var body: some View {
        if model.showingHelp {
            PickerHelpCard()
                .padding(BB.padPopover)
                .frame(width: 340)
                .background(PickerBackdrop())
                .clipShape(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous)
                    .strokeBorder(PickerBackdrop.rim, lineWidth: BB.hairline))
        } else {
            ring
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .fill(.clear)
                .background(PickerBackdrop())
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(PickerBackdrop.rim, lineWidth: BB.hairline))

            ForEach(Array(model.targets.enumerated()), id: \.element.id) { index, target in
                tile(target, index: index)
                    .offset(offset(for: index))
            }

            center
        }
        .frame(width: diameter, height: diameter)
    }

    /// First target at 12 o'clock, then clockwise.
    private func offset(for index: Int) -> CGSize {
        let count = max(model.targets.count, 1)
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(count)
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }

    private func tile(_ target: LaunchTarget, index: Int) -> some View {
        let selected = index == model.selectedIndex
        return VStack(spacing: 3) {
            TargetGlyph(target: target, size: 38, badged: true)
                .padding(8)
                .background(selected ? BB.accentFill : BB.fillQuiet, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if let key = model.quickKey(at: index) {
                        KeyCap(text: key, onAccent: selected)
                            .offset(x: 6, y: -2)
                    }
                }
            Text(target.name)
                .font(BBFont.caption)
                .fontWeight(selected ? .semibold : .medium)
                .foregroundStyle(BB.textPrimary)
                // Crowded rings have no room for a second line next to the
                // following icon; the full name shows in the middle when highlighted.
                .lineLimit(model.targets.count > 8 ? 1 : 2)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .frame(width: 90, height: 28, alignment: .top)
        }
        // Centre the icon (not icon + name) on the ring: the stack is
        // 54 (icon) + 3 + 28 (name) tall, so the icon sits 15.5pt above its middle.
        .offset(y: 15.5)
        .contentShape(Rectangle())
        .onTapGesture { model.click(at: index) }
        .contextMenu { TargetMenu(model: model, index: index) }
        .onHover { inside in
            if inside { model.select(index) }
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help([target.name, target.subtitle].compactMap { $0 }.joined(separator: " — "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([target.name, target.subtitle].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.click(at: index) }
        .animation(BBMotion.easeOut(BBMotion.instant), value: selected)
    }

    private var center: some View {
        let target = model.targets.indices.contains(model.selectedIndex) ? model.targets[model.selectedIndex] : nil
        return VStack(spacing: 4) {
            Text(UrlHeaderView.headerParts(for: model.url).host)
                .font(BBFont.url)
                .fontWeight(.semibold)
                .foregroundStyle(BB.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(target?.name ?? "")
                .font(BBFont.row)
                .fontWeight(.semibold)
                .foregroundStyle(BB.textPrimary)
                .lineLimit(1)
            if let subtitle = target?.subtitle {
                Text(subtitle)
                    .font(BBFont.rowSub)
                    .foregroundStyle(BB.textSecondary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                CopyURLButton(copied: model.copied, action: { model.copyURL() })
                HeaderIconButton(symbol: "gearshape", help: "Settings (⌘,)") { model.onOpenSettings?() }
                HeaderIconButton(symbol: "questionmark", help: "Shortcuts (?)") { model.toggleHelp() }
            }
            .padding(.top, 4)
        }
        .frame(width: centerWidth)
    }
}

/// The "?" card: what the picker's keys and clicks do.
struct PickerHelpCard: View {
    var body: some View {
        let trigger = Preferences.triggerModifier
        let background = trigger.backgroundSymbol
        VStack(alignment: .leading, spacing: 6) {
            Text("Shortcuts")
                .font(BBFont.row)
                .fontWeight(.semibold)
                .foregroundStyle(BB.textPrimary)
            line("1–9 or a letter", "open in that browser")
            line("Arrows, Return", "move, then open")
            line("\(background) + choice", "open in the background")
            line("⌘-click", "always open this site there (adds a rule)")
            line("Right-click", "private window, background, rules, copy")
            line("⌘C", "copy the link")
            line("⌘,", "open Settings")
            line("Esc", "cancel")
            Text(Preferences.requireModifierForPicker
                 ? "Plain clicks skip the picker. Hold \(trigger.symbol) while clicking a link to see it."
                 : "Tip: in Settings → General, \u{201C}Ask only when I hold a key\u{201D} sends plain clicks straight to your usual browser.")
                .font(BBFont.caption)
                .foregroundStyle(BB.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ keys: String, _ action: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(keys)
                .font(BBFont.label)
                .foregroundStyle(BB.textPrimary)
                .frame(width: 112, alignment: .leading)
            Text(action)
                .font(BBFont.caption)
                .foregroundStyle(BB.textSecondary)
        }
    }
}

/// Small square icon button for the picker header (Settings, Shortcuts).
struct HeaderIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(hovered ? BB.textPrimary : BB.textSecondary)
            .frame(width: 22, height: 22)
            .background(hovered ? BB.fillHover : BB.fillQuiet,
                        in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous)
                .strokeBorder(BB.borderHairline, lineWidth: BB.hairline))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .help(help)
            .accessibilityLabel(help)
            .accessibilityAddTraits(.isButton)
            .onHover { inside in
                hovered = inside
                (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
    }
}

/// The slim header: the link being routed — host emphasized, rest muted,
/// monospace for scannability — plus a best-effort "from {source app}" line.
struct UrlHeaderView: View {
    let url: URL
    let source: SourceApp?
    var copied = false
    var onCopy: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onHelp: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                urlLine
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let source {
                    HStack(spacing: 4) {
                        if let icon = source.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 14, height: 14)
                        }
                        Text("from \(source.name)")
                            .font(BBFont.caption)
                            .foregroundStyle(BB.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onCopy?() }
            .help(copied ? "Copied" : "Copy \(url.absoluteString)")

            CopyURLButton(copied: copied, action: { onCopy?() })
            if let onSettings {
                HeaderIconButton(symbol: "gearshape", help: "Settings (⌘,)", action: onSettings)
            }
            if let onHelp {
                HeaderIconButton(symbol: "questionmark", help: "Shortcuts (?)", action: onHelp)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var urlLine: Text {
        let (host, tail) = Self.headerParts(for: url)
        return Text(host)
            .font(BBFont.url)
            .fontWeight(.semibold)
            .foregroundStyle(BB.textPrimary)
        + Text(tail)
            .font(BBFont.url)
            .foregroundStyle(BB.textTertiary)
    }

    /// The header's two runs: the authority, emphasized — host plus any port
    /// (localhost:3000 and localhost:5173 are different apps), IPv6 literals
    /// back in brackets — and the muted rest. User info is never shown. A URL
    /// with no host (file:) is shown whole, once.
    nonisolated static func headerParts(for url: URL) -> (host: String, tail: String) {
        guard let host = url.host, !host.isEmpty else { return (url.absoluteString, "") }
        var authority = host.contains(":") ? "[\(host)]" : host
        if let port = url.port { authority += ":\(port)" }
        var tail = url.path == "/" ? "" : url.path
        if let query = url.query { tail += "?" + query }
        if let fragment = url.fragment { tail += "#" + fragment }
        return (authority, tail)
    }
}

/// A single target row: leading app icon or profile swatch, name, optional
/// detail, trailing quick-key badge. The highlight is a solid accent fill with
/// white text, exactly like a native menu selection; hover moves the highlight.
struct TargetRowView: View {
    let target: LaunchTarget
    let quickKey: String?
    let selected: Bool
    var onHoverSelect: () -> Void
    var onTap: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(target.name)
                    .font(BBFont.row)
                    .foregroundStyle(selected ? BB.onAccent : BB.textPrimary)
                    .lineLimit(1)
                if let subtitle = target.subtitle {
                    Text(subtitle)
                        .font(BBFont.rowSub)
                        .foregroundStyle(selected ? Color.white.opacity(0.82) : BB.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let quickKey {
                KeyCap(text: quickKey, onAccent: selected)
            }
        }
        .padding(.horizontal, BB.padRowX)
        .padding(.vertical, BB.padRowY)
        .background(
            selected ? BB.accentFill : Color.clear,
            in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { inside in
            if inside { onHoverSelect() }
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        // One VoiceOver element per row that acts like the button it looks
        // like; a tap gesture alone is invisible to assistive tech.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityHint(quickKey.map { "Opens the link. Shortcut: \($0)" } ?? "Opens the link.")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onTap() }
        // Selection follows the keyboard/pointer in ~70ms.
        .animation(BBMotion.easeOut(BBMotion.instant), value: selected)
    }

    /// "Work Incognito, private window, me@example.com"
    private var accessibilityName: String {
        [target.name, target.isPrivate ? "private window" : nil, target.subtitle]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private var leading: some View { TargetGlyph(target: target) }
}

/// The picker's backdrop: the system popover blur (Standard), or for Glass the
/// HUD blur under a dark tint. The HUD blur alone turns mid-grey over a white
/// window, where the dark-mode secondary text (light grey) disappears; the
/// tint keeps it dark over anything while the colours behind still show.
struct PickerBackdrop: View {
    private let background = Preferences.pickerBackground

    /// The outline: a brighter edge for Glass, like light catching it.
    static var rim: Color {
        Preferences.pickerBackground == .glass ? .white.opacity(0.22) : BB.popoverRing
    }

    var body: some View {
        ZStack {
            VisualEffectView(material: background.material)
            if background == .glass {
                // A touch lighter at the top than the bottom, with a faint
                // white sheen along the top edge, so it reads as glass
                // rather than flat grey.
                LinearGradient(colors: [.black.opacity(0.44), .black.opacity(0.54)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0)],
                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))
            }
        }
    }
}

/// Right-click on a target: the other ways to open the link there.
struct TargetMenu: View {
    let model: PickerViewModel
    let index: Int

    var body: some View {
        if model.targets.indices.contains(index) {
            let target = model.targets[index]
            Button("Open in \(target.name)") { model.commit(at: index) }
            Button("Open in Background") { model.commit(at: index, inBackground: true) }
            if let variant = model.privateVariant(at: index) {
                Button("Open in \(variant.name)") { model.openPrivate(at: index) }
            }
            Divider()
            if let site = model.ruleSite {
                Button("Always Open \(site) Here") { model.makeSiteRule(at: index) }
            }
            if let source = model.source, source.bundleID != nil {
                Button("Always Open Links from \(source.name) Here") { model.makeSourceRule(at: index) }
            }
            Divider()
            Button("Copy Link") { model.copyURL() }
        }
    }
}
