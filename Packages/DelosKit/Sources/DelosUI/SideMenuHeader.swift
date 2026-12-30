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

/// The card's first reading: its amount, each number strong with its quieter unit after it, over a small [caption].
struct SideLead: Equatable {
    let caption: String
    let amount: [PlaytimeTexts.Parts]
}

/// The card's second reading: a short text over its [caption]; a [mark] may stand before it, ``SideStats/mark`` stage px large.
struct SideAside {
    let caption: String
    let text: String
    var mark: AnyView?
}

/// What the header's card says: two readings beside each other, one alone, or no card at all (Android `SideStats`).
struct SideStats {
    var lead: SideLead?
    var aside: SideAside?

    static let mark = 26.0
    /// Between a number and its unit, between two amounts of one reading, and after the mark: stage px.
    static let unitGap = 8.0, amountGap = 12.0, markGap = 10.0
    /// The card (owner, 2026-12-30, prototype `build/statistiky-1`, 1): its margin and air, between the two readings beside each other and one under the
    /// other, and between a value and its caption: stage px.
    static let margin = 12.0, side = 28.0, air = 22.0, readingsGap = 28.0, stackGap = 16.0, captionGap = 5.0
    /// The sizes of a value and its caption, and the heights of their lines as shares of them.
    static let value = 28.0, caption = 22.0, valueLine = 1.15, captionLine = 1.2

    /// The profile's whole streaming time and its last stream: the card of the PC and PlayStation sides.
    static func playtime(_ playtime: Playtime) -> SideStats {
        let texts = PlaytimeTexts(playtime)
        return SideStats(lead: SideLead(caption: L("playtime_eyebrow_time"), amount: [texts.full]), aside: SideAside(caption: L("playtime_eyebrow_last"), text: texts.last))
    }

    /// Which readings there are: one that comes while the menu is open opens its room.
    var shape: [Bool] { [lead != nil, aside != nil] }

    /// How wide the two readings are on one line each at their full size, stage px; 0 for one that is not there.
    @MainActor func widths(_ stage: Stage) -> (lead: Double, aside: Double) {
        let k = max(stage.scale, 0.0001)
        func w(_ text: String, _ size: Double, _ weight: Double) -> Double { Double(DelosFonts.width(text, DelosFonts.figtreeFont(Double(stage.tpx(size)), weight: weight))) / k }
        // One more for rounding
        let first = lead.map { lead in
            max(w(lead.caption, Self.caption, 400),
                lead.amount.map { w($0.number, Self.value, 600) + Self.unitGap + w($0.unit, Self.value, 500) }.reduce(0, +) + Self.amountGap * Double(lead.amount.count - 1)) + 1
        }
        let second = aside.map { aside in
            max(w(aside.caption, Self.caption, 400), w(aside.text, Self.value, 600) + (aside.mark == nil ? 0 : stage.textStagePx(Self.mark) + Self.markGap)) + 1
        }
        return (first ?? 0, second ?? 0)
    }

    /// The width the card needs for its readings beside each other at their full size, stage pixels from the card's outer edges (its margin included):
    /// the side menu widens to it (``SideMenuStyle/width(need:stageWidth:)``) instead of shrinking a reading (Android
    /// `SideMenuHeader.kt · sideMenuHeaderNeed`). 0 without a card.
    @MainActor func need(_ stage: Stage) -> Double {
        let (lead, aside) = widths(stage)
        if lead == 0, aside == 0 { return 0 }
        return 2 * (Self.margin + Self.side) + lead + (lead > 0 && aside > 0 ? Self.readingsGap : 0) + aside
    }

    /// How wide the first reading's column is in a card with [room] for both: half of it, as wide as its text where that is more, and never so wide that
    /// the second one would not fit. Nil: they do not fit beside each other and stand one under the other (Android `sideLeadColumn`).
    static func leadColumn(room: Double, lead: Double, aside: Double) -> Double? {
        let free = room - readingsGap
        return lead + aside > free ? nil : max(lead, min(free / 2, free - aside))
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

/// The side menu's header on every side (prototype A, "Status card"): the picture and name, under the name a line with its live dot, then a card
/// with the side's two readings, and the rule above the rows.
struct SideMenuHeader: View {
    let header: SideHeader
    @Environment(\.duo) private var duo
    /// On iPhone Duo the two readings stand one under the other: kept while the menu is open, so nothing jumps out of the card as it unfolds.
    @State private var stacked = false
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
        let column = column(stats), both = stats.lead != nil && stats.aside != nil, under = both && (column == nil || stacked)
        return Group {
            if under {
                VStack(alignment: .leading, spacing: stage.px(SideStats.stackGap)) { lead(stats); aside(stats) }
            } else {
                HStack(alignment: .top, spacing: stage.px(SideStats.readingsGap)) {
                    lead(stats).frame(width: column.map { stage.px($0) }, alignment: .leading)
                    aside(stats)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, stage.px(SideStats.air))
        .padding(.horizontal, stage.px(SideStats.side))
        .frame(maxWidth: .infinity, alignment: .leading)
        .duoInk()
        .background {
            let shape = RoundedRectangle(cornerRadius: stage.px(24), style: .continuous)
            DuoSurface { shape.fill(colors.surface.color).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
        }
        .duoTravel("playtime", surface: true)
        .padding(.horizontal, stage.px(SideStats.margin))
        .padding(.top, stage.px(24))
        .onChange(of: under, initial: true) { if duo != nil, under { stacked = true } }
    }

    /// The first reading's column in the box as it is now; nil with one reading, or where the two do not fit beside each other.
    private func column(_ stats: SideStats) -> Double? {
        guard stats.lead != nil, stats.aside != nil else { return nil }
        let (lead, aside) = stats.widths(stage)
        let room = SideMenuStyle.frame(stage, need: stats.need(stage)).width - 2 * (SideMenuStyle.sides(stage) + SideStats.margin + SideStats.side)
        return SideStats.leadColumn(room: room, lead: lead, aside: aside)
    }

    @ViewBuilder private func lead(_ stats: SideStats) -> some View {
        if let lead = stats.lead {
            reading(lead.caption) {
                HStack(alignment: .firstTextBaseline, spacing: stage.px(SideStats.amountGap)) {
                    ForEach(lead.amount.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: stage.px(SideStats.unitGap)) {
                            value(lead.amount[i].number)
                            Text(lead.amount[i].unit)
                                .font(DelosFonts.figtree(stage.tpx(SideStats.value), .medium))
                                .foregroundStyle(colors.text2.color)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func aside(_ stats: SideStats) -> some View {
        if let aside = stats.aside {
            reading(aside.caption) {
                HStack(spacing: stage.px(SideStats.markGap)) {
                    aside.mark
                    value(aside.text)
                }
            }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(SideStats.value), .semibold).monospacedDigit()).foregroundStyle(colors.text.color)
    }

    /// A value over its small, quiet [caption].
    private func reading(_ caption: String, @ViewBuilder _ value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: stage.px(SideStats.captionGap)) {
            value().frame(height: stage.tpx(SideStats.value) * SideStats.valueLine)
            Text(caption).font(DelosFonts.figtree(stage.tpx(SideStats.caption))).foregroundStyle(colors.text3.color)
                .frame(height: stage.tpx(SideStats.caption) * SideStats.captionLine)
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
