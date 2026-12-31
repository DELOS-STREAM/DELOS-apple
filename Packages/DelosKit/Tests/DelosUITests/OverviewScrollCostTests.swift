#if os(macOS)
import CoreGraphics
import DelosData
import DelosHost
import Foundation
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
}
}
#endif
