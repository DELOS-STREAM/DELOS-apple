import DelosInput
import Foundation

/// The one-time hints at first use (owner, 2026-12-16; prototype `build/tutorial-remaster-proto`, "First-use hints"; Android
/// `ui/FirstUseHint.kt`): each where its feature is first met. [key] names it in ``FirstUseHintStore``.
enum HintKind: String, Sendable, Hashable, CaseIterable {
    /// Home's first visit: Game info, options, Back.
    case home
    /// Game info's first visit: scroll for more, Back.
    case gameInfo = "game_info"
    /// The first stream: how the input in hand opens the stream menu.
    case stream
    /// The stream menu's tour of its dock tiles.
    case streamMenu = "stream_menu"
    /// Guide in the game after the stream menu tour.
    case guide
    /// The first PlayStation stream: the PS, touchpad and Create buttons of the input in hand.
    case playStation = "playstation"
    #if DELOS_XBOX
    /// The first XBOX stream: the XBOX button of a handheld.
    case xbox
    #endif

    var key: String { rawValue }

    /// The hint of a console's own buttons: it stands in the middle, above the stream's hint shown with it.
    var consoleButtons: Bool {
        #if DELOS_XBOX
        self == .playStation || self == .xbox
        #else
        self == .playStation
        #endif
    }
}

/// What a command does while a hint shows (``FirstUseHints/key(_:fromRemote:backIsAction:)``): close the hint (and nothing else), do
/// what it teaches, or nothing to the hint.
enum HintKeyStep: Sendable, Hashable { case close, act, pass }

/// The hints' rules (`FirstUseHint.kt · FirstUseHints`). A hint stays until the player does what it teaches or closes it (no timer, owner
/// 2026-12-16); either ends it for good. One that was neither used nor closed (the screen was left) comes back on the next occasion, at
/// most ``maxShowings`` times.
enum FirstUseHints {
    static let maxShowings = 3

    /// Whether a hint shows on this occasion: not ended and not shown ``maxShowings`` times.
    static func eligible(done: Bool, showings: Int) -> Bool { !done && showings < maxShowings }

    /// What [command] does while a hint shows: B (Escape on a keyboard) closes it first and does nothing else, no Back and no closing of
    /// a menu (owner, 2026-12-16); so does a TV remote's Back ([fromRemote]), unless Back is what the hint teaches ([backIsAction]: the
    /// remote's Back opens the stream menu), then it does that and the hint ends by it.
    static func key(_ command: MenuCommand, fromRemote: Bool, backIsAction: Bool) -> HintKeyStep {
        guard command == .back else { return .pass }
        return fromRemote && backIsAction ? .act : .close
    }
}

/// A line of a hint card: the controls ([glyphs], alternatives of chords) or an [icon], what to do, and what it gives ([result]).
struct HintRow: Sendable, Hashable {
    var text: String
    var glyphs: [[HintButton]] = []
    var icon: String? = nil
    var result: String? = nil

    /// The controls drawn beside the text (``GlyphText/sideGlyphs(_:_:)``).
    var sideGlyphs: [[HintButton]] { GlyphText.sideGlyphs(text, glyphs) }
}

struct HintChip: Sendable, Hashable, Identifiable {
    let id: String
    let glyph: HintButton
    let label: String
}

/// What a hint says (`FirstUseHint.kt · HintContent`): [text], the controls that do it ([glyphs], drawn at its end), [rows] and a
/// [note] for a card ([card]), its disc's [icon], and whether Back is what it teaches ([backIsAction]).
struct HintContent: Sendable, Hashable {
    var text: String
    var glyphs: [[HintButton]] = []
    var rows: [HintRow] = []
    var note: String? = nil
    var icon = Symbols.sparkle
    var card: Bool? = nil
    var backIsAction = false
    var step: String? = nil
    var chips: [HintChip] = []

    /// A card (rows and a note, more padding) where it has rows or asks to be one.
    var isCard: Bool { card ?? !rows.isEmpty }
    /// The controls drawn at the text's end (``GlyphText/sideGlyphs(_:_:)``).
    var sideGlyphs: [[HintButton]] { GlyphText.sideGlyphs(text, glyphs) }
}

/// Where a hint stands in the content area (stage px): over an element with a caret, or at an edge (`FirstUseHint.kt · HintPlace`). The
/// element an anchored place points at is the one wrapped in ``HintLift`` for the hint's kind: it is lifted above the scrim, and the card
/// reads its bounds. A hint is anchored to what it points at and moves off nothing else; it only stays inside the content area and off its
/// anchor (``HintLayout/fit(preferred:preferredCaret:area:anchor:width:measure:)``).
enum HintPlace: Sendable, Hashable {
    /// Centred over the anchor, its caret pointing at the anchor's middle. An anchor out of sight (below the screen) gives way to the
    /// kind's alternate lift (``HintLift`` with `alternate`) where that one is in sight, else the hint stands at the area's bottom
    /// (`FirstUseHint.kt · HintPlace.Above`).
    case above
    /// On a square stream stage, the larger side of the anchor across the dock's upper edge.
    case dockSide
    /// Beside the anchor to its end, its caret pointing at it; over it where there is no room (Home: the focused cover).
    case aboveEnd
    /// At the content area's bottom, centred (a stream: where the stream menu it teaches opens).
    case bottom
    /// Centred in the content area, for a tip about nothing on the screen (a PlayStation stream: the buttons of the controller in hand;
    /// owner, 2026-12-19: in the top start corner it floated in a random place; `FirstUseHint.kt · HintPlace.Center`). [below] (stage
    /// px): the room a ``bottom`` hint shown with it takes at the area's bottom, its gap included; it is centred in the room above.
    case center(below: Double = 0)

    /// Whether it points at a lifted element (`FirstUseHint.kt · anchored`).
    var anchored: Bool {
        switch self {
        case .above, .dockSide, .aboveEnd: true
        case .bottom, .center: false
        }
    }
}

/// The hint's sizes (stage px; `FirstUseHint.kt · HintSize`).
enum HintSize {
    static let maxWidth = 980.0
    static let cardMaxWidth = 1000.0
    /// The live blur behind the glass (CSS `blur(44px)`), its saturation and the caret's size; the gap between a caret's tip and its anchor.
    static let blur = 44.0
    static let saturation = 1.7
    static let caret = 32.0
    static let anchorGap = 26.0
    /// Home's hint: its widest, and the least width beside the cover before it spans the area.
    static let homeWidth = 680.0
    static let homeMinWidth = 480.0
    /// The dim round a hint, over the shell and over a running stream alike (owner, 2026-12-18).
    static let dim = 0.60
    /// The content area's sides, the status bar's and the hint bar's edge (72 px).
    static let side = 72.0
    /// Every hint is a capsule (owner, 2026-12-19 evening; `FirstUseHint.kt · HintSize`): both ends a half circle of half its height,
    /// whatever its size, within its own widths; its content keeps clear of the round ends (``HintCapsule/sides(height:top:block:start:end:)``).
    /// The least air between the round ends and the text and the controls at the end, and round the Tip disc.
    static let endAir = 24.0
    static let discAir = 12.0
    /// The controls drawn at the text's end, their height.
    static let endGlyphs = 30.0
    /// The Tip disc's diameter and the gap after it: where the text column starts after the start padding.
    static let disc = 56.0
    static let discGap = 20.0
    /// From the text column's top to its first line of text: the TIP kicker (16 px) and the 4 px under it.
    static let kicker = 24.0
    /// The air between two of a stream's hints that stand one above the other (``HintPlace/center(below:)`` over ``HintPlace/bottom``).
    static let stackGap = 32.0
    /// How much of a card lies on the anchor it lands onto (owner, 2026-12-19: at least a third of Home's bubble on the focused cover;
    /// `FirstUseHint.kt:178 · HintSize.ONTO_SHARE`): its pointer's tip this share of its width inside the anchor's edge beside it, of its
    /// height above it (a stage too narrow for beside), where the ripple starts. Every fallback of ``HintLayout/fit`` keeps it.
    static let ontoShare = 1.0 / 3
    /// The ripple's rings: their start and end stroke (stage px) and their alpha, the first and the second (`HintSize.RIPPLE_*`).
    static let rippleStroke = 3.0
    static let rippleStrokeEnd = 0.8
    static let rippleAlpha = [0.55, 0.3]
    /// The Close chip's glyph (its label is 17 px): 1.6 × the label at least, as the hint bar's (`FirstUseHint.kt · HintSize.CLOSE_GLYPH`).
    static let closeGlyph = 28.0
    /// The air over the Close chip, apart from the text and the controls above it (owner, 2026-12-19: the B badge sat on the text; it is
    /// the bubble's action, at its bottom centre; `FirstUseHint.kt · HintSize.CLOSE_GAP`).
    static let closeGap = 22.0
    /// The narrowest a hint gets while it looks for room clear of what it must not cover (``HintLayout/fit``).
    static let minWidth = 480.0
    /// The widths a hint tries, as fractions of its own, while it looks for room (``HintLayout/fit``), widest first.
    static let fitWidths = [1, 0.85, 0.72, 0.6, 0.5, 0.42, 0.35]
}

/// A box in stage px.
struct HintBox: Sendable, Hashable {
    var left: Double, top: Double, right: Double, bottom: Double

    var width: Double { right - left }
    var height: Double { bottom - top }
    var midX: Double { (left + right) / 2 }
    var midY: Double { (top + bottom) / 2 }

    func moved(_ x: Double, _ y: Double) -> HintBox { HintBox(left: left + x, top: top + y, right: right + x, bottom: bottom + y) }

    func overlaps(_ other: HintBox) -> Bool { left < other.right && right > other.left && top < other.bottom && bottom > other.top }

    init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// [rect] (points of a coordinate space) in stage px of [scale] points per stage px.
    init(_ rect: CGRect, scale: Double) {
        self.init(left: rect.minX / scale, top: rect.minY / scale, right: rect.maxX / scale, bottom: rect.maxY / scale)
    }
}

/// Where a hint's caret points (`FirstUseHint.kt · HintCaret`): down from its lower edge at [at] px from the start, or to the start from
/// its start edge at [at] px from the top.
struct HintCaret: Sendable, Hashable {
    enum Side: Sendable, Hashable { case down, start }

    let side: Side
    let at: Double
}

/// Where a hint goes (stage px, pure; `FirstUseHint.kt · HintLayout`): in the content area between [areaTop] and [areaBottom] (stage
/// [stageWidth] wide, [safeLeft] / [safeRight] of cutout), a hint [hintWidth] × [hintHeight] (its caret included).
enum HintLayout {
    /// [duo]: beside iPhone Duo's rail, where half of the area is no width for a text, with the margin [side].
    static func width(_ place: HintPlace, stageWidth: Double, safeLeft: Double, safeRight: Double, side: Double = HintSize.side, duo: Bool = false) -> Double {
        let area = stageWidth - 2 * side - safeLeft - safeRight
        switch place {
        case .aboveEnd: return min(HintSize.homeWidth, duo ? area : area / 2)
        case .dockSide: return min(HintSize.cardMaxWidth, area * 0.62)
        default: return area
        }
    }

    /// Home's hint width over the covers right of the focused one ([anchor]), or nil where they leave less than ``HintSize/homeMinWidth``.
    static func besideWidth(_ anchor: HintBox?, stageWidth: Double, safeRight: Double, side: Double = HintSize.side) -> Double? {
        guard let anchor else { return nil }
        let w = min(HintSize.homeWidth, (stageWidth - side - safeRight - anchor.right) / (1 - HintSize.ontoShare))
        return w >= HintSize.homeMinWidth ? w : nil
    }

    static func place(_ place: HintPlace, stageWidth: Double, areaTop: Double, areaBottom: Double, safeLeft: Double, safeRight: Double,
                      hintWidth: Double, hintHeight: Double, anchor: HintBox?, side: Double = HintSize.side) -> HintBox {
        let left = side + safeLeft
        let right = stageWidth - side - safeRight
        func clampX(_ x: Double) -> Double { min(max(x, left), max(left, right - hintWidth)) }
        // On the stage's middle; beside iPhone Duo's rail on the content's
        let centred = side == HintSize.side ? (stageWidth - hintWidth) / 2 : (left + right - hintWidth) / 2
        let x: Double, y: Double
        switch (place, anchor) {
        case (.above, let a?):
            x = clampX(a.midX - hintWidth / 2)
            y = max(areaTop, a.top - HintSize.anchorGap - hintHeight)
        case (.aboveEnd, nil):
            // No element laid out yet: the content area's top end corner (FirstUseHint.kt `AboveEnd`)
            x = right - hintWidth
            y = areaTop
        case (.aboveEnd, let a?):
            // Landing onto the cover, ``HintSize/ontoShare`` of it on the cover (owner, 2026-12-19)
            if right - a.right >= hintWidth * (1 - HintSize.ontoShare) {
                // Over the dimmed covers right of the focused one, its middle at the cover's
                x = a.right - hintWidth * HintSize.ontoShare
                y = min(max(a.midY - hintHeight / 2, areaTop), max(areaTop, areaBottom - hintHeight))
            } else {
                // No room beside it (a narrow stage): above it, pointing down into it, the same share of its height on the cover
                // (`FirstUseHint.kt:611`)
                x = clampX(a.midX - hintWidth / 2)
                y = min(max(a.top - hintHeight * (1 - HintSize.ontoShare), areaTop), max(areaTop, areaBottom - hintHeight))
            }
        case (.dockSide, let a?):
            x = a.left + a.right >= stageWidth ? left : right - hintWidth
            y = max(min(areaBottom, a.top - HintSize.anchorGap) - hintHeight, areaTop)
        case (.bottom, _), (.above, nil), (.dockSide, nil):
            x = centred
            y = areaBottom - hintHeight
        case (.center(let below), _):
            x = centred
            y = min(max(areaTop + (areaBottom - below - areaTop - hintHeight) / 2, areaTop), max(areaTop, areaBottom - hintHeight))
        }
        return HintBox(left: x, top: y, right: x + hintWidth, bottom: y + hintHeight)
    }

    /// The room a ``HintPlace/center(below:)`` hint leaves under it (stage px; `FirstUseHint.kt · HintLayout.stackBelow`): none where no
    /// ``HintPlace/bottom`` hint shows with it ([bottomShown]), else that one's [bottomHeight] and ``HintSize/stackGap``; nil while its
    /// height is not known yet.
    static func stackBelow(bottomShown: Bool, bottomHeight: Double?) -> Double? {
        bottomShown ? bottomHeight.map { $0 + HintSize.stackGap } : 0
    }

    /// Where ``fit(preferred:preferredCaret:area:anchor:width:measure:)`` put the hint: its [box] (its caret included) and where its
    /// caret points ([caretX]: the x in stage px a down caret's tip is at).
    struct Fit: Sendable, Hashable {
        var box: HintBox
        var caret: HintCaret.Side?
        var caretX = 0.0
    }

    /// Where a hint goes (owner, 2026-12-18: anchored to its target, never moved off anything else; `FirstUseHint.kt · HintLayout.fit`,
    /// ported 1:1): [preferred] stands as it is while it is inside [area] and clear of [anchor]. Only where it would leave the content area
    /// or cover more of its own anchor than it lands onto (``landsOn(_:_:)``) does it look for room, each at its own width and then
    /// narrower (``HintSize/fitWidths`` down to ``HintSize/minWidth``; [measure] gives its width and height at most a width wide, caret not
    /// included). Every place with an anchor lands onto it by ``HintSize/ontoShare`` (owner, 2026-12-19); only the content area limits
    /// it: 1. above the anchor, pointing down into it, slid along it; 2. beside the anchor's end, pointing into it; 3. above the anchor at
    /// the area's top, more than the share on it, its caret's tip still inside it (at least a third); 4. anywhere in the area without a
    /// caret, nearest to the anchor, above or below it by the same share first. Where even that fails, [preferred].
    static func fit(preferred: HintBox, preferredCaret: HintCaret.Side?, area: HintBox, anchor: HintBox?, width: Double,
                    measure: (Double) -> (width: Double, height: Double)) -> Fit {
        let eps = 0.5
        func inside(_ b: HintBox) -> Bool {
            b.left >= area.left - eps && b.right <= area.right + eps && b.top >= area.top - eps && b.bottom <= area.bottom + eps
        }
        func clear(_ b: HintBox) -> Bool { inside(b) && (anchor.map { landsOn(b, $0) } ?? true) }
        if clear(preferred) { return Fit(box: preferred, caret: preferredCaret, caretX: anchor?.midX ?? 0) }
        let tip = HintSize.caret / 2
        let widths = HintSize.fitWidths.map { $0 * width }.filter { $0 >= min(width, HintSize.minWidth) - eps }
        var sizes: [Double: (width: Double, height: Double)] = [:]
        func size(_ w: Double) -> (width: Double, height: Double) {
            if let s = sizes[w] { return s }
            let s = measure(w)
            sizes[w] = s
            return s
        }
        let cx = preferred.midX, cy = preferred.midY
        let nearX = anchor?.midX ?? cx, nearY = anchor?.midY ?? cy
        func clampX(_ x: Double, _ w: Double) -> Double { min(max(x, area.left), max(area.left, area.right - w)) }
        func clampY(_ y: Double, _ h: Double) -> Double { min(max(y, area.top), max(area.top, area.bottom - h)) }
        func xs(_ w: Double) -> [Double] {
            var all = [area.left, area.right - w, cx - w / 2]
            if let anchor { all.append(anchor.midX - w / 2) }
            return all.map { clampX($0, w) }
        }
        // Above the anchor at [y], its caret down into it (within the anchor's span and the pill's straight lower edge: HintCaretOutline
        // keeps it off the round ends), slid along it, nearest to the anchor's middle (`FirstUseHint.kt:662 · above`)
        func above(_ anchor: HintBox, _ w: Double, _ bh: Double, _ y: Double, _ ok: (HintBox) -> Bool) -> Fit? {
            // The capsule's round ends take half its height on each side; the caret stays on the straight edge between them
            let m = bh / 2 + HintCaretOutline.baseHalf(tip)
            let best = (xs(w) + [anchor.left - w + m, anchor.right - m].map { clampX($0, w) })
                .filter { x in Swift.max(anchor.left, x + m) <= Swift.min(anchor.right, x + w - m) }
                .map { x in HintBox(left: x, top: y, right: x + w, bottom: y + bh + tip) }
                .filter(ok)
                .min { abs($0.midX - anchor.midX) < abs($1.midX - anchor.midX) }
            guard let best else { return nil }
            let caretX = Swift.min(Swift.max(anchor.midX, Swift.max(anchor.left, best.left + m)), Swift.min(anchor.right, best.right - m))
            return Fit(box: best, caret: .down, caretX: caretX)
        }
        if let anchor {
            // 1. Above the anchor, the share of its height on it
            for max in widths {
                let (w, bh) = size(max)
                let y = anchor.top - (bh + tip) * (1 - HintSize.ontoShare)
                if y < area.top - eps { continue }
                if let fit = above(anchor, w, bh, y, clear) { return fit }
            }
            // 2. Beside the anchor's end, its caret at the anchor's middle
            for max in widths {
                let (w, bh) = size(max)
                let x = anchor.right - (w + tip) * HintSize.ontoShare
                let y = clampY(anchor.midY - bh / 2, bh)
                let box = HintBox(left: x, top: y, right: x + w + tip, bottom: y + bh)
                if clear(box) { return Fit(box: box, caret: .start) }
            }
            // 3. Above the anchor pushed down by the area's top (owner, 2026-12-19: at least a third on it): more of it on the anchor, its
            // caret's tip still inside it (`FirstUseHint.kt:687`)
            for max in widths {
                let (w, bh) = size(max)
                let total = bh + tip
                if anchor.top - total * (1 - HintSize.ontoShare) >= area.top || area.top + total > anchor.bottom - eps { continue }
                if let fit = above(anchor, w, bh, area.top, inside) { return fit }
            }
        }
        // 4. Anywhere in the area, nearest to its anchor (next to what it talks about), else to where it would have stood
        for max in widths {
            let (w, bh) = size(max)
            var ys = [area.top, area.bottom - bh, cy - bh / 2]
            if let anchor { ys += [anchor.bottom - bh * HintSize.ontoShare, anchor.top - bh * (1 - HintSize.ontoShare)] }
            let best = xs(w).flatMap { x in ys.map { y in HintBox(left: x, top: clampY(y, bh), right: x + w, bottom: clampY(y, bh) + bh) } }
                .filter(clear)
                .min { hypot($0.midX - nearX, $0.midY - nearY) < hypot($1.midX - nearX, $1.midY - nearY) }
            if let best { return Fit(box: best, caret: nil) }
        }
        return Fit(box: preferred, caret: preferredCaret, caretX: anchor?.midX ?? 0)
    }

    /// Whether [box] is off [anchor] or lands onto it (``HintSize/ontoShare``; `FirstUseHint.kt:715 · HintLayout.landsOn`): beside its
    /// end by at most that share of its width, or above or below it by at most that share of its height.
    static func landsOn(_ box: HintBox, _ anchor: HintBox) -> Bool {
        let eps = 0.5
        return !box.overlaps(anchor)
            || box.left >= anchor.right - box.width * HintSize.ontoShare - eps
            || box.bottom <= anchor.top + box.height * HintSize.ontoShare + eps
            || box.top >= anchor.bottom - box.height * HintSize.ontoShare - eps
    }
}

/// The capsule's round ends (pure; `FirstUseHint.kt · HintCapsule`): how far in from its sides they come, and the side paddings that keep
/// the card's content clear of them (owner, 2026-12-19 evening: every hint a capsule, its content never touching the round ends).
enum HintCapsule {
    /// How far the round end of a capsule [height] tall lies in from its side at [y] from its top.
    static func inset(height: Double, y: Double) -> Double {
        let r = height / 2
        let d = r - min(max(y, 0), height)
        return r - max(0, r * r - d * d).squareRoot()
    }

    /// The start and end padding of a capsule [height] tall (its pointer not included) whose text block lies from [top] down [block], at
    /// least [start] and [end]: the Tip disc about the block's middle keeps ``HintSize/discAir`` from the arc, the text column's corners,
    /// its first line of text after the kicker, its last line and the controls at the end ``HintSize/endAir``.
    static func sides(height: Double, top: Double, block: Double, start: Double, end: Double) -> (start: Double, end: Double) {
        let air = HintSize.endAir
        let r = height / 2
        let bottom = top + block
        let middle = top + block / 2
        let column = HintSize.disc + HintSize.discGap
        // The disc inside the end's circle by its air: its centre within r − disc − air of the circle's
        let disc = HintSize.disc / 2
        let room = r - disc - HintSize.discAir
        let dy = abs(r - middle)
        let discStart = r - disc - max(0, room * room - dy * dy).squareRoot()
        let s = max(start, discStart, inset(height: height, y: top) + air - column, inset(height: height, y: bottom) + air - column)
        let e = max(end, inset(height: height, y: top + HintSize.kicker) + air, inset(height: height, y: bottom) + air,
                    inset(height: height, y: middle - HintSize.endGlyphs / 2) + air)
        return (s, e)
    }
}

/// The outline of a hint with its caret as ONE contour (owner, 2026-12-16; `FirstUseHint.kt · HintCaretOutline`): the capsule and a
/// tail under it with concave fillets at its base and a rounded tip, so the clip, the blur, the fill and the 1 px border all follow the
/// same line and no seam crosses the tail's base. Pure: [commands] for a box [width] × [height] (the tail included, [tip] tall), its ends
/// half circles of half the box's height, the tail's middle at [caretX], clamped to the straight edge between the round ends. The contour has no corner anywhere (owner, 2026-12-18: the
/// outline read jagged): the corners are circular arcs as every other pill's (``Command/cubic(_:_:_:_:_:_:)``), and each piece of the
/// tail leaves in the direction the one before it arrives.
enum HintCaretOutline {
    enum Command: Sendable, Hashable {
        case move(Double, Double)
        case line(Double, Double)
        case quad(Double, Double, Double, Double)
        case cubic(Double, Double, Double, Double, Double, Double)
    }

    /// A cubic's handle for a quarter circle, as a fraction of its radius.
    private static let arc = 0.5522848

    static func commands(width: Double, height: Double, caretX: Double, tip: Double) -> [Command] {
        let box = height - tip
        let r = min(box / 2, width / 2)
        let half = tip
        let fillet = tip * 0.5
        let cx = min(max(caretX, r + half + fillet), max(r + half + fillet, width - r - half - fillet))
        let a = r * (1 - arc)
        return [
            .move(r, 0), .line(width - r, 0), .cubic(width - a, 0, width, a, width, r),
            .line(width, box - r), .cubic(width, box - a, width - a, box, width - r, box),
        ] + tail(cx: cx, box: box, tip: tip) + [
            .line(r, box), .cubic(a, box, 0, box - a, 0, box - r),
            .line(0, r), .cubic(0, a, a, 0, r, 0),
        ]
    }

    /// Half the caret's base along the edge it leaves, its fillets included: the one caret shape's footprint (``tail(cx:box:tip:lean:)``).
    static func baseHalf(_ tip: Double) -> Double { tip * 1.5 }

    /// The caret's tail, the ONE pointer shape of every hint in every direction (owner, 2026-12-18; `FirstUseHint.kt ·
    /// HintCaretOutline.tail`): from the edge at [box] (y) and [cx] + ``baseHalf(_:)`` round to [cx] − ``baseHalf(_:)``, [tip] long:
    /// concave fillets at its base, shoulders, a rounded tip. A caret in another direction is this turned (``HintOutline``). No piece
    /// meets the next at a corner: a fillet leaves the edge along it and arrives along the side, the side runs into the round tip's
    /// tangent. [lean] (radians): the edge at the base turns out of the box by this much at each end (a caret on a round end's arc).
    static func tail(cx: Double, box: Double, tip: Double, lean: Double = 0) -> [Command] {
        let half = tip, fillet = tip * 0.5, round = tip * 0.25, end = box + tip, shoulder = 0.35
        // The side runs from the fillet's corner (cx + half, box) to the tip (cx, end) at 45°; the fillet cubic's handles are a third of
        // the tip along the edge and along the side (with no lean, exactly the quadratic fillet of the corner)
        let edge = tip / 3, side = tip * shoulder * 2 / 3
        let c = cos(lean), s = sin(lean)
        let sx = cx + half * (1 - shoulder), sy = box + tip * shoulder
        return [
            .line(cx + half + fillet, box),
            .cubic(cx + half + fillet - edge * c, box + edge * s, sx + side, sy - side, sx, sy),
            .line(cx + round, end - round), .quad(cx, end, cx - round, end - round),
            .line(2 * cx - sx, sy),
            .cubic(2 * cx - sx - side, sy - side, cx - half - fillet + edge * c, box + edge * s, cx - half - fillet, box),
        ]
    }
}

/// Which first-use hints ended (used or closed) and how often each showed (`settings/FirstUseHintStore.kt`); the device's, like the
/// tutorial's completion (``TutorialStore``). Replaying the tutorial shows them all again (``resetAll(_:)``).
@MainActor enum FirstUseHintStore {
    private static func doneKey(_ kind: HintKind) -> String { "hint_done_" + kind.key }
    private static func shownKey(_ kind: HintKind) -> String { "hint_shown_" + kind.key }
    private static func stepKey(_ kind: HintKind) -> String { "step_" + kind.key }

    static func done(_ kind: HintKind, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: doneKey(kind))
    }

    static func step(_ kind: HintKind, _ defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: stepKey(kind))
    }

    static func pause(_ kind: HintKind, _ step: Int, _ defaults: UserDefaults = .standard) {
        defaults.set(step, forKey: stepKey(kind))
    }

    /// Whether [kind] shows on this occasion.
    static func shows(_ kind: HintKind, _ defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        if DemoFilm.on { return false }
        #endif
        return FirstUseHints.eligible(done: done(kind, defaults), showings: defaults.integer(forKey: shownKey(kind)))
    }

    /// [kind] appeared once more.
    static func shown(_ kind: HintKind, _ defaults: UserDefaults = .standard) {
        defaults.set(defaults.integer(forKey: shownKey(kind)) + 1, forKey: shownKey(kind))
    }

    /// [kind] ended for good: its feature was used, or it was closed.
    static func finish(_ kind: HintKind, _ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: doneKey(kind))
    }

    static func resetAll(_ defaults: UserDefaults = .standard) {
        for kind in HintKind.allCases {
            defaults.removeObject(forKey: doneKey(kind))
            defaults.removeObject(forKey: shownKey(kind))
            defaults.removeObject(forKey: stepKey(kind))
        }
    }
}

/// Text that names buttons (owner, 2026-12-16; `ui/GlyphText.kt`): a button in a hint or lesson text is the app's glyph for the input in
/// use, inline at the text's size, never its letter; a gesture or a key word is bold. In the string a button is a token, `{B}`, and a
/// bold word `**word**` (``parse(_:)``); the tokens are the same in every language.
enum GlyphText {
    /// An inline glyph's circle in the text's em: about the text's line (owner, 2026-12-18: at ≈ 1.15 × the cap height the glyphs in a
    /// hint were too small to read on a handheld; `GlyphText.kt · GLYPH_EM`; docs/DESIGN_SYSTEM.md "Input glyphs in text").
    static let glyphEm = 1.25
    /// The air between an inline glyph's circle and the text beside it, in the text's em (owner, 2026-12-19; `GlyphText.kt:33 · AIR_EM`).
    static let airEm = 0.35
    /// The air between an inline glyph's circle and the next line's circle, in the text's em (owner, 2026-12-19: .35 em down still read
    /// tight; `GlyphText.kt:39 · LINE_AIR_EM`): a text with a glyph has lines at least ``lineEm`` apart.
    static let lineAirEm = 0.55
    /// The least line height of a text with a glyph, in its em: the circle and ``lineAirEm``, 1.8 em (`GlyphText.kt:42 · LINE_EM`).
    static let lineEm = glyphEm + lineAirEm

    /// A piece of the text: plain, bold, or a button's glyph.
    enum Part: Sendable, Hashable {
        case plain(String)
        case bold(String)
        case button(HintButton)
    }

    /// The buttons a token names: the pad's places (drawn for the pad in use, a keyboard's key, a remote's key), Guide and the system's Back.
    static let tokens: [String: HintButton] = [
        "A": .pad(.south), "B": .pad(.east), "X": .pad(.west), "Y": .pad(.north),
        "MENU_L": .pad(.menuLeft), "MENU_R": .pad(.menuRight), "DOWN": .dpadDown, "MOVE": .dpadHorizontal,
        "GUIDE": .pad(.guide), "BACK": .icon(Symbols.arrowBack),
    ]

    nonisolated(unsafe) private static let pattern = /\{([A-Z_]+)\}|\*\*(.+?)\*\*/

    /// [text] in parts: `{B}` a button (unknown tokens stay as written), `**word**` bold, the rest plain.
    static func parse(_ text: String) -> [Part] {
        var parts: [Part] = []
        var at = text.startIndex
        for match in text.matches(of: pattern) {
            if match.range.lowerBound > at { parts.append(.plain(String(text[at..<match.range.lowerBound]))) }
            if let token = match.output.1 {
                parts.append(tokens[String(token)].map(Part.button) ?? .plain(String(text[match.range])))
            } else if let bold = match.output.2 {
                parts.append(.bold(String(bold)))
            }
            at = match.range.upperBound
        }
        if at < text.endIndex { parts.append(.plain(String(text[at...]))) }
        return parts
    }

    /// The controls drawn beside a hint's [text] or a row's (`FirstUseHint.kt · FirstUseHints.sideGlyphs`): [glyphs], or none where the
    /// text names buttons itself (a `{B}` token). A key is named in one place only (Steam Deck, 2026-12-19: "Scroll or press ↓ / S" with
    /// "↓ / S / wheel" again at the bubble's end): the text keeps the keys, the side cluster stays only for a text without glyphs (a
    /// gesture, a key named by its label), for every input.
    static func sideGlyphs(_ text: String, _ glyphs: [[HintButton]]) -> [[HintButton]] {
        if glyphs.isEmpty { return [] }
        let named = parse(text).contains { if case .button = $0 { true } else { false } }
        return named ? [] : glyphs
    }

    /// [text] without its markup, the buttons as [name] calls them (for measuring and for screen readers).
    static func plain(_ text: String, name: (HintButton) -> String = { _ in "" }) -> String {
        parse(text).map { part in
            switch part {
            case .plain(let s), .bold(let s): s
            case .button(let button): name(button)
            }
        }.joined()
    }
}
