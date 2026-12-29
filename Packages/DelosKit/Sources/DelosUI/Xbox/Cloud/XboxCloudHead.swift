#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import SwiftUI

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
        let gap = stage.px(small ? 24 : 40)
        Group {
            if layout.stripRows {
                // iPhone Duo's narrow display: the player over his plan and time
                VStack(spacing: stage.px(16)) {
                    HStack(spacing: gap) { who }
                    HStack(spacing: gap) { plan; hours }
                }
            } else {
                HStack(spacing: gap) { who; plan; hours }
            }
        }
        .frame(width: stage.px(layout.width), height: stage.px(layout.stripHeight))
        .accessibilityElement(children: .combine)
    }

    private var who: some View {
        part(player.title ?? L("xbox_account")) {
            // The gamertag under the real name, and the Gamerscore where the line has room for it whole
            ViewThatFits(in: .horizontal) {
                HStack(spacing: stage.px(18)) {
                    if let tag = player.tag { note(tag).fixedSize() }
                    if let score = player.gamerscore {
                        HStack(spacing: stage.px(8)) {
                            XboxScoreMark(size: 26)
                            note(groupedNumber(score)).fixedSize()
                        }
                    }
                }
                if let tag = player.tag { note(tag) }
            }
        } mark: { XboxPlayerPicture(player: player, side: disc) }
    }

    private var plan: some View {
        let name = library.plan ?? L("xbox_game_pass"), count = library.playable.count
        let short = name.hasPrefix("Game Pass ") ? String(name.dropFirst("Game Pass ".count)) : name // l10n-ignore
        let games = XP("xbox_cloud_games", count, groupedNumber(count)), playable = XP("xbox_cloud_playable", count, groupedNumber(count))
        // The best picture the plan gives from the cloud; the player's own console has nothing to do with it
        let picture = XboxPlanPicture.of(library.plan).map { L("xbox_cloud_up_to", "\($0.lines)p") }
        let lines = (picture.map { ["\(playable) · \($0)", "\(games) · \($0)"] } ?? []) + [playable]
        return part(layout.narrow ? short : name) {
            // The longest that fits whole; a line is never cut while a shorter one says enough
            ViewThatFits(in: .horizontal) {
                ForEach(lines, id: \.self) { note($0).fixedSize() }
                note(games)
            }
        } mark: { mark(Symbols.plan) }
    }

    @ViewBuilder private var hours: some View {
        if let time = library.time {
            let low = !time.unlimited && time.leftMinutes < cloudLowMinutes
            let title = time.unlimited ? L(layout.narrow ? "xbox_cloud_hours_free_short" : "xbox_cloud_hours_free")
                // The words have no room there: "0 h 0 min" in the warning's colour
                : layout.narrow ? xboxTime(time.leftMinutes) : time.leftMinutes <= 0 ? L("xbox_cloud_hours_none") : L("xbox_cloud_hours_left", xboxTime(time.leftMinutes))
            part(title, color: low ? StatusColors.warnText(colors.dark) : colors.text) {
                if let renewal = cloudRenewal(time, narrow: layout.narrow) { note(L(renewal)) }
            } mark: {
                if time.unlimited { mark(Symbols.cloud) } else { CloudTimeRing(time: time, low: low).frame(width: stage.px(disc), height: stage.px(disc)) }
            }
        }
    }

    private func part(_ title: String, color: RGBA? = nil, @ViewBuilder note: () -> some View, @ViewBuilder mark: () -> some View) -> some View {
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
    /// What is used up of it.
    var track = 0.16
    @Environment(\.delosColors) private var colors

    var body: some View {
        GeometryReader { proxy in
            let line = proxy.size.width * 0.1, warn = StatusColors.warnText(colors.dark)
            ZStack {
                Circle().inset(by: line / 2).stroke((low ? warn.opacity(0.4) : colors.text.opacity(track)).color, lineWidth: line)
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
