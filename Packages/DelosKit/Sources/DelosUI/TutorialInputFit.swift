import Foundation

/// How "How do you play?" fits its content area (owner, 2026-12-13; port of `TutorialInputFit`, DELOS for Android
/// `shell/screens/TutorialInputFit.kt`): the block of kicker, heading, note and the two choice cards, including the focused card's
/// growth and ring, stays inside the window minus the header and the footer (the hint bar) minus ``CenterColumnLayout/margin``
/// (Android `Compact.MARGIN`) of clear space on both sides, centred there.
///
/// It fits by scaling only the cards and their icons by one factor (``Fit/card``); the text and the gaps keep their size. The
/// cards stop shrinking where a card's title would come closer than ``iconGap`` to its icon; when the block still does not fit,
/// the whole block scales by ``Fit/block`` (text included). All sizes in stage pixels.
enum TutorialInputFit {
    static let cardWidth = 560.0
    static let cardHeight = 440.0
    static let cardCorner = 40.0
    static let cardPadding = 48.0
    static let cardIcon = 150.0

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

    /// [card] scales the cards and their icons; [block] the whole block; [top] is where the block starts.
    struct Fit: Equatable {
        let card: Double
        let block: Double
        let top: Double
    }

    /// The block's height at card scale [card]: [text] is the kicker, heading and note together, without their gaps.
    static func blockHeight(text: Double, card: Double) -> Double {
        text + gapTitle + gapNote + gapCards + cardHeight * card + reach(cardHeight * card)
    }

    /// The fit for a content area from [areaTop], [areaHeight] tall. [cardText] is the tallest card's title and note at a text
    /// width (the card's inner width); it grows as the width shrinks, so the icon gap shrinks with the card scale.
    static func fit(areaTop: Double, areaHeight: Double, text: Double, cardText: (Double) -> Double) -> Fit {
        func gap(_ card: Double) -> Double { (cardHeight - 2 * cardPadding - cardIcon) * card - cardText((cardWidth - 2 * cardPadding) * card) }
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
        let height = blockHeight(text: text, card: card)
        let block = min(areaHeight / height, 1)
        return Fit(card: card, block: block, top: areaTop + (areaHeight - height * block) / 2)
    }
}
