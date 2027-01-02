#if os(macOS)
import DelosData
import DelosHost
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI

/// The library and Settings stay while another page is shown (``KeptScreen``): nothing of them is made again or drawn meanwhile, and what they
/// did by being made again still happens.
extension CountedDrawing {
@MainActor @Suite(.serialized) struct KeptScreenTests {
    private let covers = ShellFixture.library

    private func library() async -> ShellHarness {
        let shell = ShellHarness()
        shell.fx.seedMetadata()
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        await shell.host.until { shell.focused == GameLibrary.id(covers[0]) && shell.navigator.focus.registeredFrames.count > covers.count }
        // The covers outside the first ones follow
        try? await Task.sleep(for: .milliseconds(CoverBuild.settle + 200))
        shell.letGatesPass()
        await turns(shell)
        return shell
    }

    private func turns(_ shell: ShellHarness, _ count: Int = 12) async {
        var n = 0
        await shell.host.until { n += 1; return n > count }
    }

    /// Long enough for the transition out, after which a covered screen is unseen.
    private func fade(_ shell: ShellHarness) async {
        try? await Task.sleep(for: .seconds(ScreenMotion.exit + 0.1))
        await turns(shell)
    }

    private func openSettings(_ shell: ShellHarness) async {
        shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) && shell.navigator.focus.registeredFrames.count > 8 }
        shell.letGatesPass()
    }

    /// What was drawn while [work] ran and settled; [focus]: of that screen alone.
    private func drawn(_ shell: ShellHarness, of focus: FocusModel? = nil, _ work: () async -> Void) async -> [String: Int] {
        BodyCount.start(of: focus)
        defer { BodyCount.stop() }
        await work()
        await turns(shell)
        return BodyCount.take()
    }

    /// A game's menu dims the library by the filters of the covers in view alone (``CoverDim``): all covers were drawn twice as it opened
    /// and as it closed.
    @Test func aMenuOverTheLibraryDrawsNoCover() async {
        let shell = await library()
        shell.pressAll(.right, .right)
        // Past the glide and the cover's own Game info hint
        try? await Task.sleep(for: .milliseconds(1200))
        await turns(shell)
        for open in [true, false] {
            let counts = await drawn(shell, of: shell.navigator.focus) {
                shell.press(open ? .options : .back)
                await turns(shell)
            }
            #expect(shell.layers.isOpen == open)
            #expect(counts["library"] == nil && counts["covers"] == nil && counts["item"] == nil && counts["home"] == nil, "open \(open): \(counts)")
        }
    }

    /// Game info lifts the covers in view away and back; no cover is drawn for it.
    @Test func gameInfoOverTheLibraryDrawsNoCover() async {
        let shell = await library()
        shell.pressAll(.right, .right)
        try? await Task.sleep(for: .milliseconds(1200))
        await turns(shell)
        for open in [true, false] {
            let counts = await drawn(shell, of: shell.navigator.focus) {
                shell.press(open ? .down : .back)
                await shell.host.until { (shell.fx.actions.overviewGame != nil) == open }
                try? await Task.sleep(for: .milliseconds(1600))
            }
            #expect(shell.navigator.chrome.overview == open)
            #expect(counts["covers"] == nil && counts["item"] == nil && counts["library"] == nil, "open \(open): \(counts)")
        }
    }

    @Test func nothingOfTheLibraryIsDrawnWhileSettingsAreUsedOrMadeOnTheWayBack() async {
        let shell = await library()
        shell.pressAll(.right, .right, .right)
        await turns(shell)
        let game = shell.focused, home = shell.navigator.focus
        #expect(game == GameLibrary.id(covers[3]))
        await openSettings(shell)
        await fade(shell)
        let used = await drawn(shell, of: home) {
            shell.pressAll(.down, .down, .right, .nextTab, .down, .options)
            await turns(shell)
            shell.press(.back)
            shell.layers.openDialog(DialogSpec(title: "A dialog", note: "", fields: [], confirm: "OK") { _ in true })
            await turns(shell)
            shell.layers.close()
            let kind = ControllerGlyphs.shared.kind
            ControllerGlyphs.shared.note(.touch)
            await turns(shell)
            ControllerGlyphs.shared.note(kind)
        }
        #expect(used == [:], "\(used)")
        let back = await drawn(shell, of: home) {
            shell.press(.back)
            await turns(shell)
        }
        #expect(back["cover-made"] == nil && back["home"] == nil && back["covers"] == nil && (back["item"] ?? 0) < covers.count, "\(back)")
        #expect(shell.focused == game)
        shell.letGatesPass()
        shell.press(.right)
        #expect(shell.focused == GameLibrary.id(covers[4]), "the library has the commands")
    }

    /// A step of the focus draws the library around its covers, not the covers.
    @Test func aStepLeavesTheOtherCoversAlone() async {
        let shell = await library()
        let counts = await drawn(shell, of: shell.navigator.focus) { shell.press(.right) }
        #expect(counts["home"] == nil && counts["covers"] == nil && (counts["item"] ?? 0) <= 2, "\(counts)")
    }

    /// Opened from the top navigation the focus was on its button: it returns to the game, as when the library is made again.
    @Test func theFocusReturnsToTheGameAlsoFromTheTopNavigation() async {
        let shell = await library()
        shell.pressAll(.right, .right)
        await turns(shell)
        shell.press(.up)
        #expect(shell.focused?.hasPrefix("nav-") == true)
        await openSettings(shell)
        await fade(shell)
        shell.press(.back)
        await turns(shell)
        #expect(shell.focused == GameLibrary.id(covers[2]))
    }

    @Test func settingsOpenAgainOnTheirOwnViewsAsNewOnes() async {
        let shell = await library()
        await openSettings(shell)
        let settings = shell.navigator.focus
        shell.pressAll(.nextTab, .down, .down)
        await turns(shell)
        let tab = shell.fx.settingsSession.tab
        #expect(tab != .stream)
        shell.press(.back)
        await fade(shell)
        #expect(shell.navigator.resting?.focus === settings)
        // The second opening makes no row: nothing of them is drawn for the first time
        let rows = await drawn(shell, of: settings) {
            shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
            await turns(shell)
        }
        #expect(shell.navigator.focus === settings && shell.navigator.resting == nil)
        #expect(!rows.keys.contains { $0.hasPrefix("row ") }, "\(rows)")
        #expect(shell.fx.settingsSession.tab == tab, "the tab shown last")
        #expect(shell.focused == SettingsScreen.firstRow(tab), "on its first row")
        shell.letGatesPass()
        shell.press(.down)
        #expect(shell.focused != SettingsScreen.firstRow(tab), "Settings have the commands")
        #expect(shell.navigator.screenHints != ScreenHints(), "and say their hints")
    }

    /// Built while the library rests, Settings open for the first time as they do later: on their first row, with nothing left to make.
    @Test func settingsBuiltAheadOpenWithNothingLeftToMake() async throws {
        let shell = await library()
        let game = shell.focused
        PlayerRest.disturbed()
        shell.navigator.restSettings()
        let settings = try #require(shell.navigator.resting?.focus)
        await turns(shell)
        #expect(settings.registeredFrames.isEmpty, "the player has just pressed something")
        try? await Task.sleep(for: PlayerRest.needed + .milliseconds(600))
        #expect(await shell.host.until { settings.registeredFrames.count > 8 })
        await turns(shell)
        #expect(shell.focused == game && shell.navigator.screenHints.filterLabel != nil, "the library has the focus, the commands and the hints")
        let drawn = await drawn(shell, of: settings) {
            shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
            await turns(shell)
        }
        #expect(!drawn.keys.contains { $0.hasPrefix("row ") }, "\(drawn)")
        #expect(shell.navigator.focus === settings && shell.focused == SettingsScreen.firstRow(.stream))
        shell.letGatesPass()
        shell.press(.nextTab)
        await turns(shell)
        #expect(shell.fx.settingsSession.tab != .stream, "Settings have the commands")
    }

    /// Nothing of Settings that rest takes a command, a hint or the sheet's focus from the library.
    @Test func restingSettingsLeaveTheLibraryAlone() async {
        let shell = await library()
        await openSettings(shell)
        shell.press(.back)
        await fade(shell)
        shell.letGatesPass()
        #expect(shell.navigator.screenModal == nil)
        #expect(shell.navigator.screenHints.filterLabel != nil, "the library's hints")
        shell.press(.toastAction)
        await shell.host.until { shell.navigator.screenModal != nil }
        #expect(shell.navigator.screenHints.sheetOpen, "Y opens the library's filter, not the settings' search")
    }

    @Test func anOpenOverviewIsThereAfterAppSettings() async {
        let shell = await library()
        shell.press(.right)
        await turns(shell)
        shell.press(.down)
        await shell.host.until { shell.navigator.screenModal != nil }
        let overview = shell.navigator.screenModal
        try? await Task.sleep(for: .milliseconds(900))
        shell.navigator.push(.appSettings(hostID: ShellFixture.hostID, appID: covers[1].id), focus: GameSettingsScreen.firstFocus())
        await fade(shell)
        #expect(shell.navigator.screenModal !== overview)
        shell.letGatesPass()
        shell.press(.back)
        await turns(shell)
        #expect(overview != nil && shell.navigator.screenModal === overview)
        #expect(shell.navigator.screenHints.overview)
        shell.letGatesPass()
        shell.press(.back)
        await shell.host.until { shell.navigator.screenModal == nil }
        #expect(shell.navigator.screenModal == nil && shell.navigator.current == .home(hostID: ShellFixture.hostID), "B closes the overview")
    }

    /// The focused game is hidden meanwhile.
    @Test func aGameThatIsGoneLeavesTheFocusToItsNeighbour() async {
        let shell = await library()
        shell.pressAll(.right, .right)
        await turns(shell)
        await openSettings(shell)
        await fade(shell)
        shell.fx.actions.hiding.set(true, appID: covers[2].id, profile: shell.fx.profiles.current?.id, hostID: ShellFixture.hostID)
        await turns(shell)
        shell.press(.back)
        await turns(shell)
        #expect(shell.focused == GameLibrary.id(covers[3]))
    }

    @Test func aMemoryWarningReleasesTheViewsAndTheyAreMadeAgain() async throws {
        let shell = await library()
        shell.pressAll(.right, .right)
        await turns(shell)
        let home = shell.navigator.focus, game = try #require(shell.focused)
        await openSettings(shell)
        await fade(shell)
        #expect(home.registeredFrames[AnyHashable(game)] != nil)
        NotificationCenter.default.post(name: MemoryWarning.name, object: nil)
        await turns(shell)
        #expect(home.registeredFrames[AnyHashable(game)] == nil)
        shell.press(.back)
        #expect(await shell.waitFor(AnyHashable(game)))
        #expect(shell.focused == game)
    }

    /// A change of the surroundings reaches a covered screen once, as it comes back.
    @Test func theSurroundingsAreHeldUntilTheReturn() async {
        let world = KeptWorld()
        let host = ScreenHost(size: CGSize(width: 400, height: 300)) { KeptRoot(world: world) }
        // Other suites draw meanwhile
        func probes() -> [String: Int] { BodyCount.take().filter { $0.key.hasPrefix("probe") } }
        func settle() async { var n = 0; await host.until { n += 1; return n > 60 } }
        await settle()
        world.covered = true
        await settle()
        BodyCount.start()
        defer { BodyCount.stop() }
        world.colors = DelosColors(palette: .delos, dark: false)
        await settle()
        #expect(probes() == [:])
        world.covered = false
        await settle()
        #expect(probes() == ["probe false": 1])
    }
}
}

@MainActor @Observable private final class KeptWorld {
    var covered = false
    var colors = DelosColors(palette: .delos, dark: true)
}
private struct KeptProbe: View {
    @Environment(\.delosColors) private var colors
    var body: some View {
        let _ = BodyCount.note("probe \(colors.dark)")
        Color.clear
    }
}
private struct KeptRoot: View {
    let world: KeptWorld
    var body: some View {
        KeptScreen(covered: world.covered) { KeptProbe() }.steady().environment(\.delosColors, world.colors)
    }
}

@MainActor @Suite struct MountedScreensTests {
    @Test func whatIsBuiltAheadWaitsForThePlayerToRest() {
        let now = ContinuousClock.now
        PlayerRest.disturbed(at: now)
        #expect(PlayerRest.left(now: now) == PlayerRest.needed)
        #expect(PlayerRest.left(now: now + .milliseconds(500)) == PlayerRest.needed - .milliseconds(500))
        #expect(PlayerRest.left(now: now + PlayerRest.needed) == nil)
    }

    @Test func settingsAreBuiltAheadOnlyWhereTheyRest() {
        let navigator = opened()
        navigator.restSettings()
        let ahead = navigator.resting?.focus
        #expect(ahead?.parked == true && screens(navigator) == [home, .settings])
        navigator.restSettings()
        #expect(navigator.resting?.focus === ahead, "once")
        navigator.push(.stream(hostID: "pc", appID: 1))
        navigator.restSettings()
        #expect(navigator.resting == nil)
    }

    private let home = Screen.home(hostID: "pc")
    private func screens(_ navigator: Navigator) -> [Screen] { navigator.mounted.map(\.screen) }

    private func opened() -> Navigator {
        let navigator = Navigator(root: .start)
        navigator.openHome(hostID: "pc")
        return navigator
    }

    @Test func theLibraryStaysUnderThePagesThatKeepIt() {
        for page in [Screen.settings, .profile, .devices, .appSettings(hostID: "pc", appID: 1), .artwork(hostID: "pc", appID: 1)] {
            let navigator = opened()
            navigator.push(page)
            #expect(screens(navigator) == [home, page])
        }
        let navigator = opened()
        navigator.push(.settings)
        navigator.push(.debugInfo)
        #expect(screens(navigator) == [home, .settings, .debugInfo])
    }

    @Test func nothingStaysUnderAStreamTheTutorialOrTheBenchmark() {
        for page in [Screen.stream(hostID: "pc", appID: 1), .tutorial(run: .replay), .deviceBenchmark, .oscPreview, .streamMenuPreview, .pair] {
            let navigator = opened()
            navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
            navigator.back()
            #expect(navigator.resting != nil)
            navigator.push(page)
            #expect(screens(navigator) == [page])
            #expect(navigator.resting == nil)
        }
    }

    @Test func closedSettingsRestUntilTheyOpenAgain() {
        let navigator = opened()
        navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
        let settings = navigator.focus
        navigator.back()
        #expect(navigator.resting?.focus === settings && settings.parked)
        #expect(screens(navigator) == [home, .settings])
        // Devices takes the place of Settings and the other way round
        navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
        #expect(navigator.focus === settings && !settings.parked && navigator.resting == nil)
        navigator.openFromNavigation(.devices)
        #expect(screens(navigator) == [home, .devices, .settings])
        // On a certain row they are new ones
        navigator.openFromNavigation(.settings, focus: "a-row")
        #expect(navigator.focus !== settings && navigator.resting == nil)
        navigator.back()
        navigator.forgetResting()
        #expect(screens(navigator) == [home])
    }
}
#endif
