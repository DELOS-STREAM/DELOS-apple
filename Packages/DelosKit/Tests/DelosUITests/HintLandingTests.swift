#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// A first-use hint stays until it is closed: what plays as it lands leaves no clock running behind it.
@MainActor @Suite(.serialized) struct HintLandingTests {
    @Test func theClockOfTheLandingStopsWithIt() async {
        let fx = ShellFixture(), landed = Date.now
        let host = ScreenHost(size: CGSize(width: 600, height: 300)) {
            fx.environment(ZStack {
                LiquidGlass(shape: Capsule(), landedAt: landed)
                HintRipple(landedAt: landed, tip: CGPoint(x: 300, y: 300))
            })
        }
        BodyCount.start()
        defer { BodyCount.stop() }
        await host.until { BodyCount.take()["landing", default: 0] > 0 }
        let over = max(Motion.shimmerMs, Motion.rippleDelay + Motion.rippleMs) / 1000 + 0.2
        await host.until { Date.now.timeIntervalSince(landed) > over }
        _ = BodyCount.take()
        let from = Date.now
        await host.until { Date.now.timeIntervalSince(from) > 0.5 }
        #expect(BodyCount.take()["landing", default: 0] == 0)
    }
}
#endif
