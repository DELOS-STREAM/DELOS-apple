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

/// The PC in the side menu's header: its name and live state.
struct SidePC: Equatable {
    let name: String
    let state: SidePCState
}

/// The side menu's header (prototype A, "Status card"): the profile's avatar and name, under the name the PC with its live
/// dot and state (or "Not connected"), then a card in the stat-block language of the home screen with the profile's whole
/// streaming time and its last stream, and the rule above the rows.
struct SideMenuHeader: View {
    let profile: Profile?
    let pc: SidePC?
    let playtime: Playtime
    @Environment(\.duo) private var duo
    /// The two values stand one under the other: kept while the menu is open, so nothing jumps out of the card as it unfolds.
    @State private var stacked: Bool?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let texts = PlaytimeTexts(playtime)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(20)) {
                if let profile { AvatarBadge(avatar: .of(profile.avatar), size: 72, iconSize: 40) }
                VStack(alignment: .leading, spacing: stage.px(6)) {
                    Text(profile?.name ?? "DELOS")
                        .font(DelosFonts.unbounded(stage.tpx(28)))
                        .foregroundStyle(colors.text.color)
                        .lineLimit(1)
                    pcLine
                }
            }
            .duoTravel("who")
            .padding(.horizontal, stage.px(12))
            Group {
                if duo == nil { besides(texts) } else {
                    // The closed iPhone Duo has no room for both beside each other in every language
                    if stacked == true { stack(texts) } else {
                        ViewThatFits(in: .horizontal) {
                            besides(texts)
                            stack(texts).onAppear { stacked = true }
                        }
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.vertical, stage.px(18))
            .padding(.horizontal, stage.px(24))
            .frame(maxWidth: .infinity, alignment: .leading)
            .duoInk()
            .background {
                let shape = RoundedRectangle(cornerRadius: stage.px(24), style: .continuous)
                DuoSurface { shape.fill(colors.surface.color).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
            }
            .duoTravel("playtime", surface: true)
            .padding(.horizontal, stage.px(12))
            .padding(.top, stage.px(22))
            .padding(.bottom, stage.px(24))
            DuoSurface { Rectangle().fill(colors.line.color) }.frame(height: stage.px(1)).duoTravel("line")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, stage.px(14))
        .accessibilityElement(children: .combine)
    }

    private func stack(_ texts: PlaytimeTexts) -> some View {
        VStack(alignment: .leading, spacing: stage.px(20)) { time(texts); last(texts) }
    }

    private func besides(_ texts: PlaytimeTexts) -> some View {
        HStack(spacing: stage.px(28)) {
            time(texts)
            StatDivider()
            last(texts)
        }
    }

    private func time(_ texts: PlaytimeTexts) -> some View {
        VStack(alignment: .leading, spacing: stage.px(6)) {
            Eyebrow(text: texts.eyebrowTime, color: colors.accentText)
            HStack(alignment: .firstTextBaseline, spacing: stage.px(8)) {
                Text(texts.full.number)
                    .font(DelosFonts.figtree(stage.tpx(31), .bold).monospacedDigit())
                    .foregroundStyle(colors.text.color)
                Text(texts.full.unit)
                    .font(DelosFonts.figtree(stage.tpx(21), .semibold))
                    .foregroundStyle(colors.text2.color)
            }
            .frame(height: stage.tpx(StatLines.value))
        }
    }

    private func last(_ texts: PlaytimeTexts) -> some View {
        VStack(alignment: .leading, spacing: stage.px(6)) {
            Eyebrow(text: texts.eyebrowLast, color: colors.text3)
            Text(texts.last)
                .font(DelosFonts.figtree(stage.tpx(24), .semibold).monospacedDigit())
                .foregroundStyle(colors.text2.color)
                .frame(height: stage.tpx(StatLines.value))
        }
    }

    /// The width the stat card needs for its texts on one line at their full size, stage pixels from the card's outer edges
    /// (its margin included): the side menu widens to it (``SideMenuStyle/width(need:stageWidth:)``) instead of shrinking the
    /// streaming time (Android `SideMenuHeader.kt · sideMenuHeaderNeed`).
    static func need(_ playtime: Playtime, stage: Stage) -> Double {
        let texts = PlaytimeTexts(playtime)
        let k = max(stage.scale, 0.0001)
        func w(_ text: String, _ size: Double, _ weight: Double, tracking: Double = 0) -> Double {
            let points = Double(stage.tpx(size))
            return (Double(DelosFonts.width(text, DelosFonts.figtreeFont(points, weight: weight))) + points * tracking * Double(text.count)) / k
        }
        let time = max(w(texts.eyebrowTime, 14, 700, tracking: 0.16), w(texts.full.number, 31, 700) + 8 + w(texts.full.unit, 21, 600))
        let last = max(w(texts.eyebrowLast, 14, 700, tracking: 0.16), w(texts.last, 24, 600))
        // margin 12 + padding 24 on each side, the two gaps of 28 around the 2 px divider; +1 for rounding
        return 2 * (12 + 24) + time + 28 + 2 + 28 + last + 1
    }

    /// The PC's dot, name and state, or "Not connected".
    @ViewBuilder private var pcLine: some View {
        if let pc {
            HStack(spacing: stage.px(12)) {
                SidePCDot(state: pc.state)
                Text(pc.name)
                    .foregroundStyle(colors.text2.color)
                    .layoutPriority(-1)
                Text("·")
                    .foregroundStyle(colors.text3.color)
                Text(pc.state.label)
                    .foregroundStyle(colors.text3.color)
            }
            .font(DelosFonts.figtree(stage.tpx(22)))
            .lineLimit(1)
        } else {
            Text(L("shell_side_not_connected"))
                .font(DelosFonts.figtree(stage.tpx(22)))
                .foregroundStyle(colors.text3.color)
                .lineLimit(1)
        }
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
