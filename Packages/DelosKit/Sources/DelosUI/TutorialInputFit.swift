import Foundation

/// How "How do you play?" fits its content area (owner, 2026-12-13; port of `TutorialInputFit`, DELOS for Android
/// `shell/screens/TutorialInputFit.kt`): the block of kicker, heading, note and the two choice cards, including the focused card's
/// growth and ring, stays inside the window minus the header and the footer (the hint bar) minus ``CenterColumnLayout/margin``
/// (Android `Compact.MARGIN`) of clear space on both sides, centred there.
///
/// It fits by scaling only the cards and their icons by one factor (``Fit/card``); the text and the gaps keep their size. The
/// cards stop shrinking where a card's title would come closer than ``iconGap`` to its icon; when the block still does not fit,
/// the whole block scales by ``Fit/block`` (text included). All sizes in stage pixels.
///
/// A compact stage stacks the cards (``stack(width:icon:cards:scale:)``): each card's icon stands beside its text, ``iconGap``
/// apart, the text clear of the "Connected" badge by the same gap, and the card as tall as its tallest content; the block then fits
/// by ``stackFit(areaTop:areaHeight:text:width:icon:measure:)``.
enum TutorialInputFit {
    static let cardWidth = 560.0
    /// The choice cards' title: one calm line, a step under the page heading (owner, 2026-12-15: the 48 titles were needlessly big).
    static let title = 36.0
    static let compactTitle = 30.0
    static let compactHeading = 48.0
    /// How much of the note the side header measures: its first 14 characters (`INTRO_MEASURE`).
    static let introMeasure = 14

    /// A square stage (within 5 %) keeps the cards stacked under the heading (`preferStack`).
    static func preferStack(width: Double, height: Double) -> Bool { width >= height * 0.95 && width <= height * 1.05 }

    /// The side header holds its heading, kicker and the note's first characters (`headerFits`).
    static func headerFits(room: Double, headingWidth: Double, kickerWidth: Double, introMeasure: Double) -> Bool {
        room >= max(headingWidth, kickerWidth, introMeasure)
    }

    /// As in CoverTitle, the widest whole word determines a layout's least title width (`titleFits`).
    static func titleFits(_ title: String, room: Double, wordWidth: (String) -> Double) -> Bool {
        title.split(separator: " ").allSatisfy { wordWidth(String($0)) <= room }
    }
    static let cardHeight = 440.0
    static let cardCorner = 40.0
    static let cardPadding = 48.0
    static let cardIcon = 150.0
    /// The least a side-by-side card's icon gives way to its text at card scale 1: half its size at interface size 1.
    static let cardIconMin = cardIcon / 2

    /// Heading under the kicker, note under the heading, cards under the note.
    static let gapTitle = 18.0
    static let gapNote = 18.0
    static let gapCards = 70.0

    /// Clear space between a card's icon and its title: the gap between neighbouring blocks (SCREEN_SHAPES.md 6.1, rule 3).
    static let iconGap = 24.0

    /// Android's focus look of the card (`TutorialInputFit.kt · LOOK`, `FocusLook(scale = 1.05f, outset = 5f, band = 5f)`):
    /// how far the focused card reaches past its edge, a card [size] long (`FocusLook.reach`).
    static let focusScale = 1.05
    static let focusRing = 10.0
    static func reach(_ size: Double) -> Double { (focusScale - 1) * size / 2 + focusScale * focusRing }

    /// [card] scales the cards and their icons; [block] the whole block; [top] is where the block starts; [icon] is the side-by-side
    /// card's icon at card scale 1 as a share of its full size (``cardIcon`` × the interface size), under 1 where the card's text
    /// needs the room.
    struct Fit: Equatable {
        let card: Double
        let block: Double
        let top: Double
        var icon = 1.0
    }

    /// The block's height at card scale [card]: [text] is the kicker, heading and note together, without their gaps.
    static func blockHeight(text: Double, card: Double) -> Double {
        text + gapTitle + gapNote + gapCards + cardHeight * card + reach(cardHeight * card)
    }

    /// The fit for a content area from [areaTop], [areaHeight] tall. [cardText] is the tallest card's title and note at a text
    /// width (the card's inner width); it grows as the width shrinks, so the icon gap shrinks with the card scale. [icon] is the icon
    /// as drawn at card scale 1 (``cardIcon`` × the interface size): where the full-size card's text comes within ``iconGap`` of it,
    /// it gives way first, down to ``cardIconMin`` (Android TutorialInputFit.kt, Fable's audit #5).
    static func fit(areaTop: Double, areaHeight: Double, text: Double, icon: Double, cardText: (Double) -> Double) -> Fit {
        let glyph = max(min(icon, cardHeight - 2 * cardPadding - cardText(cardWidth - 2 * cardPadding) - iconGap), min(icon, cardIconMin))
        func gap(_ card: Double) -> Double { (cardHeight - 2 * cardPadding - glyph) * card - cardText((cardWidth - 2 * cardPadding) * card) }
        // The block grows linearly with the card scale: the ring's fixed part plus the card and its growth per unit of scale
        let ring = reach(0)
        var card = min((areaHeight - text - gapTitle - gapNote - gapCards - ring) / (cardHeight + reach(cardHeight) - ring), 1)
        if card < 1, gap(card) < iconGap {
            // The smallest card scale that keeps the icon gap: the gap grows with the scale, so halve the interval
            var low = max(card, 0), high = 1.0
            for _ in 0..<16 {
                let mid = (low + high) / 2
                if gap(mid) >= iconGap { high = mid } else { low = mid }
            }
            card = high
        }
        var fit = place(areaTop: areaTop, areaHeight: areaHeight, height: blockHeight(text: text, card: card), card: card)
        fit.icon = glyph / icon
        return fit
    }

    /// A block [height] tall centred in the area, scaled down as a whole where it is taller.
    private static func place(areaTop: Double, areaHeight: Double, height: Double, card: Double) -> Fit {
        let block = min(areaHeight / height, 1)
        return Fit(card: card, block: block, top: areaTop + (areaHeight - height * block) / 2)
    }

    // MARK: Stacked cards (compact)

    /// The least gap between two focused cards [size] long on the axis (Android `LOOK.minGap`).
    static func minGap(_ size: Double) -> Double { FocusSpacing.gap(reach: reach(size)) }

    /// A card's title over its note.
    static let textGap = 12.0

    /// The badge's distance from the card's top and end edges at card scale 1.
    static let badgeInset = 44.0

    /// The stacked cards (compact): their widest, their icon at interface size 1, the gap under the note and between the cards.
    static let stackWidth = 760.0
    static let stackIcon = 110.0
    static let stackGapCards = 50.0
    static let stackGap = 48.0
    static let sideGap = 64.0
    static let scrollFade = 40.0

    /// The stacked cards' smallest scale: their padding stays at least ``iconGap``, the gap between neighbouring blocks.
    static let stackMinScale = iconGap / cardPadding

    /// A part of a card, from its top-left corner.
    struct Bounds: Equatable {
        let left: Double, top: Double, right: Double, bottom: Double

        /// Whether [other] stays at least [gap] away from this on some side.
        func clear(_ other: Bounds, gap: Double) -> Bool {
            left >= other.right + gap || other.left >= right + gap || top >= other.bottom + gap || other.top >= bottom + gap
        }
    }

    /// A stacked card's content as measured at ``stackTextWidth(width:icon:scale:)``: its title's width and height, its note's
    /// height and its badge's size (0 × 0 without one).
    struct StackText: Equatable {
        var titleWidth: Double, titleHeight: Double, noteHeight: Double, badgeWidth = 0.0, badgeHeight = 0.0
        /// The brief card: the title alone, no note.
        var brief = false
        var height: Double { titleHeight + (brief ? 0 : textGap + noteHeight) }
    }

    /// A stacked card [width] × [height] and its parts; the title and the note start at [text]'s left and top, [text] as wide as they wrap.
    struct StackCard: Equatable {
        let width: Double, height: Double
        let icon: Bounds, text: Bounds, title: Bounds, note: Bounds, badge: Bounds?
    }

    /// The stacked cards laid out at card scale ``Fit/card`` and how their block fits ([fit]); [gap] is between the two cards.
    struct Stack: Equatable {
        let cards: [StackCard]
        let fit: Fit
        var gap: Double { stackGap(cards[0].height) }
    }

    /// The stacked cards' width in a stage [stageWidth] wide with [sides] of cutout: at most ``stackWidth``, the focused card clear of
    /// the margins.
    static func stackWidth(stageWidth: Double, sides: Double) -> Double {
        min(stackWidth, stageWidth - sides - 2 * (Compact.margin + reach(stackWidth)))
    }

    /// The width a stacked card [width] wide leaves its text beside an [icon] that size at card scale [scale].
    static func stackTextWidth(width: Double, icon: Double, scale: Double) -> Double { width - 2 * cardPadding * scale - icon * scale - iconGap }

    /// The stacked cards [width] wide at card [scale] (padding, icon, badge inset) with an [icon] that size at scale 1
    /// (TutorialInputFit.kt `stack`): the icon and the text side by side, ``iconGap`` apart. [centered] (stacked under each other): the
    /// icon and the text block centred in the card, the "Connected" badge on the title's line at the right where the title leaves room
    /// for it, else in the card's top right corner with the block under it only where the title would run into it; all cards as tall as
    /// the tallest. Not [centered] (beside a heading): every card puts its title on the same line under the badge line, its icon
    /// centred on that line.
    static func stack(width: Double, icon: Double, cards: [StackText], scale: Double = 1, centered: Bool = true) -> [StackCard] {
        let pad = cardPadding * scale, glyph = icon * scale, inset = badgeInset * scale
        let textLeft = pad + glyph + iconGap
        let tallest = cards.map { max(glyph, $0.height) }.max() ?? 0
        let top = centered ? pad : cards.map { $0.badgeWidth > 0 ? max(pad, inset + $0.badgeHeight + iconGap) : pad }.max() ?? pad
        func inline(_ card: StackText) -> Bool {
            card.badgeWidth <= 0 || (textLeft + card.titleWidth + iconGap <= width - pad - card.badgeWidth
                && (card.brief || (card.titleHeight - card.badgeHeight) / 2 + textGap >= iconGap))
        }
        func corner(_ card: StackText) -> Bounds {
            Bounds(left: width - inset - card.badgeWidth, top: inset, right: width - inset, bottom: inset + card.badgeHeight)
        }
        func crowds(_ card: StackText, _ textTop: Double) -> Bool {
            !inline(card) && !Bounds(left: textLeft, top: textTop, right: textLeft + card.titleWidth, bottom: textTop + card.titleHeight)
                .clear(corner(card), gap: iconGap)
        }
        func height(_ card: StackText) -> Double {
            let centred = pad + max(glyph, card.height) + pad
            let textTop = (centred - card.height) / 2
            return crowds(card, textTop) ? max(centred, inset + card.badgeHeight + iconGap + card.height + pad) : centred
        }
        func parts(_ card: StackText, height: Double, textTop: Double, iconTop: Double, badge: Bounds?) -> StackCard {
            let title = Bounds(left: textLeft, top: textTop, right: textLeft + card.titleWidth, bottom: textTop + card.titleHeight)
            let noteTop = title.bottom + (card.brief ? 0 : textGap)
            let note = Bounds(left: textLeft, top: noteTop, right: width - pad, bottom: noteTop + card.noteHeight)
            return StackCard(width: width, height: height, icon: Bounds(left: pad, top: iconTop, right: pad + glyph, bottom: iconTop + glyph),
                             text: Bounds(left: textLeft, top: textTop, right: width - pad, bottom: textTop + card.height),
                             title: title, note: note, badge: badge)
        }
        if centered {
            let h = cards.map(height).max() ?? 0
            return cards.map { card in
                let centredTop = (h - card.height) / 2
                let textTop = crowds(card, centredTop) ? max(centredTop, inset + card.badgeHeight + iconGap) : centredTop
                let badge: Bounds? = card.badgeWidth <= 0 ? nil : inline(card)
                    ? Bounds(left: width - pad - card.badgeWidth, top: textTop + (card.titleHeight - card.badgeHeight) / 2,
                             right: width - pad, bottom: textTop + (card.titleHeight + card.badgeHeight) / 2)
                    : corner(card)
                return parts(card, height: h, textTop: textTop, iconTop: (h - glyph) / 2, badge: badge)
            }
        }
        let h = top + tallest + pad
        return cards.map { card in
            parts(card, height: h, textTop: top, iconTop: max(top, top + card.titleHeight / 2 - glyph / 2),
                  badge: card.badgeWidth > 0 ? corner(card) : nil)
        }
    }

    /// The gap between the stacked cards [height] tall: ``stackGap``, or more where the focused card's reach needs it (L4).
    static func stackGap(_ height: Double) -> Double { max(stackGap, minGap(height)) }

    /// The stacked block's height: the text [text] tall without its gaps over [count] cards [card] tall, the focused one's reach
    /// included.
    static func stackHeight(text: Double, card: Double, count: Int = 2) -> Double {
        text + gapTitle + gapNote + stackGapCards + Double(count) * card + Double(count - 1) * stackGap(card) + reach(card)
    }

    /// The gap between side-by-side cards.
    static let gapRow = 64.0

    /// Whether [count] cards side by side at card scale [card] fit a content area [width] wide, the focused one's reach included; where
    /// they do not (three cards on a narrow stage, L6), the cards stack (``stackFit(areaTop:areaHeight:text:width:icon:measure:)``).
    static func rowFits(count: Int, card: Double, width: Double) -> Bool {
        Double(count) * cardWidth * card + Double(count - 1) * gapRow + 2 * reach(cardHeight * card) <= width
    }

    /// The stacked cards [width] wide with an [icon] that size, fitted to a content area from [areaTop], [areaHeight] tall under the
    /// text [text] tall: the cards' padding and icon shrink (down to ``stackMinScale``) until the block fits; when it still does not,
    /// the whole block scales. [measure] gives both cards' text at a text width (it wraps as the icon and padding shrink).
    static func stackFit(areaTop: Double, areaHeight: Double, text: Double, width: Double, icon: Double,
                         measure: (Double) -> [StackText]) -> Stack {
        func at(_ scale: Double) -> [StackCard] {
            stack(width: width, icon: icon, cards: measure(stackTextWidth(width: width, icon: icon, scale: scale)), scale: scale)
        }
        func fits(_ cards: [StackCard]) -> Bool { stackHeight(text: text, card: cards[0].height, count: cards.count) <= areaHeight }
        var scale = 1.0
        var cards = at(1)
        if !fits(cards) {
            // The block grows with the card scale (the text wraps less as it shrinks, never more): halve the interval
            var low = stackMinScale, high = 1.0
            if fits(at(low)) {
                for _ in 0..<16 {
                    let mid = (low + high) / 2
                    if fits(at(mid)) { low = mid } else { high = mid }
                }
            }
            scale = low
            cards = at(scale)
        }
        return Stack(cards: cards, fit: place(areaTop: areaTop, areaHeight: areaHeight, height: stackHeight(text: text, card: cards[0].height, count: cards.count), card: scale))
    }
}
