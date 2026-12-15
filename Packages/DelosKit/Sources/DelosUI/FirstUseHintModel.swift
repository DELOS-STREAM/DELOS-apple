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
    /// The stream menu's first opening: Hold for Guide, the Windows Back line, DELOS Pearl.
    case streamMenu = "stream_menu"
    /// The first PlayStation stream: the PS, touchpad and Create buttons of the input in hand.
    case playStation = "playstation"

    var key: String { rawValue }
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

    /// A card (rows and a note, more padding) where it has rows or asks to be one.
    var isCard: Bool { card ?? !rows.isEmpty }
}

/// Where a hint stands in the content area (stage px): over an element with a caret, or at an edge (`FirstUseHint.kt · HintPlace`).
enum HintPlace: Sendable, Hashable {
    /// Centred over [anchor] (stage px of the hint's layer), its caret pointing at the anchor's middle; [corner] the anchor's own.
    case above(HintBox, corner: Double = 26)
    /// On a square stream stage, the larger side of the anchor across the dock's upper edge.
    case dockSide(HintBox, corner: Double = 26)
    /// Beside [anchor] to its end, its caret pointing at it; over it where there is no room (Home: the focused cover).
    case aboveEnd(HintBox, corner: Double = 26)
    /// At the content area's bottom, centred (a stream).
    case bottom
    /// At the content area's top start corner (a PlayStation stream).
    case topStart

    var anchor: HintBox? {
        switch self {
        case .above(let a, _), .dockSide(let a, _), .aboveEnd(let a, _): a
        case .bottom, .topStart: nil
        }
    }

    var corner: Double {
        switch self {
        case .above(_, let c), .dockSide(_, let c), .aboveEnd(_, let c): c
        case .bottom, .topStart: 0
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
    /// The dim round a hint over the shell and over a running stream (owner, 2026-12-16).
    static let dim = 0.45
    static let dimStream = 0.25
    /// The content area's sides, the status bar's and the hint bar's edge (72 px).
    static let side = 72.0
}

/// A box in stage px.
struct HintBox: Sendable, Hashable {
    var left: Double, top: Double, right: Double, bottom: Double

    var width: Double { right - left }
    var height: Double { bottom - top }
    var midX: Double { (left + right) / 2 }
    var midY: Double { (top + bottom) / 2 }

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
    static func width(_ place: HintPlace, stageWidth: Double, safeLeft: Double, safeRight: Double) -> Double {
        let area = stageWidth - 2 * HintSize.side - safeLeft - safeRight
        switch place {
        case .aboveEnd: return min(HintSize.homeWidth, area / 2)
        case .dockSide: return min(HintSize.cardMaxWidth, area * 0.62)
        default: return area
        }
    }

    /// Home's hint width over the covers right of the focused one ([anchor]), or nil where they leave less than ``HintSize/homeMinWidth``.
    static func besideWidth(_ anchor: HintBox?, stageWidth: Double, safeRight: Double) -> Double? {
        guard let anchor else { return nil }
        let w = min(HintSize.homeWidth, stageWidth - HintSize.side - safeRight - anchor.right - HintSize.anchorGap)
        return w >= HintSize.homeMinWidth ? w : nil
    }

    static func place(_ place: HintPlace, stageWidth: Double, areaTop: Double, areaBottom: Double, safeLeft: Double, safeRight: Double,
                      hintWidth: Double, hintHeight: Double) -> HintBox {
        let left = HintSize.side + safeLeft
        let right = stageWidth - HintSize.side - safeRight
        func clampX(_ x: Double) -> Double { min(max(x, left), max(left, right - hintWidth)) }
        let x: Double, y: Double
        switch place {
        case .above(let a, _):
            x = clampX(a.midX - hintWidth / 2)
            y = max(areaTop, a.top - HintSize.anchorGap - hintHeight)
        case .aboveEnd(let a, _):
            if right - a.right - HintSize.anchorGap >= hintWidth {
                // Over the dimmed covers right of the focused one, its middle at the cover's
                x = a.right + HintSize.anchorGap
                y = min(max(a.midY - hintHeight / 2, areaTop), max(areaTop, areaBottom - hintHeight))
            } else {
                // No room beside it (a compact stage): over it, pointing down at it like ``HintPlace/above(_:corner:)``
                x = clampX(a.midX - hintWidth / 2)
                y = max(areaTop, a.top - HintSize.anchorGap - hintHeight)
            }
        case .dockSide(let a, _):
            x = a.left + a.right >= stageWidth ? left : right - hintWidth
            y = max(min(areaBottom, a.top - HintSize.anchorGap) - hintHeight, areaTop)
        case .bottom:
            x = (stageWidth - hintWidth) / 2
            y = areaBottom - hintHeight
        case .topStart:
            x = left
            y = areaTop
        }
        return HintBox(left: x, top: y, right: x + hintWidth, bottom: y + hintHeight)
    }
}

/// The outline of a hint with its caret as ONE contour (owner, 2026-12-16; `FirstUseHint.kt · HintCaretOutline`): the rounded box and a
/// tail under it with concave fillets at its base and a rounded tip, so the clip, the blur, the fill and the 1 px border all follow the
/// same line and no seam crosses the tail's base. Pure: [commands] for a box [width] × [height] (the tail included, [tip] tall), corner
/// [corner], the tail's middle at [caretX], clamped away from the corners.
enum HintCaretOutline {
    enum Command: Sendable, Hashable {
        case move(Double, Double)
        case line(Double, Double)
        case quad(Double, Double, Double, Double)
    }

    static func commands(width: Double, height: Double, corner: Double, caretX: Double, tip: Double) -> [Command] {
        let box = height - tip
        let r = min(corner, box / 2, width / 2)
        let half = tip
        let fillet = tip * 0.5
        let cx = min(max(caretX, r + half + fillet), max(r + half + fillet, width - r - half - fillet))
        let round = tip * 0.25
        return [
            .move(r, 0), .line(width - r, 0), .quad(width, 0, width, r),
            .line(width, box - r), .quad(width, box, width - r, box),
            .line(cx + half + fillet, box), .quad(cx + half, box, cx + half * 0.6, box + tip * 0.35),
            .line(cx + round, height - round), .quad(cx, height, cx - round, height - round),
            .line(cx - half * 0.6, box + tip * 0.35), .quad(cx - half, box, cx - half - fillet, box),
            .line(r, box), .quad(0, box, 0, box - r),
            .line(0, r), .quad(0, 0, r, 0),
        ]
    }
}

/// Which first-use hints ended (used or closed) and how often each showed (`settings/FirstUseHintStore.kt`); the device's, like the
/// tutorial's completion (``TutorialStore``). Replaying the tutorial shows them all again (``resetAll(_:)``).
@MainActor enum FirstUseHintStore {
    private static func doneKey(_ kind: HintKind) -> String { "hint_done_" + kind.key }
    private static func shownKey(_ kind: HintKind) -> String { "hint_shown_" + kind.key }

    /// Whether [kind] shows on this occasion.
    static func shows(_ kind: HintKind, _ defaults: UserDefaults = .standard) -> Bool {
        FirstUseHints.eligible(done: defaults.bool(forKey: doneKey(kind)), showings: defaults.integer(forKey: shownKey(kind)))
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
        }
    }
}

/// Text that names buttons (owner, 2026-12-16; `ui/GlyphText.kt`): a button in a hint or lesson text is the app's glyph for the input in
/// use, inline at the text's size, never its letter; a gesture or a key word is bold. In the string a button is a token, `{B}`, and a
/// bold word `**word**` (``parse(_:)``); the tokens are the same in every language.
enum GlyphText {
    /// An inline glyph's height in the text's em: ≈ 1.15 × a cap height of ≈ .7 em.
    static let glyphEm = 0.82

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
