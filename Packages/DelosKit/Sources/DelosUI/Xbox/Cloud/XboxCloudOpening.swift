#if DELOS_XBOX_CLOUD
import DelosXbox
import SwiftUI

extension CloudStep {
    var label: String {
        switch self {
        case .titles: L("xbox_cloud_step_titles")
        case .names: L("xbox_cloud_step_names")
        case .covers: L("xbox_cloud_step_covers")
        }
    }
}

/// The very first opening (`XboxCloudOpening.kt`): three real steps with their real counts round a ring, and what went wrong. Nothing here is a made-up
/// progress: a step without a count has none. Also what the page says when the account has nothing to play from the cloud.
struct XboxCloudOpening: View {
    static let first = "cloud-opening-first", back = "cloud-opening-back"

    let library: CloudLibrary
    let focus: FocusModel
    let onRetry: @MainActor () -> Void
    let onSignIn: @MainActor () -> Void
    let onBack: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    enum Face: Equatable {
        case works, signedOut, failed, noPlan, notHere, empty

        init(_ library: CloudLibrary) {
            self = switch library.access {
            case .noPlan: .noPlan
            case .notInCountry: .notHere
            default:
                library.failure == .signedOut ? .signedOut : library.failure != nil ? .failed
                    : library.opening == nil && library.access == .allowed && library.checkedAt != nil ? .empty : .works
            }
        }

        /// Its icon in the ring; nil: the step's own count.
        var icon: String? {
            switch self {
            case .works: nil
            case .signedOut: Symbols.accountCircle
            case .failed: Symbols.warning
            case .noPlan, .notHere, .empty: Symbols.plan
            }
        }
    }

    var body: some View {
        let layout = XboxCloudLayout(stage, hasRecent: false), face = Face(library), step = library.opening?.step ?? .titles
        VStack(spacing: stage.px(layout.flat || layout.narrow ? 18 : 30)) {
            CloudOrbit(library: library, side: layout.flat ? 250 : 330, ended: offline && face == .failed ? Symbols.wifiOff : face.icon)
            VStack(spacing: stage.px(10)) {
                Text(title(face, step)).font(DelosFonts.unbounded(stage.tpx(layout.flat ? 34 : 40), .semibold)).foregroundStyle(colors.text.color)
                // Its line is kept, so the ring does not move from step to step
                Text(note(face, step) ?? " ").font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, stage.px(layout.stripRows ? Duo.margin : 48))
            if face == .works || face == .failed { steps(step, failed: face == .failed, stacked: layout.narrow) }
            if face != .works {
                let buttons = Group {
                    FocusItem(id: Self.first, model: focus, action: face == .signedOut ? onSignIn : onRetry) { focused in
                        PillButton(label: L(face == .signedOut ? "xbox_problem_sign_in_action" : "stream_result_try_again"),
                                   icon: face == .signedOut ? Symbols.accountCircle : Symbols.refresh, primary: true, focused: focused)
                    }
                    FocusItem(id: Self.back, model: focus, clickCue: .back, action: onBack) { PillButton(label: L("shell_hint_back"), icon: Symbols.arrowBack, focused: $0) }
                }
                Group { if layout.stripRows { FocusColumn(gap: 24) { buttons } } else { FocusRow(gap: 24) { buttons } } }
                    .padding(.top, stage.px(max(FocusSpacing.pillLineGap - (layout.flat || layout.narrow ? 18 : 30), 0)))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentAreaPadding()
        .duoClearOfRail()
        .onChange(of: face, initial: true) { _, now in if now != .works { focus.focus(Self.first) } }
    }

    /// Only a missing network is one.
    private var offline: Bool { library.failure == .noNetwork }

    private func title(_ face: Face, _ step: CloudStep) -> String {
        switch face {
        case .works: step.label
        case .signedOut: L("xbox_problem_sign_in_title")
        case .failed: L(offline ? "xbox_cloud_failed" : "xbox_sign_in_failed_title")
        case .noPlan: L("xbox_plan_none")
        case .notHere: L("xbox_cloud_not_here")
        case .empty: L("xbox_cloud_no_games")
        }
    }

    private func note(_ face: Face, _ step: CloudStep) -> String? {
        switch face {
        case .works: step == .titles ? L("xbox_cloud_asking") : nil
        case .signedOut: L("xbox_problem_sign_in")
        case .failed: L("xbox_sign_in_failed")
        case .noPlan: L("xbox_plan_none_note")
        case .notHere: L("xbox_cloud_not_here_note")
        case .empty: L("xbox_cloud_no_games_note")
        }
    }

    private func steps(_ now: CloudStep, failed: Bool, stacked: Bool) -> some View {
        let all = CloudStep.allCases, at = all.firstIndex(of: now) ?? 0
        let arrange = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(12))) : AnyLayout(HStackLayout(spacing: stage.px(44)))
        return arrange {
            ForEach(Array(all.enumerated()), id: \.offset) { index, step in
                let done = index < at, on = index == at, ink = on ? colors.onFill : done ? colors.accentText : colors.text2
                HStack(spacing: stage.px(14)) {
                    ZStack {
                        if on { Circle().fill(colors.fill.color) } else { Circle().strokeBorder((done ? colors.accent : colors.line).color, lineWidth: stage.px(2)) }
                        if done || on && failed { SymbolView(symbol: done ? Symbols.check : Symbols.close, size: 26, color: ink) }
                        else { Text("\(index + 1)").font(DelosFonts.figtree(stage.tpx(22), .bold)).foregroundStyle(ink.color) }
                    }
                    .frame(width: stage.px(42), height: stage.px(42))
                    Text(step.label).font(DelosFonts.figtree(stage.tpx(24), .medium)).foregroundStyle((on ? colors.text : colors.text2).color).lineLimit(1)
                }
            }
        }
    }
}

/// The ring of the step's own count with the loader's moon on it, the count inside (`Orbit`). `ended`: the icon of why it goes no further.
private struct CloudOrbit: View {
    let library: CloudLibrary
    let side: Double
    let ended: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let opening = library.opening, total = opening?.total ?? 0
        let share = total > 0 ? min(Double(opening?.done ?? 0) / Double(total), 1) : 0
        ZStack {
            // Counted steps fill the ring; before the first count the ring turns
            // Apple TV and reduced motion turn nothing this large: their ring stands empty, the steps under it say what goes on
            if opening?.total == nil, ended == nil, !reduced, !LightLook.on {
                CloudTurningRing()
            } else {
                CloudShareRing(share: share, colors: colors, unit: stage.scale)
                    .animation(reduced ? nil : .easeOut(duration: Motion.fade / 1000), value: share)
            }
            ZStack {
                Circle().fill(RadialGradient(colors: [colors.fill.opacity(0.6).color, colors.fill.opacity(0).color], center: .center, startRadius: 0,
                                             endRadius: stage.px((side - 52) / 2)))
                    .background(GlassShape(Circle(), tint: colors.surface2, role: .badge))
                if ended != nil || opening?.total == nil {
                    SymbolView(symbol: ended ?? Symbols.cloud, size: 120, color: colors.accentText, filled: ended != Symbols.wifiOff)
                } else if let opening {
                    VStack(spacing: 0) {
                        Text(groupedNumber(opening.done)).font(DelosFonts.unbounded(stage.tpx(side * (opening.done >= 1000 ? 0.19 : 0.29)), .bold)).monospacedDigit()
                            .foregroundStyle(colors.text.color).lineLimit(1)
                        Text(XP("xbox_cloud_of", total, groupedNumber(total))).font(DelosFonts.figtree(stage.tpx(26), .medium)).foregroundStyle(colors.text2.color)
                    }
                }
            }
            .frame(width: stage.px(side - 52), height: stage.px(side - 52))
        }
        .frame(width: stage.px(side), height: stage.px(side))
    }
}

/// The large ring turns while there is nothing to count.
private struct CloudTurningRing: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TimelineView(.ambient()) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360, line = stage.px(6)
            ZStack {
                Circle().inset(by: line).stroke(colors.accent.opacity(0.25).color, lineWidth: line)
                Circle().inset(by: line).trim(from: 0, to: 100.0 / 360).stroke(colors.accent.color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(turn))
            }
        }
    }
}

private struct CloudShareRing: View, Animatable {
    var share: Double
    let colors: DelosColors
    let unit: Double

    nonisolated var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let line = 6 * unit, radius = proxy.size.width / 2 - line, angle = (share * 2 - 0.5) * Double.pi
            ZStack {
                Circle().inset(by: line).stroke(colors.text.opacity(0.14).color, lineWidth: line)
                if share > 0 {
                    Circle().inset(by: line).trim(from: 0, to: share).rotation(.degrees(-90))
                        .stroke(LinearGradient(colors: [colors.fill.color, colors.accent.color], startPoint: .bottomLeading, endPoint: .topTrailing),
                                style: StrokeStyle(lineWidth: line, lineCap: .round))
                    ZStack {
                        Circle().fill(colors.accent.opacity(0.25).color).frame(width: 42 * unit, height: 42 * unit)
                        Circle().fill(colors.accent.color).frame(width: 24 * unit, height: 24 * unit)
                    }
                    .position(x: proxy.size.width / 2 + radius * cos(angle), y: proxy.size.height / 2 + radius * sin(angle))
                }
            }
        }
    }
}
#endif
