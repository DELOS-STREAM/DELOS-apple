#if os(macOS)
@testable import DelosData
import DelosHost
import DelosInput
import Foundation
import Testing
@testable import DelosUI

/// The interface test walking through the real shell (docs/ARCHITECTURE.md, "The interface test"): the real screens and router in a
/// window that is never shown, with its waits shortened. One at a time: what the app tells a running test is process-wide.
@MainActor
@Suite(.serialized) struct InterfaceTestWalkTests {
    /// A shell on Debug info above Settings and a library whose games have Game info, and its test writing into [lines].
    @MainActor private final class Walk {
        let shell: ShellHarness
        var lines: [String] = []
        var test: InterfaceTest { shell.fx.actions.interfaceTest }
        /// Every screen that was on top since the start.
        var seen: Set<Screen> = []

        init() async {
            shell = ShellHarness(metadataOn: true)
            shell.fx.seedMetadata()
            await shell.waitFor(StartScreen.pcID(ShellFixture.hostID))
            shell.navigator.openHome(hostID: ShellFixture.hostID)
            await shell.waitFor("app-1")
            shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
            shell.fx.settingsSession.tab = .about
            await shell.open(.debugInfo)
            await shell.waitFor(InterfaceTest.rowID)
            shell.focusItem(InterfaceTest.rowID)
            test.router = shell.router
            test.session = shell.fx.settingsSession
            test.write = { [weak self] in self?.lines.append($0) }
            test.pace = 0.07
            test.repeats = 1
            test.measuresGPU = false
            test.plan = { tabs in
                InterfaceTestPlan.steps(tabs: tabs).map { step in
                    var step = step
                    step.rounds = min(step.rounds, 2)
                    return step
                }
            }
        }

        /// Runs the main loop until [condition] holds or the test has ended.
        func run(until condition: @escaping () -> Bool) async {
            while test.running, !condition() {
                await shell.host.until { self.seen.insert(self.shell.navigator.current); return condition() || !self.test.running }
            }
        }
    }

    private func ids(_ navigator: Navigator) -> [ObjectIdentifier] { navigator.stack.map { ObjectIdentifier($0.focus) } }

    @Test func itWalksThroughEveryScreenByItselfAndLeavesNothingBehind() async {
        let walk = await Walk()
        let (shell, test) = (walk.shell, walk.test)
        let stack = ids(shell.navigator), focused = shell.focused
        let profile = shell.fx.profiles.current!.id
        let settings = StreamSettingsStore().load(profile: profile)
        let game = shell.fx.actions.homeGame(hostID: ShellFixture.hostID)
        let stored = UserDefaults.standard.persistentDomain(forName: shell.fx.suite).map(NSDictionary.init)
        let run = Task { await test.run() }
        await shell.host.until { test.running }
        #expect(shell.fx.hosts.holdsRequests && InterfaceTestSignals.isOn)
        await walk.run { false }
        #expect(await run.value == .finished)

        // Back on Debug info: the very same screens with their focus, everything switched on again
        #expect(ids(shell.navigator) == stack && shell.navigator.current == .debugInfo)
        await shell.host.until { shell.focused == focused }
        #expect(shell.focused == InterfaceTest.rowID)
        #expect(!test.running && test.off == nil && !shell.fx.hosts.holdsRequests && !shell.fx.actions.hints.held && !InterfaceTestSignals.isOn)
        #expect(shell.fx.settingsSession.tab == .about && shell.fx.actions.homeGame(hostID: ShellFixture.hostID) == game)
        // Only the screens of the plan, never a stream; no setting, profile, favourite or played game changed
        #expect(walk.seen == [.debugInfo, .start, .home(hostID: ShellFixture.hostID), .settings, .streamMenuPreview])
        #expect(StreamSettingsStore().load(profile: profile) == settings)
        #expect(UserDefaults.standard.persistentDomain(forName: shell.fx.suite).map(NSDictionary.init) == stored)
        #expect(shell.fx.actions.lastPlayed(hostID: ShellFixture.hostID) == nil)

        // Every step was measured, none skipped; the comparison and the verdict are there
        let text = walk.lines.joined(separator: "\n")
        for step in InterfaceTestPlan.steps(tabs: 1) {
            for leg in step.legs { #expect(text.contains("step=\(step.name).\(leg.name) | "), "\(step.name).\(leg.name)") }
        }
        #expect(!text.contains("skipped"), "\(walk.lines.filter { $0.contains("skipped") })")
        for effect in ["nothing", "ambient", "glass", "artwork"] { #expect(text.contains("off=\(effect) ")) }
        #expect(text.contains("verdict worst: 1. ") && walk.lines.last == "[interface test] end finished")
    }

    /// A press in the middle of the comparison, while glass is off and the walk is somewhere else: the screens and the look are back
    /// at once, and the press itself does nothing, now and until it is let go.
    @Test func aPressEndsItAndGivesTheScreensAndTheLookBack() async {
        let walk = await Walk()
        let (shell, test) = (walk.shell, walk.test)
        let stack = ids(shell.navigator)
        test.plan = { InterfaceTestPlan.steps(tabs: $0).filter { $0.name == "context_menu" } }
        let run = Task { await test.run() }
        await shell.host.until { test.running }
        await walk.run { test.off == .glass && shell.layers.isOpen }
        #expect(test.off == .glass && shell.navigator.current == .home(hostID: ShellFixture.hostID))
        shell.router.press(.accept, repeatCount: 0)
        #expect(test.off == nil && !shell.layers.isOpen && ids(shell.navigator) == stack)
        // The rest of the press
        shell.router.press(.back, repeatCount: 0)
        #expect(ids(shell.navigator) == stack)
        #expect(await run.value == .stopped("a press"))
        #expect(!test.running && walk.lines.last == "[interface test] end stopped: a press")
        // Then the player's presses are the player's again
        try? await Task.sleep(for: InterfaceTest.pressGrace + .milliseconds(200))
        shell.router.press(.back, repeatCount: 0)
        #expect(shell.navigator.current == .settings)
    }

    /// Debug info's Full test: the interface first, then the next PC stream is the stream test; ended early it leaves none waiting.
    @Test func theFullTestArmsTheStreamTestOnlyWhenTheInterfacePartIsDone() async {
        let walk = await Walk()
        let (shell, test) = (walk.shell, walk.test)
        test.plan = { InterfaceTestPlan.steps(tabs: $0).filter { $0.name == "context_menu" } }
        let stopped = StreamTest()
        test.startFull(stream: stopped)
        await shell.host.until { test.running && shell.layers.isOpen }
        shell.router.press(.accept, repeatCount: 0)
        await shell.host.until { !test.running }
        #expect(!stopped.armed)
        try? await Task.sleep(for: InterfaceTest.pressGrace + .milliseconds(200))

        let finished = StreamTest()
        test.startFull(stream: finished)
        await shell.host.until { test.running }
        await walk.run { false }
        await shell.host.until { finished.armed }
        #expect(finished.armed && walk.lines.last == "[interface test] end finished")
        #expect(finished.take() && !finished.armed)
    }

    /// Accept on a cover starts its game: while the test runs it only ends the test, by whichever way it comes.
    @Test func aPressOnAGameDuringTheTestStartsNothing() async {
        let walk = await Walk()
        let (shell, test) = (walk.shell, walk.test)
        test.plan = { InterfaceTestPlan.steps(tabs: $0).filter { $0.name == "row_slow" } }
        let run = Task { await test.run() }
        await shell.host.until { test.running }
        await walk.run { shell.focused?.hasPrefix("app-1") == true && shell.focused != "app-1" }
        shell.letGatesPass()
        shell.router.press(.accept, repeatCount: 0)
        #expect(await run.value == .stopped("a press"))
        #expect(shell.navigator.current == .debugInfo && shell.fx.actions.lastPlayed(hostID: ShellFixture.hostID) == nil)
    }

    /// Without a library the rest is still measured, and the log says what was left out.
    @Test func withoutALibraryItMeasuresTheRest() async {
        let shell = ShellHarness(apps: [], metadataOn: false)
        await shell.open(.debugInfo)
        let test = shell.fx.actions.interfaceTest
        var lines: [String] = []
        test.router = shell.router
        test.session = shell.fx.settingsSession
        test.write = { lines.append($0) }
        test.pace = 0.12
        test.repeats = 0
        test.measuresGPU = false
        test.plan = { InterfaceTestPlan.steps(tabs: $0).filter { ["home_rest", "row_popup"].contains($0.name) } }
        let run = Task { await test.run() }
        await shell.host.until { test.running }
        while test.running { await shell.host.until { !test.running } }
        #expect(await run.value == .finished)
        #expect(lines.contains { $0.contains("step=home_rest skipped: no library is loaded") })
        #expect(lines.contains { $0.contains("step=row_popup.open | cold ") && $0.contains(" | warm ") })
    }

    /// No test: nothing listens, nothing is held back and nothing the app tells is kept.
    @Test func withoutATestNothingRuns() async {
        let shell = ShellHarness()
        await shell.waitFor(StartScreen.pcID(ShellFixture.hostID))
        let test = shell.fx.actions.interfaceTest
        #expect(!test.running && test.off == nil && test.streamMenu == nil)
        #expect(shell.layers.userPress == nil && !shell.fx.hosts.holdsRequests && !shell.fx.actions.hints.held)
        #expect(!InterfaceTestSignals.isOn)
        InterfaceTestSignals.note(.decode, value: 5)
        #expect(InterfaceTestSignals.timed(.render) { 7 } == 7)
        InterfaceTestSignals.start()
        #expect(InterfaceTestSignals.take().isEmpty)
        InterfaceTestSignals.stop()
        test.stop("nothing runs")
        #expect(shell.navigator.current == .start)
    }

    /// While the PCs' requests are held, a PC that would not answer stays as it is, and its games too.
    @Test func heldRequestsChangeNoPC() async throws {
        let fx = ShellFixture()
        var record = try #require(fx.hosts.host(ShellFixture.hostID))
        record.localAddress = HostAddress(host: "127.0.0.1", port: 1)
        fx.hosts.store(record)
        fx.hosts.holdsRequests = true
        await fx.hosts.refresh(ShellFixture.hostID)
        #expect(fx.hosts.host(ShellFixture.hostID) == record)
        #expect(try await fx.hosts.loadApps(ShellFixture.hostID) == ShellFixture.library)
        #expect((try? fx.hosts.pairedClient(ShellFixture.hostID)) == nil)
        // Asked again, the same PC does not answer
        fx.hosts.holdsRequests = false
        await fx.hosts.refresh(ShellFixture.hostID)
        #expect(fx.hosts.host(ShellFixture.hostID)?.reachability != .online)
    }
}
#endif
