#if os(macOS) && DELOS_XBOX_CLOUD
import DelosData
import DelosInput
@testable import DelosXbox
import SwiftUI
import Testing
@testable import DelosUI

/// The focus of a game's own page after a stream, when its buttons are built anew and when nothing has it (`XboxCloudFocusSceneTest` of DELOS for Android).
@MainActor
@Suite(.serialized) struct ScreenFocusTests {
    /// The library with the stream over it: a screen that is not on top is not there, as in the root.
    private struct Shell: View {
        let fx: ShellFixture
        let world: XboxWorld

        var body: some View {
            let entry = fx.navigator.stack[fx.navigator.stack.count - 1]
            if case .xboxCloud = entry.screen {
                XboxCloudScreen(world: world, focus: entry.focus, actions: fx.actions, appearance: Appearance())
            } else {
                Color.black
                    .onAppear { fx.navigator.takeInput(world) { _ in true } }
                    .onDisappear { fx.navigator.releaseInput(world) }
            }
        }
    }

    @MainActor private final class Page {
        let lite = ShellFixtureLite()
        let world = XboxWorld(XboxFakes("one"), preview: true, cloud: true)
        let game: CloudGame
        let host: ScreenHost
        private let launcher = Launcher()
        /// The game was played on the console last.
        let console: String

        init(playedOnConsole: Bool) {
            let fx = lite.fixture, world = world
            game = world.library.state.playable[0]
            console = world.source.kept[0].id
            let way = CloudWay(console: XboxEntry(console: world.source.kept[0], status: .on, warnings: []), open: true, goes: true)
            CloudWayMemory().use(game, playedOnConsole ? way : CloudWay(console: nil, open: true, goes: true))
            XboxCloudStates.of(world.library).info = game
            fx.navigator.push(.xboxCloud)
            host = ScreenHost(size: CGSize(width: 1194, height: 834)) { [launcher] in fx.environment(Shell(fx: fx, world: world)).environment(\.xboxLauncher, launcher) }
        }

        @MainActor private final class Launcher: XboxLauncher {
            func start(target: String, name: String) {}
        }

        var focus: FocusModel? { lite.navigator.screenModal }
        /// The focused button is there to be pressed.
        var held: Bool { focus.flatMap { focus in focus.focused.map { focus.registeredFrames[$0] != nil } } ?? false }
        /// The page's two buttons, from the left.
        var ways: [AnyHashable] {
            (focus?.registeredFrames ?? [:]).filter { ($0.key as? String).map { $0 == OverviewNavigation.play || $0.hasPrefix(XboxCloudInfoSession.way) } ?? false }
                .sorted { ($0.value.minX, $0.value.minY) < ($1.value.minX, $1.value.minY) }.map(\.key)
        }
        func press(_ command: MenuCommand) { lite.router.route(command, repeatCount: 0) }
        func stream() async {
            lite.navigator.push(.xboxStream(target: "t", name: "n"))
            _ = await host.until { self.lite.navigator.screenModal == nil }
            _ = lite.navigator.back()
        }
    }

    @Test func backFromAStreamTheUsedButtonHasTheFocusAndTheDPadGoesOnFromIt() async throws {
        let page = Page(playedOnConsole: true)
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        await page.stream()
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        #expect(page.focus?.focused == page.ways[1], "the console's button")
        page.press(.left)
        #expect(page.focus?.focused == page.ways[0])
        page.press(.right)
        #expect(page.focus?.focused == page.ways[1])
    }

    /// The page begins on the cloud's button; the console's is pressed, and that one has the focus after its stream.
    @Test func theButtonThatWasPressedIsTheOneUsedLast() async throws {
        let page = Page(playedOnConsole: false)
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        #expect(page.focus?.focused == page.ways[0])
        page.press(.right)
        page.lite.navigator.armInputGate(at: .distantPast)
        page.press(.accept)
        await page.stream()
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        #expect(page.focus?.focused == page.ways[1])
    }

    /// The arrow is a finger's B: it closes what is open. It has no focus to bring up from the rows first.
    @Test func theArrowClosesTheFilterAndLeavesFromTheRows() async throws {
        let page = Page(playedOnConsole: false), navigator = page.lite.navigator
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        page.lite.router.arrowBack()
        #expect(await page.host.until { navigator.screenModal == nil } && navigator.current == .xboxCloud)
        page.press(.toastAction)
        #expect(await page.host.until { navigator.screenHints.sheetOpen })
        page.lite.router.arrowBack()
        #expect(navigator.current == .xboxCloud)
        #expect(await page.host.until { !navigator.screenHints.sheetOpen && navigator.screenModal == nil })
        for _ in 0..<6 where navigator.screenHints.cloud?.up != true {
            page.press(.down)
            await page.host.until { navigator.screenHints.cloud?.up == true }
        }
        try #require(navigator.screenHints.cloud?.up == true)
        page.lite.router.arrowBack()
        #expect(navigator.current != .xboxCloud)
    }

    @Test func aStreamThatUsedTheHoursUpLeavesTheNextButtonFocused() async throws {
        let page = Page(playedOnConsole: false)
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        page.lite.navigator.push(.xboxStream(target: "t", name: "n"))
        #expect(await page.host.until { page.lite.navigator.screenModal == nil })
        _ = page.lite.navigator.back()
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        // The count of the hours comes only now
        let library = try #require(page.world.library as? XboxLibraryFake)
        library.state.time = CloudTime(leftMinutes: 0, totalMinutes: 600, resets: .monthly)
        #expect(await page.host.until { page.ways.count == 1 && page.held })
        #expect(page.focus?.focused == page.ways[0])
    }

    @Test func aPressOfTheDPadBringsALostFocusBackAndMovesNothingElse() async throws {
        let page = Page(playedOnConsole: true)
        #expect(await page.host.until { page.held && page.ways.count == 2 })
        page.focus?.focus("gone")
        #expect(!page.held)
        page.press(.left)
        #expect(page.focus?.focused == page.ways[0], "the first of them, and the press itself goes nowhere from there")
    }
}
#endif
