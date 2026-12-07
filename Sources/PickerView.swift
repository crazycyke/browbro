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
        .background(VisualEffectView(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous)
                .strokeBorder(BB.popoverRing, lineWidth: BB.hairline))
    }

    /// Wide enough for every tile, up to 9 before it scrolls; never narrower than the header needs.
    private var rowWidth: CGFloat {
        let tiles = CGFloat(min(model.targets.count, 9))
        return max(360, tiles * RowStrip.tileWidth + BB.padPopover * 2 + 8)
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

    var body: some View {
        Group {
            if case .chromeProfile = target.kind {
                ProfileSwatch(name: target.name, colorARGB: target.colorARGB, size: size)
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

/// Row style: a strip of icon tiles, each with its key; the highlighted
/// target's name (and detail) underneath.
struct RowStrip: View {
    let model: PickerViewModel
    static let tileWidth: CGFloat = 64

    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(model.targets.enumerated()), id: \.element.id) { index, target in
                            tile(target, index: index).id(index)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .onChange(of: model.selectedIndex) { _, index in
                    withAnimation(BBMotion.easeOut(BBMotion.instant)) { proxy.scrollTo(index) }
                }
            }
            selectedCaption
        }
        .padding(.top, 4)
    }

    private func tile(_ target: LaunchTarget, index: Int) -> some View {
        let selected = index == model.selectedIndex
        return VStack(spacing: 5) {
            TargetGlyph(target: target, size: 40)
            if let key = model.quickKey(at: index) {
                KeyCap(text: key, onAccent: selected)
            } else {
                Color.clear.frame(height: 19)
            }
        }
        .frame(width: Self.tileWidth - 6, height: 78)
        .background(selected ? BB.accentFill : .clear,
                    in: RoundedRectangle(cornerRadius: BB.radiusSM, style: .continuous))
        .frame(width: Self.tileWidth)
        .contentShape(Rectangle())
        .onTapGesture { model.click(at: index) }
        .onHover { inside in
            if inside { model.select(index) }
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help(target.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(target.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.click(at: index) }
        .animation(BBMotion.easeOut(BBMotion.instant), value: selected)
    }

    private var selectedCaption: some View {
        let target = model.targets.indices.contains(model.selectedIndex) ? model.targets[model.selectedIndex] : nil
        return VStack(spacing: 1) {
            Text(target?.name ?? " ")
                .font(BBFont.row)
                .foregroundStyle(BB.textPrimary)
            Text(target?.subtitle ?? " ")
                .font(BBFont.rowSub)
                .foregroundStyle(BB.textSecondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 2)
    }
}

/// Ring style: icons in a circle around the cursor; the link, the highlighted
/// target and the header buttons in the middle.
struct RingPicker: View {
    let model: PickerViewModel
    static let diameter: CGFloat = 300
    private let radius: CGFloat = 112

    var body: some View {
        if model.showingHelp {
            PickerHelpCard()
                .padding(BB.padPopover)
                .frame(width: Self.diameter + 40)
                .background(VisualEffectView(material: .popover))
                .clipShape(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: BB.radiusLG, style: .continuous)
                    .strokeBorder(BB.popoverRing, lineWidth: BB.hairline))
        } else {
            ring
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .fill(.clear)
                .background(VisualEffectView(material: .popover))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(BB.popoverRing, lineWidth: BB.hairline))

            ForEach(Array(model.targets.enumerated()), id: \.element.id) { index, target in
                tile(target, index: index)
                    .offset(offset(for: index))
            }

            center
        }
        .frame(width: Self.diameter, height: Self.diameter)
    }

    /// First target at 12 o'clock, then clockwise.
    private func offset(for index: Int) -> CGSize {
        let count = max(model.targets.count, 1)
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(count)
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }

    private func tile(_ target: LaunchTarget, index: Int) -> some View {
        let selected = index == model.selectedIndex
        return ZStack(alignment: .bottomTrailing) {
            TargetGlyph(target: target, size: 40)
                .padding(9)
                .background(selected ? BB.accentFill : BB.fillQuiet, in: Circle())
            if let key = model.quickKey(at: index) {
                KeyCap(text: key, onAccent: selected)
                    .offset(x: 4, y: 4)
            }
        }
        .contentShape(Circle())
        .onTapGesture { model.click(at: index) }
        .onHover { inside in
            if inside { model.select(index) }
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help(target.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(target.name)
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
        .frame(width: 140)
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
