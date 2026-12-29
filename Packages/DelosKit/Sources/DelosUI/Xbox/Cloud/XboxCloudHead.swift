#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import SwiftUI

extension View {
    /// The large glass of the page's two surfaces: the player's strip and the box (`XboxCloudHead.kt · cloudPanel`).
    func cloudPanel() -> some View { modifier(CloudPanel()) }
}

private struct CloudPanel: ViewModifier {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        content.background {
            GlassShape(shape, tint: colors.surface3, role: .panel).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}

/// Who plays, on which plan and how much time is left (`CloudPlayerStrip`). What the service did not give is not there. It takes no focus: A would have
/// nothing to do on it, and one press up from the games leads to the bar's buttons.
struct CloudPlayerStrip: View {
    let player: XboxPlayer
    let library: CloudLibrary
    let layout: XboxCloudLayout
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private var small: Bool { layout.compact || layout.flat }
    private var disc: Double { small ? 60 : 72 }

    var body: some View {
        Group {
            if layout.stripRows {
                // iPhone Duo's narrow display: the player over his plan and time
                VStack(spacing: stage.px(16)) {
                    HStack(spacing: 0) { who }
                    HStack(spacing: 0) { plan(first: true); hours }
                }
            } else {
                HStack(spacing: 0) { who; plan(first: false); hours }
            }
        }
        .padding(.horizontal, stage.px(small ? 18 : 20))
        .frame(width: stage.px(layout.width), height: stage.px(layout.stripHeight))
        .cloudPanel()
        .accessibilityElement(children: .combine)
    }

    private var who: some View {
        part(first: true, player.gamertag ?? L("xbox_account")) {
            if let score = player.gamerscore {
                HStack(spacing: stage.px(8)) {
                    XboxScoreMark(size: 26)
                    note(groupedNumber(score))
                }
            }
        } mark: { XboxPlayerPicture(player: player, side: disc) }
    }

    private func plan(first: Bool) -> some View {
        let name = library.plan ?? L("xbox_game_pass"), count = library.playable.count
        let short = name.hasPrefix("Game Pass ") ? String(name.dropFirst("Game Pass ".count)) : name // l10n-ignore
        return part(first: first, layout.narrow ? short : name) {
            note(XP(layout.narrow ? "xbox_cloud_games" : "xbox_cloud_playable", count, groupedNumber(count)))
        } mark: { mark(Symbols.plan) }
    }

    @ViewBuilder private var hours: some View {
        if let time = library.time {
            let low = !time.unlimited && time.leftMinutes < cloudLowMinutes
            let title = time.unlimited ? L(layout.narrow ? "xbox_cloud_hours_free_short" : "xbox_cloud_hours_free")
                // The words have no room there: "0 h 0 min" in the warning's colour
                : layout.narrow ? xboxTime(time.leftMinutes) : time.leftMinutes <= 0 ? L("xbox_cloud_hours_none") : L("xbox_cloud_hours_left", xboxTime(time.leftMinutes))
            part(first: false, title, color: low ? colors.status.warn : colors.text) {
                if let renewal = cloudRenewal(time, narrow: layout.narrow) { note(L(renewal)) }
            } mark: {
                if time.unlimited { mark(Symbols.cloud) } else { CloudTimeRing(time: time, low: low).frame(width: stage.px(disc), height: stage.px(disc)) }
            }
        }
    }

    private func part(first: Bool, _ title: String, color: RGBA? = nil, @ViewBuilder note: () -> some View, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 0) {
            if !first {
                Rectangle().fill(colors.text.opacity(0.15).color).frame(width: stage.px(1.5), height: stage.px(52)).padding(.horizontal, stage.px(layout.stripRows ? 8 : small ? 18 : 28))
            }
            HStack(spacing: stage.px(small ? 14 : 20)) {
                mark()
                VStack(alignment: .leading, spacing: stage.px(4)) {
                    Text(title).font(DelosFonts.figtree(stage.tpx(small ? 25 : 28), .semibold)).monospacedDigit().foregroundStyle((color ?? colors.text).color).lineLimit(1).minimumScaleFactor(0.75)
                    note()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(small ? 22 : 24))).monospacedDigit().foregroundStyle(colors.text2.color).lineLimit(1).minimumScaleFactor(0.75)
    }

    private func mark(_ icon: String) -> some View {
        Circle().fill(colors.fill.opacity(colors.dark ? 0.34 : 0.14).color)
            .overlay { SymbolView(symbol: icon, size: disc / 2, color: colors.accentText, filled: true) }
            .frame(width: stage.px(disc), height: stage.px(disc))
    }
}

/// How much of the month's hours is left, as a ring (`TimeRing`).
struct CloudTimeRing: View {
    let time: CloudTime
    let low: Bool
    @Environment(\.delosColors) private var colors

    var body: some View {
        GeometryReader { proxy in
            let line = proxy.size.width * 0.1, warn = colors.status.warn
            ZStack {
                Circle().inset(by: line / 2).stroke((low ? warn.opacity(0.4) : colors.text.opacity(0.16)).color, lineWidth: line)
                if let total = time.totalMinutes, total > 0, time.leftMinutes > 0 {
                    Circle().inset(by: line / 2).trim(from: 0, to: min(Double(time.leftMinutes) / Double(total), 1)).rotation(.degrees(-90))
                        .stroke((low ? warn : colors.accent).color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                }
            }
        }
    }
}

/// One of the round buttons or pills at the tabs' end (`CloudTool`). `on`: it is switched on; `count`: a number at its corner.
struct CloudTool: View {
    let icon: String
    let label: String
    var on = false
    var words = false
    var count = 0
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(12)) {
            SymbolView(symbol: icon, size: 30, color: on ? colors.accentText : colors.text, filled: on && !words)
            if words { Text(label).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(colors.text.color).lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, words ? stage.px(24) : 0)
        .frame(width: words ? nil : stage.px(60), height: stage.px(60))
        .background { GlassShape(Capsule(), tint: colors.surface).overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
        .background { RestShadow(focused: focused) }
        .overlay(alignment: .topTrailing) {
            if count > 0 {
                Text("\(count)").font(DelosFonts.figtree(stage.tpx(20), .bold)).foregroundStyle(colors.onFill.color)
                    .frame(width: stage.px(30), height: stage.px(30))
                    .background(Circle().fill(colors.fill.color))
                    .offset(x: stage.px(6), y: -stage.px(6))
            }
        }
        .focusLook(focused, scale: FocusSpacing.pillScale, ring: 4, glowBlur: 26, glowY: 8, glowSpread: -8, gap: 3)
        // A finger's target is 44 points; the row keeps the button's own size
        .padding(stage.px(8.5)).contentShape(Capsule()).padding(-stage.px(8.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(count > 0 ? "\(count)" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
