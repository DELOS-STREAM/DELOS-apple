#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import SwiftUI

/// "11 h 20 min", under an hour "42 min".
func xboxTime(_ minutes: Int) -> String { minutes < 60 ? L("xbox_time_minutes", minutes) : L("xbox_time", minutes / 60, minutes % 60) }

/// How large the account's readings are: their figure, their mark and the gaps (`XboxAccountCircle.kt · FigureSize`).
private enum XboxFigureSize: CaseIterable {
    case full, tight
    /// One small line each, one under the other, without captions: where the figures do not fit beside the name.
    case lines

    var text: Double { switch self { case .full: 40; case .tight: 30; case .lines: 22 } }
    var mark: Double { switch self { case .full: 36; case .tight: 30; case .lines: 26 } }
    var icon: Double { switch self { case .full: 38; case .tight: 32; case .lines: 26 } }
    var gap: Double { switch self { case .full: 14; case .tight: 10; case .lines: 8 } }
    var before: Double { self == .full ? 72 : 42 }
    var between: Double { switch self { case .full: 64; case .tight: 28; case .lines: 0 } }
}

/// The player on the XBOX side's cloud half (owner, 2026-12-28; prototype `xbox-row-proto`; `XboxAccountCircle.kt`): his picture is the circle, exactly
/// where a single console would stand, with the shared focus of a circle. With Game Pass his Gamerscore and the month's hours stand at its sides, or
/// after the name where the labels stand beside the circles. Without it, or while that is not known, the name with its Gamerscore and two plain lines
/// say so. Only what the service gave is shown.
struct XboxAccountCircle: View {
    let plan: StartPlan
    let player: XboxPlayer
    let focus: FocusModel
    let moves: [FocusDirection: AnyHashable]
    let onOpen: @MainActor () -> Void
    @Environment(\.stage) private var stage
    @Environment(\.rowReach) private var reach

    /// A stage narrower than this starts with the smaller figures.
    private static let tightStage = 1200.0
    /// From the circle to a reading at its side, under-label layouts.
    private static let sideAir = 72.0
    /// The readings enter together, in the place after the circle's.
    private static let readingsPlace = 2

    var body: some View {
        let side = plan.fit.side, active = player.pass == .active
        // The column's own width: a compact stage's row reaches over its margins to the bar's edges
        let whole = reach.width > 0 ? reach.width : stage.width
        let room = whole - CircleRowLayout.logoStart(safeLeft: stage.safe.leading, side: side) - StatusBarLayout.edge(safe: stage.safe.trailing)
        let sizes: [XboxFigureSize] = stage.width < Self.tightStage ? [.tight, .lines] : XboxFigureSize.allCases
        if plan.fit.beside {
            let texts = room - side - CircleRowLayout.labelGap(side)
            let size = sizes.first { side + CircleRowLayout.labelGap(side) + nameWidth + readingsWidth($0) <= room } ?? .lines
            HStack(spacing: stage.px(size.before)) {
                circle(width: active ? min(texts, CircleRowLayout.besideText) : texts)
                if active {
                    let layout = size == .lines ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: stage.px(size.between)))
                    layout { score(size, .center); hours(size, .center) }.fixedSize().staggerEntrance(index: Self.readingsPlace)
                }
            }
        } else {
            let half = whole / 2 - side / 2 - Self.sideAir - StatusBarLayout.edge(safe: max(stage.safe.leading, stage.safe.trailing))
            let size = sizes.first { max(scoreWidth($0), hoursWidth($0)) <= half } ?? .lines
            circle(width: room)
                .overlay(alignment: .top) {
                    // The Gamerscore ends before the circle, the hours begin after it: each keeps its side when the other is not known
                    if active {
                        HStack(spacing: stage.px(side + 2 * Self.sideAir)) {
                            score(size, .trailing).frame(width: stage.px(600), alignment: .trailing)
                            hours(size, .leading).frame(width: stage.px(600), alignment: .leading)
                        }
                        .frame(height: stage.px(side))
                        .staggerEntrance(index: Self.readingsPlace)
                    }
                }
        }
    }

    private func circle(width: Double) -> some View {
        let side = plan.fit.side
        return FocusItem(id: XboxStartFocus.card, model: focus, moves: moves, action: onOpen) { focused in
            CircleItem(icon: Symbols.person, label: name, element: "xbox-account", width: plan.item(in: 1), labelGap: CircleRowLayout.labelGap(side),
                       beside: plan.fit.beside, scale: plan.scale, face: AnyView(XboxPlayerPicture(player: player, side: side)),
                       text: AnyView(AccountText(name: name, player: player, beside: plan.fit.beside, width: width,
                                                 item: max(plan.item(in: 1) ?? CircleRowLayout.itemWidth, side), lit: focused)), focused: focused)
        }
        .glideRingHost(focusScale: CircleRowLayout.focusScale, ring: CircleRowLayout.ring, gap: CircleRowLayout.ringGap)
        .staggerEntrance(index: 1)
    }

    private var name: String { player.title ?? L("xbox_account") }

    // MARK: Readings

    @ViewBuilder private func score(_ size: XboxFigureSize, _ align: HorizontalAlignment) -> some View {
        if let score = player.gamerscore { XboxReading(text: groupedNumber(score), caption: "Gamerscore", size: size, align: align) { XboxScoreMark(size: size.mark) } } else { Color.clear.frame(width: 0, height: 0) }
    }

    @ViewBuilder private func hours(_ size: XboxFigureSize, _ align: HorizontalAlignment) -> some View {
        if let time = player.playtime {
            XboxReading(text: xboxTime(time.left), caption: L("xbox_settings_hours"), size: size, align: align) { XboxTimer(size: size.icon) }
        } else { Color.clear.frame(width: 0, height: 0) }
    }

    /// The widths as drawn (stage px), for the largest figures that fit.
    private var nameWidth: Double {
        let texts = max(measure(name, 28, weight: 600), measure(player.tag ?? "", 22, weight: 400), measure(player.plan ?? player.pass.title, 22, weight: 400))
        return min(texts, CircleRowLayout.besideText)
    }
    private func figureWidth(_ text: String, _ size: XboxFigureSize, _ mark: Double) -> Double {
        stage.textStagePx(mark) + size.gap + (size == .lines ? measure(text, size.text, weight: 600) : Double(DelosFonts.width(text, DelosFonts.unboundedFont(stage.tpx(size.text)))) / stage.scale)
    }
    private func scoreWidth(_ size: XboxFigureSize) -> Double {
        player.gamerscore.map { max(figureWidth(groupedNumber($0), size, size.mark), size == .lines ? 0 : measure("Gamerscore", 22, weight: 400)) } ?? 0
    }
    private func hoursWidth(_ size: XboxFigureSize) -> Double {
        player.playtime.map { max(figureWidth(xboxTime($0.left), size, size.icon), size == .lines ? 0 : measure(L("xbox_settings_hours"), 22, weight: 400)) } ?? 0
    }
    private func readingsWidth(_ size: XboxFigureSize) -> Double {
        guard player.pass == .active else { return 0 }
        let widths = [scoreWidth(size), hoursWidth(size)].filter { $0 > 0 }
        guard !widths.isEmpty else { return 0 }
        return size.before + (size == .lines ? widths.max()! : widths.reduce(0, +) + size.between * Double(widths.count - 1))
    }
    private func measure(_ text: String, _ size: Double, weight: Double) -> Double {
        Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(size), weight: weight))) / stage.scale
    }
}

/// The real name with the gamertag under it, or the gamertag alone (owner, 2026-12-29), and the plan, or, without a known Game Pass, with the Gamerscore after it and the two lines that say what is known.
private struct AccountText: View {
    let name: String
    let player: XboxPlayer
    let beside: Bool
    let width: Double
    let item: Double
    let lit: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let line = DelosFonts.figtree(stage.tpx(22))
        let texts = VStack(alignment: beside ? .leading : .center, spacing: stage.px(8)) {
            if player.pass == .active {
                label(colors)
                // Never cut: beside the circles the readings make room for it, under it both sides are free
                VStack(alignment: beside ? .leading : .center, spacing: 0) {
                    if let tag = player.tag { Text(tag).font(line).foregroundStyle(colors.text3.color).lineLimit(1) }
                    Text(player.plan ?? player.pass.title).font(line).foregroundStyle(colors.text3.color).lineLimit(1).fixedSize()
                }
            } else {
                HStack(spacing: 0) {
                    label(colors)
                    if let score = player.gamerscore {
                        XboxFigure(text: groupedNumber(score), size: .lines) { XboxScoreMark(size: XboxFigureSize.lines.mark) }
                            .padding(.leading, stage.px(18))
                            .transition(.opacity)
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: Motion.fade / 1000), value: player.gamerscore)
                VStack(alignment: beside ? .leading : .center, spacing: 0) {
                    // Under a real name the gamertag shares the line, so the row stays as high
                    HStack(spacing: 0) {
                        if let tag = player.tag { Text("\(tag) · ").font(line).foregroundStyle(colors.text3.color).lineLimit(1) }
                        Text(player.pass.title).font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(colors.text.color).lineLimit(1).layoutPriority(1)
                    }
                    Text(player.pass.note).font(line).foregroundStyle(colors.text3.color)
                        .multilineTextAlignment(beside ? .leading : .center).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if beside {
            CappedWidth(max: stage.px(width)) { texts }
        } else {
            texts.frame(width: stage.px(max(width, 0))).frame(width: stage.px(item))
        }
    }

    /// A circle's label: quiet until the circle has the focus.
    private func label(_ colors: DelosColors) -> some View {
        Text(name).font(DelosFonts.figtree(stage.tpx(28), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
            .opacity(lit ? 1 : 0.55)
            .animation(reduced ? nil : Motion.out(Motion.focus), value: lit)
    }
}

private struct XboxReading<Mark: View>: View {
    let text: String
    let caption: String
    let size: XboxFigureSize
    let align: HorizontalAlignment
    @ViewBuilder let mark: () -> Mark
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if size == .lines { XboxFigure(text: text, size: size, mark: mark) } else {
            VStack(alignment: align, spacing: stage.px(8)) {
                XboxFigure(text: text, size: size, mark: mark)
                Text(caption).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text3.color).lineLimit(1).fixedSize()
            }
        }
    }
}

/// A reading's figure after its mark: large in the title's face, a small line's in the text's.
private struct XboxFigure<Mark: View>: View {
    let text: String
    let size: XboxFigureSize
    @ViewBuilder let mark: () -> Mark
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(size.gap)) {
            mark()
            Text(text)
                .font((size == .lines ? DelosFonts.figtree(stage.tpx(size.text), .semibold) : DelosFonts.unbounded(stage.tpx(size.text))).monospacedDigit())
                .tracking(size == .lines ? 0 : -stage.tpx(size.text) * 0.02)
                .foregroundStyle(colors.text.color).lineLimit(1).fixedSize()
        }
    }
}

private struct XboxTimer: View {
    let size: Double
    @Environment(\.delosColors) private var colors
    var body: some View { SymbolView(symbol: Symbols.timer, size: size, color: colors.accentText, filled: true) }
}
#endif

#if DELOS_XBOX
import DelosXbox
import SwiftUI

/// A whole number with the app language's own grouping: 48 250.
func groupedNumber(_ value: Int) -> String { value.formatted(.number.grouping(.automatic)) }

/// Gamerscore's mark: a "G" on a small disc, which grows with the text. The letter keeps its share of the disc, also under the smallest text size, and
/// stands in its middle by its ink.
struct XboxScoreMark: View {
    let size: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The letter's size as a share of the disc: its ink is a little over half as high.
    private static let letter = 0.68

    var body: some View {
        let disc = stage.tpx(size), em = disc * Self.letter, ink = colors.onAccent.color, fill = colors.accent.color
        Canvas { context, size in
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(fill))
            let letter = context.resolve(Text(verbatim: "G").font(DelosFonts.unbounded(em, .bold)).foregroundStyle(ink))
            // The ink of the bold G in Unbounded, in ems: 0.038 to 0.91 across, -0.016 to 0.766 over the baseline
            context.draw(letter, at: CGPoint(x: size.width / 2 - em * 0.474, y: size.height / 2 + em * 0.375 - letter.firstBaseline(in: CGSize(width: 1000, height: 1000))), anchor: .topLeading)
        }
        .frame(width: disc, height: disc)
        .accessibilityHidden(true)
    }
}

/// The player's picture, or a person's outline where the account has none, in a circle [side] stage px across; what comes later fades over what was
/// there.
struct XboxPlayerPicture: View {
    let player: XboxPlayer?
    let side: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            Circle().fill(colors.fill.opacity(0.4).color)
            if let picture = player?.picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFill().transition(.opacity)
            } else {
                SymbolView(symbol: Symbols.person, size: side / 2, color: colors.accentText, filled: true).transition(.opacity)
            }
        }
        .frame(width: stage.px(side), height: stage.px(side))
        .clipShape(Circle())
        .animation(.easeOut(duration: Motion.fade / 1000), value: player?.picture != nil)
    }
}
#endif
