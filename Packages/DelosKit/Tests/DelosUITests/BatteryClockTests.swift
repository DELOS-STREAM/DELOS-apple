#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// A compact bar measures itself with hidden copies of its signs: a charging battery pulses in the one that is seen.
extension CountedDrawing {
@MainActor @Suite(.serialized) struct BatteryClockTests {
    @Test func onlyTheShownBatteryPulses() async {
        let fx = ShellFixture()
        let host = ScreenHost(size: CGSize(width: 852, height: 393)) {
            fx.environment(TopBar(battery: BatteryStatus(level: 0.6, charging: true)))
        }
        #expect(host.stage.compact)
        BodyCount.start()
        defer { BodyCount.stop() }
        await host.until { BodyCount.take()["battery", default: 0] > 0 }
        _ = BodyCount.take()
        let from = Date.now
        await host.until { Date.now.timeIntervalSince(from) > 0.5 }
        // 60 pictures a second
        #expect((1...45).contains(BodyCount.take()["battery", default: 0]))
    }
}
}
#endif
