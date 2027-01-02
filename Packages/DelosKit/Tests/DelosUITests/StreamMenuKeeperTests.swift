#if os(macOS)
import DelosCore
import DelosData
import DelosHost
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI
#if DELOS_XBOX_CLOUD
@testable import DelosXbox
#endif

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

    #if DELOS_XBOX_CLOUD
    /// A game of the cloud, its plan's hours and the menu over it as the stream screen keeps it.
    @MainActor @Observable fileprivate final class CloudMenu {
        private final class Steps: StreamSteps {
            let pcName = "Cloud", appName = "Cloud"
            let events = AsyncStream<StreamEvent> { $0.finish() }
            var input: (any StreamInputSink)? { nil }
            func launch(display: DisplayInfo) async throws(LaunchFailure) {}
            func connect() async throws(StreamError) {}
            func stop() async {}
            func quitApp() async -> Bool { true }
        }

        var open = false
        @ObservationIgnored var clock: Int64 = 0
        @ObservationIgnored private(set) var asked = 0
        /// How often the hours were worked out.
        @ObservationIgnored private(set) var reads = 0
        @ObservationIgnored let focus = FocusModel()
        @ObservationIgnored let controller = StreamController(playtime: PlaytimeTracker(sink: { _ in })) { Steps() }

        init() {
            controller.menuVariant = .xbox
            controller.firstUse.held = true
            controller.makeCloudHours = { [unowned self] _ in
                XboxHours(CloudTime(leftMinutes: 90, totalMinutes: 600), played: { [unowned self] in self.reads += 1; return 0 },
                          clock: { [unowned self] in self.clock }, wall: { 0 }, ask: { [unowned self] _ in self.asked += 1 }, ended: { _ in })
            }
        }
    }

    private struct CloudMenuView: View {
        let menu: CloudMenu

        var body: some View {
            StreamMenuKeeper(shown: menu.open, settled: true, wait: .milliseconds(50),
                             menu: StreamMenu(focus: menu.focus, controller: menu.controller, open: menu.open))
        }
    }

    /// Every opening asks Microsoft for the plan's hours (``XboxHours/look()`` keeps its three minutes), and the closed menu neither asks nor counts.
    @Test func thePlansHoursAreAskedForAtEachOpeningAndRestWhileItIsClosed() async {
        let menu = CloudMenu(), shell = ShellHarness(apps: [])
        menu.controller.start(display: DisplayInfo(pixelWidth: 1280, pixelHeight: 720, maxFramesPerSecond: 60))
        for _ in 0..<500 where menu.controller.phase != .streaming { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(menu.controller.cloudHours != nil)
        let host = ScreenHost(size: CGSize(width: 1280, height: 720)) { CloudMenuView(menu: menu).environment(shell.navigator) }
        func run(_ ms: Int) async {
            for _ in 0..<(ms / 10) {
                host.content.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        let count = menu.controller.tiles.count
        for _ in 0..<6 where await !host.until({ menu.controller.tiles.allSatisfy { menu.focus.registeredFrames[AnyHashable($0.id)] != nil } }) {}
        #expect(count > 0)
        await run(1500)
        #expect(menu.asked == 0, "made ahead, nobody looks at it")
        for opening in 1...3 {
            menu.open = true
            for _ in 0..<4 where await !host.until({ menu.asked == opening }) {}
            #expect(menu.asked == opening)
            await run(1200)
            menu.open = false
            await run(300)
            let reads = menu.reads
            await run(2200)
            #expect(menu.reads == reads && menu.asked == opening, "closed it rests")
            menu.clock += XboxHours.askMs
        }
        await menu.controller.leave(quit: false)
    }
    #endif
}
}
#endif
