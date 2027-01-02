#if os(macOS)
import DelosHost
import SwiftUI
import Testing
@testable import DelosUI

extension CountedDrawing {
/// The stream menu that waits behind a running stream (``StreamMenuKeeper``).
@MainActor @Suite(.serialized) struct StreamMenuKeeperTests {
    @MainActor private final class Menu {
        let model = StreamMenuPreviewModel()
        let shell = ShellHarness(apps: [])
        let focus = FocusModel()
        private(set) var host: ScreenHost!

        init() {
            host = ScreenHost(size: CGSize(width: 1280, height: 720)) { [model, focus, shell] in
                StreamMenuPreview(focus: focus, model: model, navigator: shell.navigator)
                    .environment(shell.navigator)
            }
        }

        var tiles: Int { model.controller.tiles.filter { focus.registeredFrames[AnyHashable($0.id)] != nil }.count }

        /// The bodies drawn while [change] and what follows it for [ms].
        func drawn(_ ms: Int, _ change: () -> Void = {}) async -> [String: Int] {
            BodyCount.start(of: focus)
            defer { BodyCount.stop() }
            change()
            for _ in 0..<(ms / 10) {
                host.content.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
            return BodyCount.take()
        }
    }

    /// It is made by itself, and then draws nothing until it opens; what was made is what opens, and it stays after closing.
    @Test func itIsMadeAheadAndRestsUntilItOpens() async {
        let menu = Menu(), count = menu.model.controller.tiles.count
        for _ in 0..<6 where await !menu.host.until({ menu.tiles == count }) {}
        #expect(menu.tiles == count)
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(await menu.drawn(1000).isEmpty)
        let opening = await menu.drawn(1200) { menu.model.setOpen(true) }
        #expect(menu.focus.focused == AnyHashable(StreamMenu.resumeID))
        #expect(opening["dock-tile", default: 0] <= 2 * count, "\(opening)")
        menu.model.setOpen(false)
        try? await Task.sleep(for: .milliseconds(Int(StreamDockLayout.closeTotal(count: count)) + 300))
        #expect(menu.tiles == count)
        #expect(await menu.drawn(1000).isEmpty)
    }

    /// A step of the focus and an open page draw no tile but those the focus leaves and comes to.
    @Test func aStepDrawsNoOtherTile() async {
        let menu = Menu(), count = menu.model.controller.tiles.count
        menu.model.setOpen(true)
        for _ in 0..<4 where await !menu.host.until({ menu.tiles == count }) {}
        try? await Task.sleep(for: .milliseconds(1500))
        let step = await menu.drawn(600) { menu.focus.handle(.right) }
        #expect(step["dock-tile", default: 0] == 0 && step["item", default: 0] <= 4, "\(step)")
    }
}
}
#endif
