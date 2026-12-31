#if os(macOS)
import CoreGraphics
import DelosData
import DelosHost
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// What a frame of Game info's scroll draws anew: the background that zooms with it, never the page itself.
extension CountedDrawing {
@MainActor @Suite(.serialized) struct OverviewScrollCostTests {
    @Test func aScrolledPageIsNotDrawnAgain() async {
        let fx = ShellFixture()
        fx.seedMetadata()
        let app = ShellFixture.library[1]
        let session = OverviewSession(hostID: ShellFixture.hostID, app: app, coverID: "app-10", source: CGRect(x: 0, y: 0, width: 100, height: 150),
                                      details: DemoOverview.complete(1))
        (session.flight, session.shown, session.landed, session.belowFold, session.phase, session.ratingsOn) = (1, true, true, true, .open, true)
        let host = ScreenHost(size: CGSize(width: 1920, height: 1080)) {
            fx.environment(GameOverview(session: session, actions: fx.actions, library: ShellFixture.library, onClose: {}, onJump: { _ in }, libraryFocus: FocusModel()))
        }
        await host.until { session.focus.registeredFrames.count > 2 }
        var turns = 0
        await host.until { turns += 1; return turns > 60 }
        BodyCount.start(of: session.focus)
        defer { BodyCount.stop() }
        for y in stride(from: 300.0, through: 900, by: 10) {
            host.page?.contentView.scroll(to: CGPoint(x: 0, y: y))
            turns = 0
            await host.until { turns += 1; return turns > 1 }
        }
        #expect(session.scroll > 800 && session.left)
        // It may still settle; 61 steps
        #expect(BodyCount.take()["overview", default: 0] < 10)
    }

    /// The status bar's ink changes with the picture that the scroll darkens, once on the way.
    @Test func theBarIsDrawnAgainOnceHalfWayAlone() async throws {
        let fx = ShellFixture(), art = fx.homeArt
        let context = try #require(CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Its own game: other screens of the tests have bars too
        art.hero = GameArt(id: "scrolled bar", hue: 0, icon: "", image: context.makeImage())
        let host = ScreenHost(size: CGSize(width: 1920, height: 1080)) {
            fx.environment(Color.clear.modifier(HeroInk(place: CGRect(x: 1500, y: 26, width: 340, height: 52))))
                .environment(\.standsOnHero, true).environment(\.heroLook, HeroLook(Appearance()))
        }
        _ = await art.background(try #require(art.hero), blur: 10, area: HeroArea.of(stageWidth: 1920, stageHeight: 1080), behindTexts: true)
        var turns = 0
        await host.until { turns += 1; return turns > 20 }
        BodyCount.start()
        defer { BodyCount.stop() }
        for y in stride(from: 0.0, through: 900, by: 10) {
            art.overviewScroll = y
            turns = 0
            await host.until { turns += 1; return turns > 1 }
        }
        #expect(BodyCount.take()["ink scrolled bar", default: 0] == 1)
    }
}
}
#endif
