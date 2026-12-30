import DelosData
import DelosHost
import SwiftUI

// MARK: What the pairing screens show

/// The PCs on the pairing screen and their status lines (`PairPcScreen` of DELOS for Android). Status lines are string
/// names of the catalog.
enum PairList {
    /// Every known PC: found ones first (online before offline), paired ones after them, each group by name.
    static func shown(_ hosts: [HostRecord]) -> [HostRecord] {
        hosts.sorted {
            ($0.pin != nil ? 1 : 0, $0.reachability == .online ? 0 : 1, $0.name.lowercased())
                < ($1.pin != nil ? 1 : 0, $1.reachability == .online ? 0 : 1, $1.name.lowercased())
        }
    }

    /// The line under a PC on the pairing screen.
    static func status(_ host: HostRecord) -> String {
        let online = host.reachability == .online
        if host.pin != nil { return online ? "pairing_pc_paired_online" : "pairing_pc_paired_offline" }
        return online ? "pairing_pc_ready" : "pairing_pc_offline"
    }
}

/// What "Enter address" makes of the typed text.
enum AddressEntry: Equatable {
    case address(HostAddress)
    /// Nothing typed (`devices_address_required`).
    case empty
    /// Not an address (`devices_add_not_an_address`).
    case invalid

    init(_ text: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self = .empty
        } else if let typed = HostAddress.parse(text) {
            self = .address(typed.address())
        } else {
            self = .invalid
        }
    }
}

/// A one-time code from the PC's web UI (Android's `Otp`): its PIN and the passphrase it was made with.
public struct OneTimeCode: Hashable, Sendable {
    public let pin: String
    public let passphrase: String

    public init(pin: String, passphrase: String) {
        self.pin = pin
        self.passphrase = passphrase
    }

    static let pinLength = 4
    static let minPassphraseLength = 4
    static let maxPassphraseLength = 64

    /// What the dialog's two fields make of what was typed.
    enum Entry: Equatable {
        case code(OneTimeCode)
        /// The PIN is not four digits (`pairing_otp_pin_error`).
        case pinInvalid
        /// The passphrase is shorter than four characters (`pairing_otp_passphrase_error`).
        case passphraseTooShort

        init(pin: String, passphrase: String) {
            if pin.count != OneTimeCode.pinLength {
                self = .pinInvalid
            } else if passphrase.count < OneTimeCode.minPassphraseLength {
                self = .passphraseTooShort
            } else {
                self = .code(OneTimeCode(pin: pin, passphrase: passphrase))
            }
        }

        /// The string name of what is wrong; nil for a code.
        var errorKey: String? {
            switch self {
            case .code: nil
            case .pinInvalid: "pairing_otp_pin_error"
            case .passphraseTooShort: "pairing_otp_passphrase_error"
            }
        }
    }
}

/// Why a pairing did not happen (`PcSetup.PairFailure` of DELOS for Android, as far as it applies here).
enum PairFailure: Equatable {
    case offline, pinWrong, codeWrong, busy, gameRunning, notFound, unsupported, failed

    /// The failure of an attempt that ended with [outcome]; nil when it paired. [runningAppID] is the app the PC had
    /// running: a PC that refuses while an app runs wants it quit first. [oneTime]: the attempt used a one-time code, so a
    /// refused proof means the code or passphrase was wrong, not a PIN.
    init?(_ outcome: PairingOutcome, runningAppID: Int, oneTime: Bool = false) {
        switch outcome {
        case .paired: return nil
        case .pinWrong: self = oneTime ? .codeWrong : .pinWrong
        case .alreadyInProgress: self = .busy
        case .failed: self = runningAppID != 0 ? .gameRunning : .failed
        }
    }

    /// The failure of an attempt that threw [error].
    init(_ error: any Error) {
        switch error as? HostError {
        case .unreachable, .timedOut: self = .offline
        case .httpStatus(404): self = .unsupported
        default: self = .failed
        }
    }

    /// The string name of the message.
    var key: String {
        switch self {
        case .offline: "pairing_failed_offline"
        case .pinWrong: "pairing_failed_pin_wrong"
        case .codeWrong: "pairing_failed_code_wrong"
        case .busy: "pairing_failed_busy"
        case .gameRunning: "pairing_failed_game_running"
        case .notFound: "pairing_failed_not_found"
        case .unsupported: "pairing_failed_unsupported"
        case .failed: "pairing_failed"
        }
    }

    func text(pcName: String) -> String {
        self == .pinWrong || self == .codeWrong ? L(key) : L(key, pcName)
    }
}

extension Duo {
    /// The factor of the big circles above the fold of the clamshell; nil in every other pose.
    /// A low, wide area: the clamshell's upper half and the tent. A page stands side by side there instead of one part under the other.
    var low: Bool { pose == .clamshell || pose == .tent }

    /// The width of one of [count] big circles with its name, nil for its own, and the gap to the next one. The tent has the camera and the
    /// rounded corners at its sides: its circles stand closer; above the fold five stand in one row; the unfolded column has
    /// three in a row where two would not leave them all in sight. Upright they are larger, three in a row.
    func circles(_ count: Int) -> (item: Double?, gap: Double) {
        switch pose {
        case .tent: (CircleRowLayout.duoTentItem, CircleRowLayout.duoTentGap)
        case .tall: (CircleRowLayout.duoTallItem, CircleRowLayout.duoTallGap)
        case .clamshell where count == 4: (CircleRowLayout.duoLowFour, CircleRowLayout.duoGap)
        case .clamshell where count > 4: (CircleRowLayout.duoLowItem, CircleRowLayout.duoLowGap)
        case .open where unfolded && count > 4, .book where unfolded && count > 4: (nil, CircleRowLayout.duoOpenGap)
        // Three in a row closed too: the page stands whole, and its circles keep their places as the picture unfolds
        case .closed where count > 4, .open where count > 4, .book where count > 4: (CircleRowLayout.duoClosedItem, CircleRowLayout.duoClosedGap)
        default: (nil, CircleRowLayout.duoGap)
        }
    }

    var lowCircles: Double? {
        switch pose {
        case .clamshell: CircleRowLayout.duoLow / CircleRowLayout.bigCircle
        case .tent: CircleRowLayout.duoTent / CircleRowLayout.bigCircle
        case .closed, .open, .book: CircleRowLayout.duoBig / CircleRowLayout.bigCircle
        case .tall: CircleRowLayout.duoTall / CircleRowLayout.bigCircle
        }
    }

    /// From what stands over a row of circles [side] across to them: the focused one's reach and the focus air. 0 while the device is closed, whose
    /// closer rows are approved.
    func overCircles(_ side: Double) -> Double { unfolded ? (CircleRowLayout.reach(side) + FocusSpacing.air).rounded(.up) : 0 }

    /// ``overCircles(_:)`` of the big ones, [factor] of their size.
    func overBig(_ factor: Double = 1) -> Double { overCircles((lowCircles ?? 1) * factor * CircleRowLayout.bigCircle) }
}

// MARK: Screens

/// The numbers of ``CircleRow``, stage pixels.
enum CircleRowLayout {
    /// The focused circle's growth and the gliding ring (5 px wide, 5 px out, not scaled).
    static let focusScale = 1.16, ring = 5.0, ringGap = 5.0
    /// The gap between two circles (``FocusSpacing``): a focused 220 px circle grows by 17.6 a side and its ring reaches
    /// 10 beyond that, so two neighbours need 2 × 27.6 + 8 = 63.2.
    static let gap = 64.0
    /// How strong the name of a circle without the focus is: the same on every side (`CircleRowFit.kt · LABEL_REST`).
    static let labelRest = 0.55

    /// iPhone Duo (``CircleFlow``): the gap beside a big item, between two rows, and the sizes of the profile's five actions, which stand three and two
    /// beside the rail and in one row on the upright inner display. A clamshell's half is low: its big circles are ``duoLow``.
    static let duoGap = 48.0, duoRowGap = 40.0, duoSmall = 152.0, duoOpenSmall = 140.0, duoSmallItem = 184.0, duoSmallGap = 22.0, duoSmallLowGap = 18.0, duoLow = 150.0, duoBig = 164.0, duoTent = 126.0, duoTentItem = 180.0, duoTentGap = 16.0, duoLowItem = 177.0, duoLowGap = 25.0, duoLowFour = 215.0, duoOpenGap = 30.0, duoClosedItem = 190.0, duoClosedGap = 13.0
    /// On the upright inner display: a big circle, one of the profile's five actions, an item's width and the gap to the next one.
    static let duoTall = 264.0, duoTallSmall = 200.0, duoTallItem = 290.0, duoTallGap = 40.0

    /// A circle and a big one (Devices, Pair a PC) at the prototype's size.
    static let circle = 176.0, bigCircle = 220.0

    /// How far a focused circle [side] px across reaches past its edge: its growth to ``focusScale`` and the gliding ring, a 5 px
    /// band 5 px outside its scaled bounds (Android `CircleRowLayout.LOOK.reach`).
    static func reach(_ side: Double) -> Double {
        FocusSpacing.reach(size: side, scale: focusScale, outset: ringGap, ring: ring, ringScales: false)
    }

    /// The gap between a circle and its label: the focused circle's reach and ``labelAir`` (Android `CircleRowLayout.labelGap`).
    static func labelGap(_ side: Double) -> Double { reach(side) + labelAir }
    static let labelAir = 16.0

    /// An item's width on a full-size stage (the big circle's), which its label wraps in: at most ``labelLines`` lines broken
    /// between words, an ellipsis only where even they do not hold it (Fable's audit, 2026-12-15: one clipped line lost "PC" of
    /// "Spárovat nové PC" at 120 %).
    static let itemWidth = 220.0
    static let labelLines = 2

    /// The widest a label and its status line stand beside their circle (``CircleItem``'s `beside`; the start screen's variants).
    static let besideText = 300.0

    /// How far a focused circle's label slides away from it, down under the circle or right beside it (Android
    /// `CircleRowLayout.LABEL_SLIDE`; owner, 2026-12-15, L11, one slide rule for every circle's label): at rest it stands
    /// ``labelGap(_:)`` from the circle, ``labelAir`` from where the focused ring will reach; focused, it gets the focus air (the
    /// same at every interface size) from the ring (``Breathing/labelSlide(air:)``). Only the focused item's label moves, drawn
    /// moved; beside its circle it moves into the gap after it.
    static let labelSlide = Breathing.labelSlide(air: labelAir)

    /// Where a row lined up with the status bar (``LogoRow``: the start screen's circles beside their labels and the avatar
    /// picker, every shape; owner, 2026-12-15) starts: at its anchor the focused circle's ring (around a [side] px circle standing
    /// [inset] px inside its item) reaches out to the DELOS logo's left edge (``StatusBarLayout/edge(safe:)``). The row is centred
    /// while it fits with this room at both ends (Android `CircleRowFit.kt · CircleRowLayout.logoStart`).
    static func logoStart(safeLeft: Double, side: Double, inset: Double = 0) -> Double {
        StatusBarLayout.edge(safe: safeLeft) + reach(side) - inset
    }

    /// Where that row ends while it scrolls: the last item at the clock's right edge, with what its focus look reaches past its
    /// bounds ([overhang]: a label slid beside its circle, ``labelSlide``; a ring wider than its item, ``reach(_:)`` less the
    /// item's inset) (Android `CircleRowLayout.clockEnd`).
    static func clockEnd(safeRight: Double, overhang: Double) -> Double {
        StatusBarLayout.edge(safe: safeRight) + overhang
    }

    /// That row's start fade: the home row's (``RowFade/start``), but never over the focused ring at the logo's edge (Android
    /// `CircleRowLayout.logoStartFade`).
    static func logoStartFade(safeLeft: Double) -> Double {
        min(RowFade.start, StatusBarLayout.edge(safe: safeLeft))
    }

    /// How far the focus look of a circle [side] across reaches past its place [item] wide.
    static func overhang(_ side: Double, item: Double) -> Double { max(reach(side) - (max(item, side) - side) / 2, 0) }

    /// Where a scrolling row of circles over their labels starts and ends, from its scroll view's edges, which stand [reach] outside the
    /// column (``RowReach``): the focused ring at the DELOS logo's left edge and at the clock's right edge, on iPhone Duo at its content's
    /// margins (``logoStart(safeLeft:side:inset:)``, ``clockEnd(safeRight:overhang:)``).
    static func ends(_ stage: Stage, duo: Bool, side: Double, item: Double, reach: RowReach) -> (start: Double, end: Double) {
        let over = overhang(side, item: item)
        if duo { return (max(reach.leading, Duo.margin) + over, max(reach.trailing, Duo.margin) + over) }
        return (StatusBarLayout.edge(safe: stage.safe.leading) + over, clockEnd(safeRight: stage.safe.trailing, overhang: over))
    }

    /// The least room at both ends of a row that stands still, inside its column: the focused ring of the first and the last circle stays on
    /// the screen, clear of its edge. A compact stage's margins hold it already.
    static func endRoom(_ stage: Stage, side: Double, item: Double, reach: RowReach) -> Double {
        let safe = max(stage.safe.leading, stage.safe.trailing), air = stage.compact ? FocusSpacing.clearance : FocusSpacing.air
        return max(safe + air + overhang(side, item: item) - min(reach.leading, reach.trailing), 0)
    }

    /// The end fade of a scrolling row on iPhone Duo, whose column is narrow (Android `EDGE`).
    static let duoFade = Compact.margin

    /// The least part of the circle at the cut edge that shows, the least that is cut of its place (one that is all but whole does not tell that
    /// the row goes on), and the widest gap that makes room for it (Android `PEEK`, `CUT`, `MAX_GAP`).
    static let peek = 60.0, cut = 40.0, maxGap = 120.0

    /// How much of the first place cut by [limit] (the room from the first place's edge to the scroll view's) shows where places [item] wide
    /// stand [gap] apart; -1 where it looks whole (Android `cutPeek`).
    static func cutPeek(item: Double, gap: Double, limit: Double) -> Double {
        let shown = limit.truncatingRemainder(dividingBy: item + gap)
        return shown >= item || shown > item - cut ? -1 : shown
    }

    /// The least gap from [tight] on that shows ``peek`` of the circle, [side] across in its place, at the cut edge of a row that scrolls; the
    /// one that shows the most where none does (Android `peekGap`; all places are as wide here, so both ends are the same).
    static func peekGap(item: Double, side: Double, limit: Double, tight: Double) -> Double {
        let least = peek + max(item - side, 0) / 2
        let gaps = stride(from: tight, through: max(maxGap, tight), by: 1).map { (gap: $0, shown: cutPeek(item: item, gap: $0, limit: limit)) }
        return (gaps.first { $0.shown >= least } ?? gaps.max { $0.shown < $1.shown })?.gap ?? tight
    }

    /// The air above and below a compact stage's row of circles (the ring next to the headline).
    static let ringAir = 16.0

    /// The room a scrolling row keeps for a focused circle's glow on every side (the glow of the largest circle).
    static let glowRoom = 84.0
}

/// How far a scrolling row reaches over its column's margins, stage pixels, so its cut edges are the screen's own (iPhone Duo: the rail's or
/// the fold). Set by what pads the column.
struct RowReach: Equatable {
    var leading = 0.0, trailing = 0.0
    /// The width between the edges the row then reaches to.
    var width = 0.0

    init(leading: Double = 0, trailing: Double = 0, width: Double = 0) { (self.leading, self.trailing, self.width) = (leading, trailing, width) }
    init(_ both: Double, _ stage: Stage) { (leading, trailing, width) = (both, both, stage.width) }
}

extension EnvironmentValues {
    @Entry var rowReach = RowReach()
    /// On iPhone Duo the circles in here stand in one row, which scrolls where they do not fit it: there is no room for a second one. Else they
    /// wrap (``CircleFlow``).
    @Entry var circlesInOneRow = false
}

/// The places on the start screen where a finger's sideways drag scrolls a row and turns no page (window points).
struct ScrollingRows: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

/// A row of circles in the middle of the stage; it scrolls sideways when they do not fit (Android `Circles`). Items whose labels
/// stand beside their circles of [beside] px are centred on the row's middle line, in a ``LogoRow`` on every shape. A row that scrolls is
/// lined up with the status bar like that one (``LogoScroll``).
struct CircleRow<Content: View>: View {
    var beside: Double? = nil
    /// The gap between two items whose labels stand under their circles.
    var gap = CircleRowLayout.gap
    /// iPhone Duo's gap between two items side by side.
    var duoGap = CircleRowLayout.duoGap
    /// The circles' size and their places' width (nil: a big circle's, an item's own).
    var side: Double?
    var item: Double?
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.rowReach) private var reach
    @Environment(\.circlesInOneRow) private var oneRow

    var body: some View {
        if let beside {
            let c = CircleRowLayout.self
            // Lined up with the status bar on every shape (owner, 2026-12-15); the row reaches over its column's margins, so its ends are
            // the screen's own (Android Controls.kt `Circles(beside)`)
            LogoRow(start: c.logoStart(safeLeft: stage.safe.leading, side: beside),
                    end: c.clockEnd(safeRight: stage.safe.trailing, overhang: c.labelSlide)) {
                HStack(alignment: .center, spacing: stage.px(c.gap)) { content() }
            }
            .modifier(OverMargins(reach: reach))
            .glideRingHost(focusScale: c.focusScale, ring: c.ring, gap: c.ringGap)
        } else if let duo {
            // iPhone Duo: every circle is in sight, in as many rows as they need, or all of them in one row that scrolls
            let gap = duo.pose == .tent ? min(duoGap, CircleRowLayout.duoTentGap) : duoGap
            let flow = CircleFlow(gap: stage.px(gap), rowGap: stage.px(max(CircleRowLayout.duoRowGap, side.map { duo.overCircles($0) } ?? duo.overBig()))) { content() }
                .glideRingHost(focusScale: CircleRowLayout.focusScale, ring: CircleRowLayout.ring, gap: CircleRowLayout.ringGap)
            if oneRow {
                ViewThatFits(in: .horizontal) {
                    flow
                    let start = CircleRowLayout.ends(stage, duo: true, side: circle, item: place, reach: reach).start
                    let peek = CircleRowLayout.peekGap(item: place, side: circle, limit: reach.width - start, tight: gap)
                    scrolling(HStack(alignment: .top, spacing: stage.px(peek)) { content() }
                        .glideRingHost(focusScale: CircleRowLayout.focusScale, ring: CircleRowLayout.ring, gap: CircleRowLayout.ringGap))
                }
            } else {
                flow
            }
        } else {
            // The 40 px around the circles keep the ring and glow of the first and last from being cut where the row scrolls; they
            // take no room in the layout (Android's scroll area gives them back: `bleed`), so the heading keeps its distance
            let row = HStack(alignment: beside == nil ? .top : .center, spacing: stage.px(gap)) { content() }
                .padding(stage.px(40)).padding(-stage.px(40))
                // One focus ring glides between the circles
                .glideRingHost(focusScale: CircleRowLayout.focusScale, ring: CircleRowLayout.ring, gap: CircleRowLayout.ringGap)
            ViewThatFits(in: .horizontal) {
                row.padding(.horizontal, stage.px(CircleRowLayout.endRoom(stage, side: circle, item: place, reach: reach)))
                scrolling(row)
            }
        }
    }

    private var circle: Double { side ?? CircleRowLayout.bigCircle }
    private var place: Double { max(item ?? CircleRowLayout.itemWidth, circle) }

    private func scrolling(_ row: some View) -> some View {
        let ends = CircleRowLayout.ends(stage, duo: duo != nil, side: circle, item: place, reach: reach)
        return LogoScroll(start: ends.start, end: ends.end, fade: duo == nil ? nil : FadeEdge(solid: CircleRowLayout.duoFade),
                          room: duo == nil ? nil : "circles") { row }
            .modifier(OverMargins(reach: reach))
    }
}

/// A row wider than its column by [reach].
private struct OverMargins: ViewModifier {
    let reach: RowReach
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content.padding(.leading, -stage.px(reach.leading)).padding(.trailing, -stage.px(reach.trailing))
    }
}

/// Circles in centred rows, as many in each as fit the width (iPhone Duo), the items of a row on one top line.
struct CircleFlow: Layout {
    let gap: CGFloat
    let rowGap: CGFloat

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(items: [(LayoutSubview, CGSize)], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [(LayoutSubview, CGSize)], width: CGFloat, height: CGFloat)] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + gap + size.width <= width + 0.5 {
                rows[rows.count - 1].items.append((view, size))
                rows[rows.count - 1].width += gap + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([(view, size)], size.width, size.height))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + rowGap * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - row.width / 2
            for (view, size) in row.items {
                view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + gap
            }
            y += row.height + rowGap
        }
    }
}

/// A row of circles lined up with the status bar (Android `ui/Controls.kt · LogoRow`; owner, 2026-12-15: the start screen's circles
/// beside their labels and the avatar picker, on every shape): centred while it fits with [start] stage px at both ends, else it
/// scrolls like the home row: the focused item glides to the anchor [start] px from the screen's left edge, and the row stops with
/// the last item [end] px from its right edge (``CircleRowLayout/logoStart(safeLeft:side:inset:)``: the focused ring's outer edge
/// at the DELOS logo's left edge; ``CircleRowLayout/clockEnd(safeRight:overhang:)``: the last item at the clock's right edge). It
/// spans the screen's width (a caller inside a padded column reaches over it). The ends fade with the home row's widths, the start
/// one never over the focused ring; the glow room above and below is never cut. [row] is the laid-out row (or rows that scroll
/// together, the avatar grid's).
struct LogoRow<Row: View>: View {
    let start: Double
    let end: Double
    @ViewBuilder let row: () -> Row
    @Environment(\.stage) private var stage

    var body: some View {
        let row = row()
        ViewThatFits(in: .horizontal) {
            // While it fits, the row keeps the start's room at both ends, so it stays centred
            row.padding(.horizontal, stage.px(start))
            LogoScroll(start: start, end: end) { row }
        }
    }
}

/// The scroll view of a ``LogoRow``: the focused item glides to [start], the last one stops at [end]. The scroll view reaches
/// ``CircleRowLayout/glowRoom`` above and below the row, so a glow is never cut. [fade]: the end's, the home row's by default.
struct LogoScroll<Row: View>: View {
    let start: Double
    let end: Double
    var fade: FadeEdge?
    /// Its name among what travels between iPhone Duo's layouts (``DuoRoom``).
    var room: String?
    @ViewBuilder let row: () -> Row
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        let c = CircleRowLayout.self
        // Never over the focused ring: on iPhone Duo it stands at the content's margin
        let startFade = duo == nil ? c.logoStartFade(safeLeft: stage.safe.leading) : min(RowFade.start, Duo.margin)
        FocusScroll(axis: .horizontal,
                    fades: FadeEdges(start: FadeEdge(solid: startFade), end: fade ?? FadeEdge(solid: RowFade.endSolid, clear: RowFade.endClear)),
                    dissolves: .parts, anchor: start, room: room) {
            row().padding(.leading, stage.px(start)).padding(.trailing, stage.px(end))
                .padding(.vertical, stage.px(c.glowRoom))
        }
        .padding(.vertical, -stage.px(c.glowRoom))
        .scrollClipDisabled()
        .leavesFocusToItems()
        .background { GeometryReader { Color.clear.preference(key: ScrollingRows.self, value: [$0.frame(in: .global)]) } }
    }
}

/// `#scr-pair`: the PCs DELOS knows in circles (found ones to pair, paired ones open their library), then entering an
/// address and searching again. Showing it starts looking for PCs.
struct PairPCScreen: View {
    let focus: FocusModel
    let onHost: @MainActor (HostRecord) -> Void
    /// "Pair with a one-time code" in the menu of a PC that is not paired yet.
    let onCode: @MainActor (HostRecord) -> Void
    let onAddress: @MainActor () -> Void
    @Environment(HostStore.self) private var hosts
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var searching = false
    @Environment(\.duo) private var duo
    private var circles: (item: Double?, gap: Double)? { duo?.circles(PairList.shown(hosts.hosts).count + 2) }

    /// The focus id of a PC's circle.
    static func hostFocusID(_ hostID: String) -> String { "host-\(hostID)" }

    /// The first focus when the screen opens: the first PC shown, else "Enter address".
    static func firstFocus(_ hosts: [HostRecord]) -> String {
        PairList.shown(hosts).first.map { hostFocusID($0.id) } ?? "address"
    }

    /// The menu of a PC that is not paired (`contextMenu` of Android's `PairPcScreen`): pair with the PIN or with a one-time
    /// code. A paired PC has none, A opens its library.
    static func menu(
        _ host: HostRecord, onPin: @escaping @MainActor (HostRecord) -> Void, onCode: @escaping @MainActor (HostRecord) -> Void
    ) -> ContextMenu? {
        guard host.pin == nil else { return nil }
        return ContextMenu(title: host.name, items: [
            MenuItem(icon: Symbols.dialpad, label: L("pairing_pc_with_pin")) { onPin(host) },
            MenuItem(icon: Symbols.password, label: L("pairing_pc_with_code")) { onCode(host) },
        ], below: true)
    }

    var body: some View {
        let shown = PairList.shown(hosts.hosts)
        // In the content area, scrolling on a short compact stage (Android PairScreens.kt `CenterColumn(gap = 48f)`; L2)
        CircleColumn(count: shown.count) { factor in
            let scale = duo?.lowCircles.map { $0 * factor } ?? (factor < 1 ? factor : nil)
            Heading(
                title: L("pairing_pc_title"),
                sub: searching ? L("pairing_pc_searching")
                    : shown.isEmpty ? L("pairing_pc_none") : L("pairing_pc_found", shown.count)
            )
            .duoLines()
            // The places run top-down and left to right, as Android composes them: the headline, the PCs found, then the two actions
            .staggerEntrance(index: 0)
            CircleRow(duoGap: circles?.gap ?? CircleRowLayout.duoGap, side: scale.map { $0 * CircleRowLayout.bigCircle }, item: circles?.item) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, host in
                    FocusItem(
                        id: Self.hostFocusID(host.id), model: focus, menu: { Self.menu(host, onPin: onHost, onCode: onCode) },
                        action: { onHost(host) }
                    ) { focused in
                        CircleItem(
                            icon: Symbols.desktopWindows, label: host.name, element: host.id, meta: L(PairList.status(host)),
                            metaDot: host.reachability == .online ? colors.status.online : nil, selected: host.pin != nil,
                            pulse: host.reachability == .online && host.pin == nil, width: circles?.item, scale: scale, wholeLabel: true, focused: focused
                        )
                    }
                    .staggerEntrance(index: min(index + 1, Motion.staggerCap))
                }
                FocusItem(id: "address", model: focus, action: onAddress) { focused in
                    CircleItem(icon: Symbols.addAddress, label: L("pairing_pc_address"), meta: L("pairing_pc_address_hint"), width: circles?.item, scale: scale, wholeLabel: true, focused: focused)
                }
                .staggerEntrance(index: min(shown.count + 1, Motion.staggerCap))
                FocusItem(id: "search", model: focus, action: searchAgain) { focused in
                    CircleItem(icon: Symbols.refresh, label: L("pairing_pc_search_again"), meta: L("pairing_pc_network"), width: circles?.item, scale: scale, wholeLabel: true, focused: focused)
                }
                .staggerEntrance(index: min(shown.count + 2, Motion.staggerCap))
            }
        }
        .duoTravels(.shell)
        .onAppear { hosts.startDiscovery() }
        .onDisappear { hosts.stopDiscovery() }
        .task(id: searching) {
            guard searching else { return }
            try? await Task.sleep(for: .seconds(3))
            searching = false
        }
    }

    private func searchAgain() {
        hosts.stopDiscovery()
        hosts.startDiscovery()
        searching = true
    }
}

/// `#scr-pin`: pairing with a PC. Shows the PIN to type in the PC's web UI (with a one-time [code]: no PIN is shown, the
/// code is sent), waits for the PC and moves on when it accepts. Leaving the screen cancels the attempt (and the PC is asked to forget it).
struct PinScreen: View {
    let hostID: String
    var code: OneTimeCode?
    let focus: FocusModel
    let feedback: Feedback?
    let onPaired: @MainActor () -> Void
    let onFailed: @MainActor (String) -> Void
    let onCancel: @MainActor () -> Void
    @Environment(HostStore.self) private var hosts
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var generatedPIN = HostStore.newPIN()
    @State private var accepted = false

    var body: some View {
        let name = hosts.host(hostID)?.name ?? ""
        // Android PairScreens.kt `CenterColumn(gap = 44f)` (L2)
        CenterColumn(gap: 44) {
            if code == nil {
                Heading(title: L("pairing_pin_title", name), sub: L("pairing_pin_note"))
                    .staggerEntrance(index: 0)
                PinDigits(pin: generatedPIN).duoTravel("pin", anchor: .top)
            } else {
                Heading(title: L("pairing_code_title", name), sub: L("pairing_code_note"))
                    .staggerEntrance(index: 0)
            }
            HStack(spacing: stage.px(16)) {
                if !accepted { Spinner() }
                Text(accepted ? L(code == nil ? "pairing_pin_accepted" : "pairing_code_accepted") : L("pairing_pin_waiting"))
                    .font(DelosFonts.figtree(stage.tpx(26)))
                    .foregroundStyle((accepted ? colors.status.online : colors.text2).color)
            }
            .duoTravel("state", anchor: .top)
            FocusItem(id: "cancel", model: focus, action: onCancel) { focused in
                PillButton(label: L("pairing_cancel"), icon: Symbols.close, focused: focused)
            }
            .duoTravel("cancel")
        }
        .duoTravels(.shell)
        .task { await pair() }
    }

    private func pair() async {
        // A PC that was just added may take a moment to show up (`awaitPc(…, 5_000)` of Android's `PinScreen`)
        let clock = SystemConnectClock()
        _ = await PairStateWait.until(timeout: 5, clock: clock) { hosts.host(hostID) != nil }
        guard !Task.isCancelled else { return }
        guard let host = hosts.host(hostID) else {
            onFailed(PairFailure.notFound.text(pcName: ""))
            return
        }
        // No refusal by the record's last reachability: a PC just added by address is often not polled yet. The attempt
        // itself says whether the PC answers (an unreachable one fails as offline), as Android's `setup.pair` does
        // (PairScreens.kt:161-176)
        let failure: PairFailure?
        do {
            let outcome = try await hosts.pair(hostID, pin: code?.pin ?? generatedPIN, passphrase: code?.passphrase)
            failure = PairFailure(outcome, runningAppID: host.runningAppID, oneTime: code != nil)
        } catch {
            failure = PairFailure(error)
        }
        // Left the screen: the attempt was cancelled, nothing to report
        guard !Task.isCancelled else { return }
        if let failure {
            onFailed(failure.text(pcName: host.name))
            return
        }
        accepted = true
        feedback?.play(.select)
        // The trusted paired state, not a fixed delay, gates the connect portal. Already paired returns immediately.
        _ = await PairStateWait.until(timeout: 8, clock: clock) { hosts.host(hostID)?.pin != nil }
        guard !Task.isCancelled else { return }
        onPaired()
    }
}

/// `.pin`: the four digits, each springing in a little after the one before.
private struct PinDigits: View {
    let pin: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var shown = false

    var body: some View {
        // A compact stage makes the digit boxes up to 20 % smaller (the digits keep their size)
        let ds = stage.compact ? max(stage.compactScale, 0.8) : 1
        HStack(spacing: stage.px(26 * ds)) {
            ForEach(Array(pin.enumerated()), id: \.offset) { index, digit in
                Text(String(digit))
                    .font(DelosFonts.unbounded(stage.tpx(92)))
                    .foregroundStyle(colors.text.color)
                    .frame(width: stage.px(148 * ds), height: stage.px(176 * ds))
                    .background {
                        GlassShape(RoundedRectangle(cornerRadius: stage.px(32)), tint: colors.surface2, role: .badge)
                            .overlay(RoundedRectangle(cornerRadius: stage.px(32)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                    }
                    .opacity(shown ? 1 : 0)
                    .scaleEffect(shown ? 1 : 0.8)
                    .offset(y: shown ? 0 : stage.px(30))
                    .animation(.timingCurve(0.34, 1.56, 0.64, 1, duration: 0.7).delay(0.08 * Double(index)), value: shown)
            }
        }
        .onAppear { shown = true }
    }
}

/// `.spinner`: a 30 px ring with an accent quarter, a turn every 0.9 s.
struct Spinner: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TimelineView(.ambient()) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360
            ZStack {
                Circle().stroke(colors.line.color, lineWidth: stage.px(4))
                Circle().trim(from: 0, to: 0.25)
                    .stroke(colors.accent.color, lineWidth: stage.px(4))
                    .rotationEffect(.degrees(turn - 135))
            }
            .padding(stage.px(2))
            .frame(width: stage.px(30), height: stage.px(30))
        }
    }
}

/// Bounded polling of state published by the host store, using a monotonic injectable clock.
@MainActor
enum PairStateWait {
    static func until(timeout: Double, clock: any ConnectClock, condition: () -> Bool) async -> Bool {
        let deadline = clock.now() + timeout
        while !Task.isCancelled {
            if condition() { return true }
            let remaining = deadline - clock.now()
            guard remaining > 0 else { return false }
            do { try await clock.sleep(seconds: min(0.1, remaining)) }
            catch { return false }
        }
        return false
    }
}
