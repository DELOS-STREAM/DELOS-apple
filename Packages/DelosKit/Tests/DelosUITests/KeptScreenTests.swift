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

    private func library(_ games: [HostApp] = ShellFixture.library) async -> ShellHarness {
        let shell = ShellHarness(apps: games)
        shell.fx.seedMetadata()
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        await shell.host.until { shell.focused == GameLibrary.id(games[0]) && shell.navigator.focus.registeredFrames.count > min(games.count, CoverBuild.near) }
        // The covers outside the first ones follow
        for _ in 0..<5 where await !shell.host.until({ games.allSatisfy { shell.navigator.focus.registeredFrames[GameLibrary.id($0)] != nil } }) {}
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

    /// As a press does it: the tabs beside the one shown wait for the next rest (``SettingsKeptTabs``).
    private func open(_ shell: ShellHarness) {
        shell.navigator.playerRest.disturbed()
        shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
    }

    private func openSettings(_ shell: ShellHarness) async {
        open(shell)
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
            _ = HoldPace.shared.drops(.down, repeatCount: 1)
            await turns(shell)
            HoldPace.shared.release()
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

    /// A run of quick presses begins and ends without drawing the covers the focus is not on.
    @Test func aRunOfQuickStepsLeavesTheOtherCoversAlone() async {
        let games = (0..<40).map { HostApp(id: $0 + 10, title: "Game \($0)") }
        let shell = await library(games)
        BodyCount.start()
        defer { BodyCount.stop() }
        for _ in 0..<4 {
            shell.press(.right)
            await turns(shell, 2)
        }
        try? await Task.sleep(for: .milliseconds(Motion.infoHoldSettle + 100))
        await turns(shell)
        let drawn = BodyCount.take()["cover"] ?? 0
        // The ones each step leaves and comes to, and those that come into view or leave it: fewer than the library has
        #expect(drawn < games.count, "\(drawn)")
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
        // The new tab is made over some frames
        try? await Task.sleep(for: .milliseconds(1500))
        await turns(shell)
        let tab = shell.fx.settingsSession.tab
        #expect(tab != .stream)
        shell.press(.back)
        await fade(shell)
        #expect(shell.navigator.resting?.focus === settings)
        // The second opening makes no row: nothing of them is drawn for the first time
        let rows = await drawn(shell, of: settings) {
            open(shell)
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
        shell.navigator.playerRest.disturbed()
        shell.navigator.restSettings()
        let settings = try #require(shell.navigator.resting?.focus)
        await turns(shell)
        #expect(settings.registeredFrames.isEmpty, "the player has just pressed something")
        try? await Task.sleep(for: PlayerRest.needed + .milliseconds(600))
        #expect(await shell.host.until { settings.registeredFrames.count > 8 })
        await turns(shell)
        #expect(shell.focused == game && shell.navigator.screenHints.filterLabel != nil, "the library has the focus, the commands and the hints")
        let drawn = await drawn(shell, of: settings) {
            open(shell)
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

    /// The Mac's wheel looks for the scroll view under the pointer by itself and finds only what is seen (``WheelScrollView``).
    @Test func theWheelOverTheCoversDoesNotFindSettingsThatRest() async throws {
        let shell = await library()
        await openSettings(shell)
        shell.press(.back)
        await fade(shell)
        #expect(shell.navigator.resting != nil)
        let content = shell.host.content
        for app in covers.prefix(3) {
            let frame = try #require(shell.navigator.focus.frameNow(AnyHashable(GameLibrary.id(app))))
            let point = content.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            let found = try #require(WheelScrollView.target(at: point, in: content, sideways: false))
            #expect(!found.vertical && found.scroll.frame.width >= shell.host.size.width / 2, "the row, not a hidden list: \(found.scroll.frame)")
        }
    }

    /// The library made under Settings in the turn that opens them leaves them the commands.
    @Test func aLibraryMadeUnderSettingsLeavesThemTheCommands() async {
        let shell = await library()
        shell.navigator.reset(to: .start, focus: nil)
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        await openSettings(shell)
        await turns(shell)
        let tab = shell.fx.settingsSession.tab
        shell.press(.nextTab)
        await turns(shell)
        #expect(shell.navigator.current == .settings && shell.fx.settingsSession.tab != tab)
    }

    /// A click over the covers is theirs, not the Settings' that rest unseen above them.
    @Test func aClickOverTheCoversIsNotForSettingsThatRest() async throws {
        let shell = await library()
        await openSettings(shell)
        shell.press(.back)
        await fade(shell)
        #expect(shell.navigator.resting != nil)
        let content = shell.host.content
        for app in covers[0..<3] {
            let frame = try #require(shell.navigator.focus.frameNow(AnyHashable(GameLibrary.id(app))))
            let point = content.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point), inRow = false
            while let current = view {
                #expect(current.alphaValue > 0, "an unseen view takes the click")
                inRow = inRow || (current as? NSScrollView).map { $0.frame.width >= shell.host.size.width / 2 } == true
                view = current.superview
            }
            #expect(inRow, "\(app.title): the click is the row's")
        }
    }

    /// The custom-settings mark of a cover follows App settings though the library stayed under them.
    @Test func aCoversMarkFollowsAppSettings() async {
        let shell = await library()
        let app = covers[0]
        #expect(shell.fx.actions.marks(hostID: ShellFixture.hostID, appID: app.id).isEmpty)
        await shell.open(.appSettings(hostID: ShellFixture.hostID, appID: app.id), focus: GameSettingsScreen.firstFocus())
        shell.letGatesPass()
        await fade(shell)
        let counts = await drawn(shell) {
            shell.press(.right)
            await turns(shell)
        }
        #expect(shell.fx.actions.marks(hostID: ShellFixture.hostID, appID: app.id) == [.custom], "the value is the game's own now")
        #expect((counts["cover"] ?? 0) >= 1, "\(counts)")
    }

    private static let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), blue = CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)
    private static func picture(_ color: CGColor) -> CGImage {
        let context = CGContext(data: nil, width: 60, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        return context.makeImage()!
    }

    /// SteamGridDB switched off and on again in Settings: the covers of the library that stayed follow, as those of one that is made again.
    @Test func theCoversFollowSteamGridDBOffAndOn() async throws {
        let png = try #require(NSBitmapImageRep(cgImage: Self.picture(Self.red)).representation(using: .png, properties: [:]))
        let shell = ShellHarness(key: "key", picture: png)
        let art = shell.fx.homeArt, game = covers[1], key = GameArt.key(ShellFixture.hostID, game.id)
        art.keep(boxArt: Self.picture(Self.blue), hostID: ShellFixture.hostID, appID: game.id)
        try await art.artwork.fetch(hostID: ShellFixture.hostID, appID: game.id, name: game.title)
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        func hue() -> Double? { art.coverColors[key].flatMap { $0 }?.hues.first }
        #expect(await shell.host.until { hue().map { $0 < 20 || $0 > 340 } ?? false }, "the stored cover: \(String(describing: hue()))")
        shell.letGatesPass()
        await openSettings(shell)
        try art.artwork.setAPIKey("")
        shell.press(.back)
        #expect(await shell.host.until { hue().map { $0 > 200 && $0 < 260 } ?? false }, "the PC's box art: \(String(describing: hue()))")
        shell.letGatesPass()
        await openSettings(shell)
        try art.artwork.setAPIKey("key")
        shell.press(.back)
        #expect(await shell.host.until { hue().map { $0 < 20 || $0 > 340 } ?? false }, "the stored cover again: \(String(describing: hue()))")
    }

    /// The PC did not answer as the library opened: the cover is asked for again on the next return.
    @Test func aCoverWithoutItsPictureIsAskedForOnTheReturn() async {
        let shell = await library()
        let art = shell.fx.homeArt, game = covers[1], key = GameArt.key(ShellFixture.hostID, game.id)
        #expect(art.coverColors[key] == nil)
        await openSettings(shell)
        art.keep(boxArt: Self.picture(Self.blue), hostID: ShellFixture.hostID, appID: game.id)
        shell.press(.back)
        #expect(await shell.host.until { art.coverColors[key] != nil })
    }

    /// A game's menu opens App settings: the menu is gone for the library too, which comes back as it was before the menu, not dimmed.
    @Test func theLibraryComesBackFromAMenusPageWithoutTheMenu() async {
        let shell = await library()
        shell.press(.right)
        await turns(shell)
        let home = shell.navigator.focus
        shell.press(.options)
        await shell.host.until { shell.layers.focus.registeredFrames.count > 2 }
        await turns(shell)
        let left = await drawn(shell, of: home) {
            shell.layers.close()
            shell.navigator.push(.appSettings(hostID: ShellFixture.hostID, appID: covers[1].id), focus: GameSettingsScreen.firstFocus())
            await fade(shell)
        }
        #expect(left["covers", default: 0] == 0, "a menu that goes draws no cover: \(left)")
        #expect(!shell.layers.isOpen)
        // A setting of its own puts the mark on the cover
        var own = GameSettingsOverride()
        own.hdr = true
        let actions = shell.fx.actions, profile = shell.fx.profiles.current!.id
        actions.gameSettings.save(own, profile: profile, hostID: ShellFixture.hostID, appID: covers[1].id)
        defer { actions.gameSettings.save(GameSettingsOverride(), profile: profile, hostID: ShellFixture.hostID, appID: covers[1].id) }
        shell.letGatesPass()
        BodyCount.start()
        defer { BodyCount.stop() }
        shell.press(.back)
        await turns(shell)
        let back = BodyCount.take()
        #expect(back["covers"] == nil, "\(back)")
        #expect((back["cover"] ?? 0) >= 1, "the cover has its mark: \(back)")
    }

    /// The answer of Check now goes with the settings that were closed.
    @Test func theAnswerOfCheckNowIsGoneAtTheNextOpening() async {
        let shell = await library()
        await openSettings(shell)
        let settings = shell.navigator.focus
        while shell.fx.settingsSession.tab != .about { shell.press(.nextTab); await turns(shell) }
        #expect(await shell.waitFor(AnyHashable(UpdateSetting.nowID)))
        let first = settings.focused
        settings.focus(AnyHashable(UpdateSetting.nowID))
        await turns(shell)
        shell.letGatesPass()
        shell.press(.accept)
        await turns(shell)
        if let first { settings.focus(first) }
        await turns(shell)
        let closed = await drawn(shell, of: settings) {
            shell.press(.back)
            await fade(shell)
        }
        #expect(closed["row \(UpdateSetting.nowID)"] == 1, "the row says Check now again: \(closed)")
    }

    /// A page opens over the full-screen trailer by itself (a report's code): it does not go on playing under it.
    @Test func aTrailerStopsUnderAnotherPage() async {
        let session = OverviewSession(hostID: "h", app: HostApp(id: 1, title: "G"), coverID: AnyHashable("app-1"), source: .zero, details: nil)
        let media = [OverviewContent.Media(kind: .video, id: "v", name: nil)]
        session.viewerMedia = media
        session.viewer = 0
        let world = KeptWorld(), fx = ShellFixture()
        let host = ScreenHost(size: CGSize(width: 1280, height: 720)) {
            fx.environment(KeptUnder(world: world) { OverviewViewer(session: session, media: media, index: 0) }).environment(\.scenePhase, .active)
        }
        #expect(await host.until { session.video.videoID == "v" })
        session.video.report(state: 1, time: 1, duration: 90, muted: false, loaded: 0, volume: 100)
        #expect(session.video.playing)
        world.covered = true
        #expect(await host.until { !session.video.playing })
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
private struct KeptUnder<Content: View>: View {
    let world: KeptWorld
    @ViewBuilder let content: () -> Content
    var body: some View { KeptScreen(covered: world.covered, content: content).steady() }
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
        let now = ContinuousClock.now, rest = PlayerRest()
        rest.disturbed(at: now)
        #expect(rest.left(now: now) == PlayerRest.needed)
        #expect(rest.left(now: now + .milliseconds(500)) == PlayerRest.needed - .milliseconds(500))
        #expect(rest.left(now: now + PlayerRest.needed) == nil)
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
