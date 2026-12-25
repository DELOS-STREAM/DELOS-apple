import CoreGraphics

/// The side of the card its caret sits on: `left` for a card to the right of its element, `top` for one below it.
enum CaretSide: Sendable {
    case none, left, right, top, bottom
}

/// Geometry of the context menu card, stage pixels (`ContextMenuLayout` of DELOS for Android; its docs/gui/
/// MENUS_AND_SETTINGS.md, "Context menu").
enum ContextMenuLayout {
    static let corner = 34.0
    static let padding = 14.0
    static let minWidth = 470.0
    static let maxWidth = 640.0

    /// The caret (the shared ``CardCaret``): ``caretWidth`` along the card's edge; ``caretDepth`` is its nominal distance for the placement
    /// (the room around the card, 30 as on Android), the drawn tip is ``CardCaret/depth`` out of the card.
    static let caretWidth = CardCaret.width
    static let caretDepth = 30.0
    /// The caret keeps this far from the card's corners (the stream popover's `CARET_MIN_INSET`).
    static let caretInset = CardCaret.minInset
    /// The caret's tip relative to the element's edge: negative reaches into the element (half the caret over the
    /// element with its 10 px focus ring).
    static let tipGap = -5.0

    /// The card keeps this far from the stage's sides; a compact stage ``compactMargin`` (its stage is too small for 60).
    static let marginX = 60.0
    static let compactMargin = Compact.margin

    /// The card's top and bottom limits: the content area (docs/DESIGN_SYSTEM.md L1–L2 of DELOS for Android;
    /// `ContextMenuPlacement.kt · ContextMenuLayout.area`) of a stage [stageHeight] high with the cutout
    /// [safeTop] / [safeBottom]: the rule's gap under the status bar and above the hint bar (which shows what A and B do in the menu).
    /// A taller menu scrolls inside the card.
    static func area(stageHeight: Double, safeTop: Double = 0, safeBottom: Double = 0) -> ContentArea {
        ContentArea(stageHeight: stageHeight, safeTop: safeTop, safeBottom: safeBottom, header: .statusBar, footer: .hintBar)
    }

    /// ``area(stageHeight:safeTop:safeBottom:)`` of [stage]; iPhone Duo's own beside its rail.
    static func area(_ stage: Stage) -> ContentArea {
        stage.duo == nil && !stage.footerless ? area(stageHeight: stage.height, safeTop: stage.safe.top, safeBottom: stage.safe.bottom) : stage.contentArea()
    }

    /// The widest card on [stage].
    static func maxWidth(_ stage: Stage) -> Double {
        if stage.duoSide != nil { return duoMaxWidth }
        return stage.duo == nil ? maxWidth : min(duoMaxWidth, stage.width - stage.safe.trailing - 2 * duoMargin)
    }
    /// iPhone Duo: from the display's edge and from the rail.
    static let duoMargin = 24.0, duoMaxWidth = 760.0

    /// The tallest card: the stage's height between its top limit [marginY] and its bottom one [marginBottom].
    static func maxHeight(stageHeight: Double, marginY: Double, marginBottom: Double) -> Double {
        stageHeight - marginY - marginBottom
    }

    /// Where a card without an element to point at sits.
    static let fallbackX = 760.0
    static let fallbackY = 300.0

    static let rowHeight = 64.0
    /// The gap between two rows (``FocusSpacing``): the focused row's plate and ring lie inside it and it does not grow,
    /// so only the clearance is needed.
    static let rowGap = FocusSpacing.clearance
    static let rowRadius = 28.0
    static let rowRing = 3.0
}

/// Where the card is, stage pixels: its top-left corner, the side its caret is on, the caret's center along that edge
/// from the card's top-left corner, and the caret's tip, which the card opens from.
struct MenuPlacement: Equatable, Sendable {
    let x: Double
    let y: Double
    let side: CaretSide
    let caret: Double
    let tipX: Double
    let tipY: Double
}

private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), max(low, high)) }

/// The card of size [w] × [h] for the element [anchor] (stage pixels; `placeContextMenu` of DELOS for Android). Beside
/// the element by default: to its right with the caret on the card's left, flipped to its left when it would leave the
/// stage, vertically centered on the element and kept inside the margins of the stage. With [below] under the element,
/// centered on it, caret on top; when it does not fit there but fits above (and not [underOnly]), above it with the caret
/// on the bottom; when it fits neither, pushed up from the bottom edge over the element, or with [besideWhenCramped] (a
/// compact stage, where that would cover the element) beside it like a card that is not [below]. [underOnly] is for an
/// element under a heading (the Devices screen's PCs): a card above would cover the heading, so it stays under the
/// element as on DELOS for Android, whose 16:9 stage never has the room above.
func placeContextMenu(
    anchor: CGRect?, w: Double, h: Double, below: Bool, stageW: Double, stageH: Double,
    marginX: Double = ContextMenuLayout.marginX, marginY: Double? = nil, marginBottom: Double? = nil,
    besideWhenCramped: Bool = false, underOnly: Bool = false
) -> MenuPlacement {
    typealias L = ContextMenuLayout
    let marginY = marginY ?? ContextMenuLayout.area(stageHeight: stageH).top
    let bottomLimit = stageH - (marginBottom ?? ContextMenuLayout.area(stageHeight: stageH).bottom)
    guard let anchor else {
        let x = clamp(L.fallbackX, marginX, stageW - marginX - w)
        let y = clamp(L.fallbackY, marginY, bottomLimit - h)
        return MenuPlacement(x: x, y: y, side: .none, caret: 0, tipX: x, tipY: y)
    }
    let reach = L.tipGap + L.caretDepth
    if below {
        let x = clamp(anchor.midX - w / 2, marginX, stageW - marginX - w)
        let caret = caretAlong(anchor.midX - x, length: w)
        let under = anchor.maxY + reach
        let fitsUnder = under + h <= bottomLimit
        let fitsAbove = !underOnly && anchor.minY - reach - h >= marginY
        if fitsUnder || (!fitsAbove && !besideWhenCramped) {
            let y = min(under, max(bottomLimit - h, marginY))
            return MenuPlacement(x: x, y: y, side: .top, caret: caret, tipX: x + caret, tipY: y - L.caretDepth)
        }
        if fitsAbove {
            let y = anchor.minY - reach - h
            return MenuPlacement(x: x, y: y, side: .bottom, caret: caret, tipX: x + caret, tipY: y + h + L.caretDepth)
        }
        // Neither under nor above the element (a short compact stage): beside it, as every other card, instead of over it
    }
    let y = clamp(anchor.midY - h / 2, marginY, bottomLimit - h)
    let caret = caretAlong(anchor.midY - y, length: h)
    let right = anchor.maxX + reach
    if right + w <= stageW - marginX || anchor.minX - reach - w < marginX {
        let x = min(right, max(stageW - marginX - w, marginX))
        return MenuPlacement(x: x, y: y, side: .left, caret: caret, tipX: x - L.caretDepth, tipY: y + caret)
    }
    let x = anchor.minX - reach - w
    return MenuPlacement(x: x, y: y, side: .right, caret: caret, tipX: x + w + L.caretDepth, tipY: y + caret)
}

/// The menu on the unfolded iPhone Duo: it never lies over its element while there is room beside, over or under it, and keeps clear of its focus
/// ring.
enum DuoMenuPlacement {
    /// From the element to the card, the caret between them.
    static let reach = 14 + ContextMenuLayout.caretDepth
    /// Over it: a circle's ring reaches past its item there, where no name is.
    static let reachOver = 28 + ContextMenuLayout.caretDepth
    /// The card's header at its tallest: a tile with a status line and a title.
    static let header = 104.0
    /// The least rows a card squeezed over or under its element shows.
    static let leastRows = 3
    /// A card farther than this from its element has no caret, stage pixels.
    static let caretReach = 60.0

    /// The height of a card with [rows] rows.
    static func height(rows: Int) -> Double {
        2 * ContextMenuLayout.padding + header + 8 + Double(rows) * (ContextMenuLayout.rowHeight + ContextMenuLayout.rowGap) - ContextMenuLayout.rowGap
    }

    enum Side: CaseIterable { case right, left, over, under }

    /// The sides of [anchor] in [area] with the whole room for a card [size], the ones the menu likes best first.
    static func sides(_ anchor: CGRect, size: CGSize, area: CGRect, below: Bool, underOnly: Bool) -> [Side] {
        let order: [Side] = underOnly ? [.under, .right, .left, .over] : below ? [.under, .over, .right, .left] : [.right, .left, .over, .under]
        return order.filter { size.width <= area.width && size.height <= area.height && size.width <= room($0, anchor, area).width && size.height <= room($0, anchor, area).height }
    }

    private static func room(_ side: Side, _ anchor: CGRect, _ area: CGRect) -> CGSize {
        switch side {
        case .right: CGSize(width: area.maxX - anchor.maxX - reach, height: area.height)
        case .left: CGSize(width: anchor.minX - reach - area.minX, height: area.height)
        case .over: CGSize(width: area.width, height: anchor.minY - reachOver - area.minY)
        case .under: CGSize(width: area.width, height: area.maxY - anchor.maxY - reach)
        }
    }

    /// The card [size] beside, over or under [anchor], and the tallest it may be there; nil where no side has the room for ``leastRows``.
    static func place(_ anchor: CGRect, size: CGSize, natural: Double, area: CGRect, below: Bool, underOnly: Bool) -> (place: MenuPlacement, height: Double)? {
        let whole = CGSize(width: size.width, height: min(natural, area.height))
        let side: Side
        if let first = sides(anchor, size: whole, area: area, below: below, underOnly: underOnly).first { side = first } else {
            let best: Side = room(.over, anchor, area).height > room(.under, anchor, area).height ? .over : .under
            guard room(best, anchor, area).height >= height(rows: leastRows) else { return nil }
            side = best
        }
        let most = min(room(side, anchor, area).height, area.height), w = size.width, h = min(size.height, most)
        let depth = ContextMenuLayout.caretDepth
        func hold(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), max(low, high)) }
        switch side {
        case .right, .left:
            let y = hold(anchor.midY - h / 2, area.minY, area.maxY - h), right = side == .right
            // The element may be in the other half, beyond the fold
            let x = right ? max(anchor.maxX + reach, area.minX) : min(anchor.minX - reach - w, area.maxX - w)
            let far = (right ? x - anchor.maxX : anchor.minX - x - w) > caretReach, caret = caretAlong(anchor.midY - y, length: h)
            return (MenuPlacement(x: x, y: y, side: far ? .none : right ? .left : .right, caret: caret, tipX: right ? x - depth : x + w + depth, tipY: y + caret), most)
        case .over, .under:
            let x = hold(anchor.midX - w / 2, area.minX, area.maxX - w), over = side == .over
            let y = over ? min(anchor.minY - reachOver, area.maxY) - h : max(anchor.maxY + reach, area.minY)
            let far = (over ? anchor.minY - y - h : y - anchor.maxY) > caretReach, caret = caretAlong(anchor.midX - x, length: w)
            return (MenuPlacement(x: x, y: y, side: far ? .none : over ? .bottom : .top, caret: caret, tipX: x + caret, tipY: over ? y + h + depth : y - depth), most)
        }
    }

    /// How high the scrolling rows are in [room]: the last one in sight is cut in half, so they show that they go on.
    static func cut(_ room: Double) -> Double {
        let row = ContextMenuLayout.rowHeight + ContextMenuLayout.rowGap
        return min((((room - 6) / row - 0.5).rounded(.down) + 0.5) * row + 6, room)
    }
}

/// The caret's center along an edge of [length]: the element's center [at], kept ``ContextMenuLayout/caretInset`` from
/// both corners.
func caretAlong(_ at: Double, length: Double) -> Double {
    clamp(at, ContextMenuLayout.caretInset, length - ContextMenuLayout.caretInset)
}

/// The submenus of a context menu (`MenuPath` of DELOS for Android): a path is the index of the opened item at each
/// level, empty at the menu itself. A path that no longer fits the items (they changed) resolves as far as it goes.
enum MenuPath {
    /// The items shown at [path].
    static func items(_ root: [MenuItem], _ path: [Int]) -> [MenuItem] {
        var items = root
        for index in path {
            guard items.indices.contains(index), let children = items[index].children else { break }
            items = children
        }
        return items
    }

    /// The item whose children [path] shows, nil at the root.
    static func parent(_ root: [MenuItem], _ path: [Int]) -> MenuItem? {
        var items = root
        var parent: MenuItem?
        for index in path {
            guard items.indices.contains(index), let children = items[index].children else { break }
            parent = items[index]
            items = children
        }
        return parent
    }

    /// The path after choosing the item [index] of [path]: one level deeper when it has children, else nil (it is an
    /// action).
    static func open(_ root: [MenuItem], _ path: [Int], _ index: Int) -> [Int]? {
        let items = items(root, path)
        guard items.indices.contains(index), items[index].children != nil else { return nil }
        return path + [index]
    }

    /// One level up.
    static func back(_ path: [Int]) -> [Int] { Array(path.dropLast()) }
}
