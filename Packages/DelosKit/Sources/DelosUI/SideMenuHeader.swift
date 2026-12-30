import DelosData
import DelosHost
import SwiftUI

/// The live state of the PC whose library is open, as the side menu's header shows it: a dot and a word.
enum SidePCState: Equatable, Sendable {
    case online, streaming, connecting, asleep, offline

    /// The state of a PC that is [reachability], runs a game ([running]) and is being connected to ([connecting]); one
    /// that is not online is asleep when it can be woken ([canWake]: its MAC address is known). Not known yet (the first
    /// answer has not come) counts as connecting.
    static func of(reachability: HostRecord.Reachability, running: Bool, connecting: Bool, canWake: Bool) -> SidePCState {
        if connecting { return .connecting }
        switch reachability {
        case .online: return running ? .streaming : .online
        case .unknown: return .connecting
        case .offline: return canWake ? .asleep : .offline
        }
    }

    static func of(_ host: HostRecord, connecting: Bool) -> SidePCState {
        of(reachability: host.reachability, running: host.runningAppID != 0, connecting: connecting, canWake: host.macAddress != nil)
    }

    var label: String {
        switch self {
        case .online: L("devices_status_online")
        case .streaming: L("shell_side_pc_streaming")
        case .connecting: L("shell_side_pc_connecting")
        case .asleep: L("devices_status_asleep")
        case .offline: L("devices_status_offline")
        }
    }
}

/// The line under the header's name: [text], with a [state] its live dot before it, and what the dot means after it ([label]) where [text] does
/// not say it (Android `SideLine`).
struct SideLine: Equatable {
    let text: String
    var state: SidePCState?
    var label: String?

    /// The open PC's line: its [name] and live [state], or that none is connected.
    static func pc(_ name: String?, _ state: SidePCState) -> SideLine {
        name.map { SideLine(text: $0, state: state, label: state.label) } ?? SideLine(text: L("shell_side_not_connected"))
    }
}

/// The card's first reading: an accent [eyebrow] over its amount, each number large with its smaller unit after it.
struct SideLead: Equatable {
    let eyebrow: String
    let amount: [PlaytimeTexts.Parts]
}

/// The card's second reading: a quiet [eyebrow] over a line of text, which a [mark] may stand before, ``SideStats/mark`` stage px large.
struct SideAside {
    let eyebrow: String
    let text: String
    var mark: AnyView?
}

/// What the header's card says: two readings with the divider between them, one alone without it, or no card at all (Android `SideStats`).
struct SideStats {
    var lead: SideLead?
    var aside: SideAside?

    static let mark = 22.0
    /// Between a number and its unit and after the mark, between two amounts of one reading, on each side of the divider: stage px.
    static let unitGap = 8.0, amountGap = 12.0, dividerGap = 28.0
    /// The card's air: at its sides, over the capitals and under the values (about 28 to the eye on both), and between an eyebrow and its value: stage px.
    static let side = 30.0, bottom = 24.0, readingGap = 14.0

    /// The padding over an eyebrow on [stage]: about 28 to its capitals as drawn, which rise out of their line where the smallest text size raises them (``Eyebrow``).
    static func top(_ stage: Stage) -> Double { 29.5 - (StatLines.eyebrow / 2 + 14 * 0.35) + 0.7 * stage.textStagePx(14) }

    /// The profile's whole streaming time and its last stream: the card of the PC and PlayStation sides.
    static func playtime(_ playtime: Playtime) -> SideStats {
        let texts = PlaytimeTexts(playtime)
        return SideStats(lead: SideLead(eyebrow: texts.eyebrowTime, amount: [texts.full]), aside: SideAside(eyebrow: texts.eyebrowLast, text: texts.last))
    }

    /// Which readings there are: one that comes while the menu is open opens its room.
    var shape: [Bool] { [lead != nil, aside != nil] }

    /// The width the card needs for its texts on one line at their full size, stage pixels from the card's outer edges (its margin included):
    /// the side menu widens to it (``SideMenuStyle/width(need:stageWidth:)``) instead of shrinking a reading (Android
    /// `SideMenuHeader.kt · sideMenuHeaderNeed`). 0 without a card.
    @MainActor func need(_ stage: Stage) -> Double {
        let k = max(stage.scale, 0.0001)
        func w(_ text: String, _ size: Double, _ weight: Double, tracking: Double = 0) -> Double {
            let points = Double(stage.tpx(size))
            return (Double(DelosFonts.width(text, DelosFonts.figtreeFont(points, weight: weight))) + points * tracking * Double(text.count)) / k
        }
        let first = lead.map { lead in
            max(w(lead.eyebrow, 14, 700, tracking: 0.16),
                lead.amount.map { w($0.number, 31, 700) + Self.unitGap + w($0.unit, 21, 600) }.reduce(0, +) + Self.amountGap * Double(lead.amount.count - 1))
        }
        let second = aside.map { aside in
            max(w(aside.eyebrow, 14, 700, tracking: 0.16), w(aside.text, 24, 600) + (aside.mark == nil ? 0 : stage.textStagePx(Self.mark) + Self.unitGap))
        }
        if first == nil, second == nil { return 0 }
        // margin 12 + padding ``side`` on each side, the two gaps around the 2 px divider; +1 for rounding
        return 2 * (12 + Self.side) + (first ?? 0) + (first != nil && second != nil ? 2 * Self.dividerGap + 2 : 0) + (second ?? 0) + 1
    }
}

/// What the side menu's header says on a side (Android `SideMenuHeader`'s arguments).
struct SideHeader {
    /// The picture, 72 stage px.
    let avatar: AnyView
    let name: String
    let line: SideLine
    let stats: SideStats

    /// The PC and PlayStation sides': the [profile], the open PC and the profile's [playtime].
    @MainActor static func profile(_ profile: Profile?, pc: SideLine, playtime: Playtime = .none) -> SideHeader {
        SideHeader(avatar: AnyView(profile.map { AvatarBadge(avatar: .of($0.avatar), size: 72, iconSize: 40) }), name: profile?.name ?? "DELOS",
                   line: pc, stats: .playtime(playtime))
    }
}

/// The side menu's header on every side (prototype A, "Status card"): the picture and name, under the name a line with its live dot, then a card in
/// the stat-block language of the home screen with the side's two readings, and the rule above the rows.
struct SideMenuHeader: View {
    let header: SideHeader
    @Environment(\.duo) private var duo
    /// The two values stand one under the other: kept while the menu is open, so nothing jumps out of the card as it unfolds.
    @State private var stacked: Bool?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let stats = header.stats
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(20)) {
                header.avatar
                VStack(alignment: .leading, spacing: stage.px(6)) {
                    Text(header.name)
                        .font(DelosFonts.unbounded(stage.tpx(28)))
                        .foregroundStyle(colors.text.color)
                        .lineLimit(1)
                    line
                }
            }
            .duoTravel("who")
            .padding(.horizontal, stage.px(12))
            if stats.lead != nil || stats.aside != nil {
                card(stats).transition(reduced ? .identity : .opacity)
            }
            DuoSurface { Rectangle().fill(colors.line.color) }.frame(height: stage.px(1)).duoTravel("line").padding(.top, stage.px(28))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, stage.px(14))
        // A reading that comes later opens its room
        .animation(reduced ? nil : SideMenu.grows, value: stats.shape)
        .accessibilityElement(children: .combine)
    }

    private func card(_ stats: SideStats) -> some View {
        Group {
            if duo == nil { if tight(stats) { stack(stats) } else { besides(stats) } } else {
                // The closed iPhone Duo has no room for both beside each other in every language
                if stacked == true { stack(stats) } else {
                    ViewThatFits(in: .horizontal) {
                        besides(stats)
                        stack(stats).onAppear { stacked = true }
                    }
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.top, stage.px(SideStats.top(stage)))
        .padding(.bottom, stage.px(SideStats.bottom))
        .padding(.horizontal, stage.px(SideStats.side))
        .frame(maxWidth: .infinity, alignment: .leading)
        .duoInk()
        .background {
            let shape = RoundedRectangle(cornerRadius: stage.px(24), style: .continuous)
            DuoSurface { shape.fill(colors.surface.color).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
        }
        .duoTravel("playtime", surface: true)
        .padding(.horizontal, stage.px(12))
        .padding(.top, stage.px(28))
    }

    /// The box could not widen to the two values beside each other (a narrow window).
    private func tight(_ stats: SideStats) -> Bool {
        let need = stats.need(stage)
        return need + 2 * SideMenuStyle.padding > SideMenuStyle.frame(stage, need: need).width + 0.5
    }

    private func stack(_ stats: SideStats) -> some View {
        VStack(alignment: .leading, spacing: stage.px(SideStats.dividerGap)) { lead(stats); aside(stats) }
    }

    private func besides(_ stats: SideStats) -> some View {
        HStack(spacing: stage.px(SideStats.dividerGap)) {
            lead(stats)
            if stats.lead != nil, stats.aside != nil { StatDivider() }
            aside(stats)
        }
    }

    @ViewBuilder private func lead(_ stats: SideStats) -> some View {
        if let lead = stats.lead {
            VStack(alignment: .leading, spacing: stage.px(SideStats.readingGap)) {
                Eyebrow(text: lead.eyebrow, color: colors.accentText)
                HStack(alignment: .firstTextBaseline, spacing: stage.px(SideStats.amountGap)) {
                    ForEach(lead.amount.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: stage.px(SideStats.unitGap)) {
                            Text(lead.amount[i].number)
                                .font(DelosFonts.figtree(stage.tpx(31), .bold).monospacedDigit())
                                .foregroundStyle(colors.text.color)
                            Text(lead.amount[i].unit)
                                .font(DelosFonts.figtree(stage.tpx(21), .semibold))
                                .foregroundStyle(colors.text2.color)
                        }
                    }
                }
                .frame(height: stage.tpx(StatLines.value))
            }
        }
    }

    @ViewBuilder private func aside(_ stats: SideStats) -> some View {
        if let aside = stats.aside {
            VStack(alignment: .leading, spacing: stage.px(SideStats.readingGap)) {
                Eyebrow(text: aside.eyebrow, color: colors.text3)
                HStack(spacing: stage.px(SideStats.unitGap)) {
                    aside.mark
                    Text(aside.text)
                        .font(DelosFonts.figtree(stage.tpx(24), .semibold).monospacedDigit())
                        .foregroundStyle(colors.text2.color)
                }
                .frame(height: stage.tpx(StatLines.value))
            }
        }
    }

    /// The dot, the text and what the dot means; a line without a dot is quiet.
    private var line: some View {
        HStack(spacing: stage.px(12)) {
            if let state = header.line.state { SidePCDot(state: state) }
            Text(header.line.text)
                .foregroundStyle((header.line.state == nil ? colors.text3 : colors.text2).color)
                .layoutPriority(-1)
            if let label = header.line.label {
                Text("·")
                    .foregroundStyle(colors.text3.color)
                Text(label)
                    .foregroundStyle(colors.text3.color)
            }
        }
        .font(DelosFonts.figtree(stage.tpx(22)))
        .lineLimit(1)
    }
}

/// The 12 px dot of a PC's state: green with its glow while online, the main color with a slow pulse while it streams,
/// the second accent blinking while it connects, a ring while it sleeps, grey while offline. Reduced motion and the light look: no pulse.
struct SidePCDot: View {
    let state: SidePCState
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @State private var beat = false

    var body: some View {
        let size = stage.px(12)
        Group {
            switch state {
            case .online:
                Circle().fill(colors.status.online.color).modifier(DotGlow(color: colors.status.online.color, radius: stage.px(5)))
            case .streaming:
                Circle().fill(colors.accent.color).modifier(DotGlow(color: colors.accent.color, radius: stage.px(beat ? 1 : 6)))
                    .scaleEffect(beat ? 0.8 : 1)
            case .connecting:
                Circle().fill(colors.accent2.color).opacity(beat ? 0.25 : 1)
            case .asleep:
                Circle().strokeBorder(colors.text3.color, lineWidth: stage.px(2))
            case .offline:
                Circle().fill(colors.text3.color)
            }
        }
        .frame(width: size, height: size)
        .task(id: "\(state) \(reducedMotion)") {
            beat = false
            guard LightLook.loops(reduced: reducedMotion), state == .streaming || state == .connecting else { return }
            withAnimation(.easeInOut(duration: state == .streaming ? 0.8 : 0.5).repeatForever(autoreverses: true).atEffectPace()) { beat = true }
        }
    }
}
