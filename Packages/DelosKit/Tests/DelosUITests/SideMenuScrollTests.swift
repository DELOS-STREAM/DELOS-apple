#if os(macOS)
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// What does not fit in the side menu scrolls inside its box, on every shape of screen.
@MainActor
@Suite struct SideMenuScrollTests {
    @Test(arguments: TestDevice.all) func theFocusStaysInTheBoxAndTheHeaderComesBackWithTheFirstRow(_ d: TestDevice) async throws {
        let fx = ShellFixture(), ids = QuickSettings.ids(), focus = FocusModel(initial: ids[0])
        let host = ScreenHost(size: d.size, safeArea: d.safe, sizing: d.sizing) {
            fx.environment(SideMenu(header: .profile(fx.profiles.current, pc: .pc("Meiton-PC", .online)), focus: focus, appearance: Appearance(), onStep: { _, _ in },
                                    hidden: SideMenu.HiddenRow(showing: false, note: "2 hidden on Meiton-PC")))
        }
        _ = await host.settle(focus, atLeast: 4)
        let unit = host.stage.scale, frame = SideMenuStyle.frame(host.stage, need: SideHeader.profile(fx.profiles.current, pc: .pc("Meiton-PC", .online)).stats.need(host.stage))
        let box = CGRect(x: frame.minX * unit, y: frame.minY * unit, width: frame.width * unit, height: frame.height * unit)
        func seen() -> Bool { focus.focused.flatMap(focus.frameNow).map { box.insetBy(dx: -1, dy: -1).contains($0) } ?? false }
        let start = try #require(focus.frameNow(AnyHashable(ids[0])))
        #expect(await host.until(seen), "\(d.name)")
        for _ in ids {
            focus.handle(.down)
            #expect(await host.until(seen), "\(d.name): \(String(describing: focus.focused))")
        }
        #expect(focus.focused == AnyHashable(SideMenu.hiddenID))
        for _ in ids { focus.handle(.up) }
        #expect(await host.until { abs((focus.frameNow(AnyHashable(ids[0]))?.minY ?? 0) - start.minY) < 1 }, "\(d.name)")
    }
}
#endif
