import Foundation
import ImageIO
import Testing
@testable import DelosUI

/// What Home shows of a focus that is on its way (``HomeFollow``), and the bars that stand in (``HeldInfo``).
@MainActor @Suite struct HeldInfoTests {
    private let ids = Array(1...20)
    private let origin = Date(timeIntervalSinceReferenceDate: 0)

    private func step(_ follow: HomeFollow, to index: Int, at ms: Double, holding: Bool = false, ids: [Int]? = nil) {
        let ids = ids ?? self.ids
        follow.update(focused: ids[index], index: index, ids: ids, holding: holding, slides: true, now: origin.addingTimeInterval(ms / 1000))
    }

    @Test func aHeldDirectionShowsNothingOfTheGamesItPasses() {
        let follow = HomeFollow()
        step(follow, to: 0, at: 0)
        step(follow, to: 1, at: 1000)
        #expect(follow.shown == 2 && follow.rested == 2 && !follow.passing && follow.travel == 1)
        for i in 2..<8 {
            step(follow, to: i, at: 1500 + Double(i) * 150, holding: true)
            #expect(follow.shown == 2 && follow.rested == 2 && follow.passing && follow.running)
        }
        // Let go: the game it stopped on enters, from the side the focus went to
        step(follow, to: 7, at: 3000)
        #expect(follow.shown == 8 && follow.rested == 8 && !follow.passing && !follow.running && follow.travel == 1)
    }

    /// The run stops at the end of the row with the button still down (``HoldPace/end()``): its game shows at once, without a pause.
    @Test func aRunThatReachedTheEndShowsItsGameAtOnce() {
        let follow = HomeFollow()
        step(follow, to: 16, at: 0)
        for i in 17...19 { step(follow, to: i, at: 400 + Double(i - 17) * 150, holding: true) }
        #expect(follow.passing && follow.shown == 17)
        step(follow, to: 19, at: 850)
        #expect(follow.shown == 20 && follow.rested == 20 && !follow.running)
    }

    /// Held at the end of the row, or before the first repeat has moved anything: the block stays.
    @Test func aHoldThatMovesNothingShowsNoBars() {
        let follow = HomeFollow()
        step(follow, to: 3, at: 0)
        step(follow, to: 3, at: 500, holding: true)
        #expect(!follow.passing && follow.shown == 4)
    }

    /// Single presses never show bars; quick ones show the last game once they pause.
    @Test func quickPressesWaitForThePause() {
        let follow = HomeFollow()
        step(follow, to: 0, at: 0)
        step(follow, to: 1, at: 1000)
        step(follow, to: 2, at: 1100)
        step(follow, to: 3, at: 1200)
        #expect(follow.shown == 2 && follow.settling && !follow.passing)
        // What is looked up follows the focus, behind a delay of its own
        #expect(follow.rested == 4)
        follow.settle()
        step(follow, to: 3, at: 1320)
        #expect(follow.shown == 4 && !follow.running)
    }

    @Test func aGameThatLeavesTheLibraryIsNotShownOn() {
        let follow = HomeFollow()
        step(follow, to: 2, at: 0)
        step(follow, to: 5, at: 1000, holding: true)
        #expect(follow.shown == 3)
        let fewer = ids.filter { $0 != 3 }
        step(follow, to: 4, at: 1150, holding: true, ids: fewer)
        #expect(follow.shown == fewer[4] && follow.rested == fewer[4])
    }

    @Test func theBarsAreCutToTheirPlace() {
        let bar = HeldInfo.info[3]
        #expect(bar.width(in: 1200) == 260 && bar.width(in: 800) == 102 && bar.width(in: 600) == 0)
        #expect(bar.width(in: .infinity) == 260)
    }

    /// The description's bars lie inside its place of three lines, under the gap to the info row.
    @Test func theDescriptionsBarsStayUnderTheInfoRow() {
        let height = HomeLayout.tabletGap + Double(HomeLayout.aboutLines) * HomeLayout.aboutLine
        for bar in HeldInfo.about {
            #expect(bar.y - bar.height / 2 >= HomeLayout.tabletGap && bar.y + bar.height / 2 <= height)
        }
    }
}

/// The light look's description and right column wait for the row (``SettledDetails``).
@MainActor @Suite struct SettledDetailsTests {
    @Test func theFirstGameIsThereAtOnceAndTheNextWaits() async {
        let settled = SettledDetails()
        let first = SettledDetails.Shown(game: "a", details: nil), second = SettledDetails.Shown(game: "b", details: nil)
        #expect(settled.opacity(first) == 1)
        await settled.take(first)
        #expect(settled.opacity(first) == 1 && settled.about == first && settled.right == first)
        // The next game: nothing of the old one shows under its title
        #expect(settled.opacity(second) == 0)
        let clock = ContinuousClock(), began = clock.now
        await settled.take(second)
        #expect(clock.now - began >= .milliseconds(SettledDetails.wait))
        #expect(settled.opacity(second) == 1 && settled.about == second && settled.right == second)
    }

    /// Another step while it waits: the passed game is never laid out.
    @Test func aPassedGameIsNotTaken() async {
        let settled = SettledDetails()
        let games = ["a", "b"].map { SettledDetails.Shown(game: $0, details: nil) }
        await settled.take(games[0])
        let waiting = Task { await settled.take(games[1]) }
        await Task.yield()
        waiting.cancel()
        await waiting.value
        #expect(settled.about == games[0] && settled.right == games[0])
    }
}

/// The size a title logo is decoded at (``LogoSize``).
@Suite struct LogoSizeTests {
    /// Android's LogoSizeTest: a tall logo is not kept at 1796 × 2161 for a box 180 px high.
    @Test func aLogoFitsItsBoxAndIsNeverEnlarged() {
        let box = CGSize(width: 900, height: 180)
        #expect(LogoSize.side(width: 1796, height: 2161, box: box) == 180)
        #expect(LogoSize.side(width: 1800, height: 300, box: box) == 900)
        #expect(LogoSize.side(width: 300, height: 100, box: box) == 300)
        #expect(LogoSize.side(width: 0, height: 0, box: box) == LogoSize.longest)
    }

    /// Stripes one pixel wide come out even: ImageIO's reduction reads every pixel, so no logo needs halves on the way.
    @Test func theReductionReadsEveryPixel() async throws {
        let width = 1800, height = 900
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<width * height where i % width % 5 != 0 { pixels[4 * i] = 0; pixels[4 * i + 1] = 0; pixels[4 * i + 2] = 0 }
        let image = try pixels.withUnsafeMutableBytes { raw in
            try #require(CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        }
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        #expect(CGImageDestinationFinalize(file))
        let logo = try #require(await HomeArt.decode(data as Data, maxPixels: LogoSize.longest, fit: CGSize(width: 900, height: 180)))
        #expect(logo.width == 360 && logo.height == 180)
        var small = [UInt8](repeating: 0, count: logo.width * logo.height * 4)
        small.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: logo.width, height: logo.height, bitsPerComponent: 8, bytesPerRow: logo.width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(logo, in: CGRect(x: 0, y: 0, width: logo.width, height: logo.height))
        }
        let row = (4..<logo.width - 4).map { small[(90 * logo.width + $0) * 4] }
        #expect(try #require(row.max()) - (try #require(row.min())) <= 4)
    }
}
