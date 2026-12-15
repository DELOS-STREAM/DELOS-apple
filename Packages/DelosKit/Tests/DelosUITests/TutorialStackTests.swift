import Foundation
import Testing
@testable import DelosUI

/// The stacked choice cards of a compact stage (the stacked cases of `TutorialInputFitTest` of DELOS for Android, f1921ab56): each
/// icon beside its text, nothing overlapping, the cards giving way before the text.
@Suite struct TutorialStackTests {
    private typealias F = TutorialInputFit

    /// The stacked cards' text at a text width, English: "Controller" (Unbounded Bold 48, 6.3 em) over "A gamepad, or the built-in
    /// controls of a handheld" (Figtree 27, 650 px), the "Connected" badge 172 × 40; "Touch" (4.2 em) over a 400 px note.
    private func stackText(titleEm: Double = 6.3, badge: Bool = true, textScale: Double = 1) -> (Double) -> [F.StackText] {
        { width in
            let line = 36.45 * textScale
            return [F.StackText(titleWidth: min(titleEm * 48 * textScale, width), titleHeight: 58 * textScale,
                                noteHeight: (650 * textScale / width).rounded(.up) * line,
                                badgeWidth: badge ? 172 * textScale : 0, badgeHeight: badge ? 40 * textScale : 0),
                    F.StackText(titleWidth: 4.2 * 48 * textScale, titleHeight: 58 * textScale, noteHeight: (400 * textScale / width).rounded(.up) * line)]
        }
    }

    /// Every part of a stacked card inside its padding and ``TutorialInputFit/iconGap`` clear of the others.
    private func expectNoOverlap(_ card: F.StackCard, _ scale: Double) {
        let pad = F.cardPadding * scale
        let parts = [("icon", card.icon), ("title", card.title), ("note", card.note)] + (card.badge.map { [("badge", $0)] } ?? [])
        for i in parts.indices {
            for j in (i + 1)..<parts.count {
                let (a, first) = parts[i], (b, second) = parts[j]
                if a == "title" && b == "note" { #expect(second.top - first.bottom >= F.textGap - 0.01) }
                else { #expect(first.clear(second, gap: F.iconGap - 0.01), "\(a) and \(b)") }
            }
        }
        for (name, part) in parts where name != "badge" {
            #expect(part.left >= pad - 0.01 && part.top >= pad - 0.01 && part.right <= card.width - pad + 0.01 && part.bottom <= card.height - pad + 0.01, "\(name)")
        }
    }

    /// A compact stage's area: the stage height minus the edge's 64 and the hint bar's 74 + 56.
    private func compactArea(_ stageHeight: Double) -> Double { stageHeight - 64 - 130 }

    @Test func theStackedCardsKeepTheIconBesideTheTitleOnEveryCompactStage() {
        // The 1:1 handheld (1116 tall) and the Thor's lower screen (957), at every interface size
        for stageHeight in [1116.0, 957] {
            for textScale in [1.0, 1.1, 1.2, 1.3] {
                let stack = F.stackFit(areaTop: 64, areaHeight: compactArea(stageHeight), text: 200 * textScale, width: 760,
                                       icon: F.stackIcon * textScale, measure: stackText(textScale: textScale))
                #expect(stack.fit.card >= F.stackMinScale)
                for card in stack.cards {
                    expectNoOverlap(card, stack.fit.card)
                    #expect(card.height == stack.cards[0].height)
                }
                let height = F.stackHeight(text: 200 * textScale, card: stack.cards[0].height) * stack.fit.block
                if stack.fit.block < 1 { #expect(abs(height - compactArea(stageHeight)) < 0.01) } else { #expect(height <= compactArea(stageHeight) + 0.01) }
                #expect(stack.fit.top >= 64 - 0.01)
                #expect(stack.gap >= F.minGap(stack.cards[0].height))
            }
        }
    }

    @Test func theStackedCardsGiveWayBeforeTheText() {
        // The Thor's lower screen at interface size 1: the padding and the icon shrink, the text keeps its size
        let stack = F.stackFit(areaTop: 64, areaHeight: compactArea(957), text: 200, width: 760, icon: F.stackIcon, measure: stackText())
        #expect(stack.fit.card < 1)
        #expect(stack.fit.block == 1)
        #expect(F.stackHeight(text: 200, card: stack.cards[0].height) <= compactArea(957) + 0.01)
    }

    @Test func aTitleReachingUnderTheBadgeGoesBelowIt() {
        // A 10 em title runs under the badge: the text starts the gap below it
        let textWidth = F.stackTextWidth(width: 760, icon: F.stackIcon, scale: 1)
        let cards = F.stack(width: 760, icon: F.stackIcon, cards: stackText(titleEm: 10)(textWidth))
        let badge = cards[0].badge!
        #expect(abs(cards[0].title.top - (badge.bottom + F.iconGap)) < 0.01)
        expectNoOverlap(cards[0], 1)
        // A short title beside the badge keeps the card low
        let short = F.stack(width: 760, icon: F.stackIcon, cards: stackText(titleEm: 4)(textWidth))
        #expect(short[0].height < cards[0].height)
        expectNoOverlap(short[0], 1)
    }
}

/// The tutorial's demo covers set "Your game" as Home's covers set a title (``CoverTitle``; Android `TutorialCoverTitleTest`): at
/// every size the tutorial uses and every interface size, the longest word fits the cover's line, so the title breaks only between
/// words (owner, 2026-12-15: it showed "Your / gam / e" on every shape).
@Suite struct TutorialCoverTitleTests {
    /// The words of tutorial_game in the languages Unbounded covers, in em: the advances of unbounded.ttf at weight 600 (fontTools,
    /// no kerning). Japanese, Korean and Chinese fall back to the system font and break between characters.
    private let wordEm: [String: Double] = [
        "Your": 3.002, "game": 3.544, "Tvoje": 3.383, "hra": 2.125, "Dein": 2.73, "Spiel": 2.979, "Tu": 1.576,
        "juego": 3.389, "Ton": 2.373, "jeu": 1.799, "Seu": 2.327, "jogo": 2.68, "Твоя": 3.071, "гра": 2.182,
    ]

    @Test func noWordOfTheDemoCoverTitleIsBroken() {
        let widest = wordEm.values.max()!
        for scale in [TutorialCovers.row, TutorialCovers.strip] {
            for textScale in [1.0, 1.1, 1.2, 1.3] {
                let title = CoverTitle.of(scale)
                let room = HomeCompact.tile * scale - 2 * title.inset
                let full = title.size * textScale
                let size = title.fit ? CoverTitle.fitSize(full, room: room, widest: widest * full) : full
                #expect(widest * size <= room, "cover at \(scale), interface \(textScale)")
            }
        }
    }
}
