#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// A first-use hint stays until it is closed: what plays as it lands leaves no clock running behind it.
extension CountedDrawing {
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
        var drawn: Set<String> = []
        #expect(await host.until { drawn.formUnion(BodyCount.take().keys); return drawn.isSuperset(of: ["shimmer", "ripple"]) })
        // A clock that runs on draws again within a turn or two, on a busy Mac too
        let over = max(Motion.shimmerMs, Motion.rippleDelay + Motion.rippleMs) / 1000
        var quiet = 0
        #expect(await host.until {
            quiet = BodyCount.take().keys.contains { ["shimmer", "ripple"].contains($0) } ? 0 : quiet + 1
            return quiet > 40 && Date.now.timeIntervalSince(landed) > over
        })
    }
}
}
#endif
