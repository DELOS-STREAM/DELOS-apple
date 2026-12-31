#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

extension CountedDrawing {
/// A compact bar measures itself with hidden copies of its signs: a charging battery pulses in the one that is seen.
@MainActor @Suite(.serialized) struct BatteryClockTests {
    @Test func onlyTheShownBatteryPulses() async {
        // Its own level: other screens of the tests have batteries too
        let fx = ShellFixture(), level = 0.6137
        BodyCount.start()
        defer { BodyCount.stop() }
        let host = ScreenHost(size: CGSize(width: 852, height: 393)) {
            fx.environment(TopBar(battery: BatteryStatus(level: level, charging: true)))
        }
        #expect(host.stage.compact)
        var pulsing = 0, turns = 0
        await host.until { pulsing += BodyCount.take()["battery \(level)", default: 0]; return pulsing > 0 }
        await host.until { pulsing += BodyCount.take()["battery \(level)", default: 0]; turns += 1; return turns > 20 }
        #expect(pulsing == 1)
    }
}
}
#endif
