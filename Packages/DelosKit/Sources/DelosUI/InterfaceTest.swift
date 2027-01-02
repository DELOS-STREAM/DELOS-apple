import DelosCore
import DelosData
import DelosHost
import DelosInput
import DelosMedia
import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The automatic interface test (Debug info → Diagnostics → Interface test; docs/ARCHITECTURE.md, "The interface test"; DELOS-apple#93):
/// it walks through the real screens with the user's own library and settings, giving ``ShellRouter`` the commands a remote gives, and
/// writes into the diagnostic log what every step cost on this device. In every build: DELOS has no Apple TV of its own to measure.
///
/// It only navigates (``InterfaceTestPress``, ``InterfaceTestGuard``) and leaves nothing behind: the requests to the PCs, the first-use
/// hints and the problem and update cards are held back while it runs, what it switches off is an override in memory, and however it
/// ends, the screens are the ones it started from. Any press of the player's ends it and does nothing else.
@MainActor @Observable
final class InterfaceTest {
    enum Outcome: Equatable, Sendable {
        case finished
        /// Ended early: a press, the app left the screen, a link.
        case stopped(String)
        /// It could not start: another one runs, a PC is being opened, or no log is kept.
        case refused(String)
    }

    private(set) var running = false
    /// What the second round has switched off now; the root and the screens read it.
    private(set) var off: InterfaceTestEffect?
    /// The stream menu's preview while its screen is up.
    private(set) var streamMenu: StreamMenuPreviewModel?

    /// The shell it drives and the look it measures; the root sets both.
    @ObservationIgnored weak var router: ShellRouter?
    @ObservationIgnored var appearance = Appearance()
    @ObservationIgnored var reducedMotion = false
    /// The settings screen's session (its tab), given back after the test.
    @ObservationIgnored var session = SettingsSession.shared
    /// Where the lines go, how long the waits are, the steps, how many of them the second round repeats, whether the GPU part runs
    /// (tests set their own).
    @ObservationIgnored var write: ((String) -> Void)?
    @ObservationIgnored var pace = 1.0
    @ObservationIgnored var plan: (Int) -> [InterfaceTestStep] = InterfaceTestPlan.steps
    @ObservationIgnored var repeats = InterfaceTestPlan.repeated
    @ObservationIgnored var measuresGPU = true

    /// How long after a press ended the test the rest of that press does nothing.
    static let pressGrace = Duration.milliseconds(500)
    /// How long after its screen is back the focus returns to its row: once the screen has put it on the first one.
    static let focusReturn = Duration.milliseconds(250)

    /// What the test found when it began, given back when it ends.
    private struct Before {
        let stack: [Navigator.Entry]
        let focused: AnyHashable?
        let tab: SettingsTab
        let overview: (hostID: String, appID: Int)?
        let homeGame: (hostID: String, appID: Int?)?
        let idleTimer: Bool
        let benchmarkHold: UUID
    }

    @ObservationIgnored private var before: Before?
    @ObservationIgnored private var work: Task<Void, any Error>?
    @ObservationIgnored private var reason: String?
    @ObservationIgnored private var meter: InterfaceTestMeter?
    @ObservationIgnored private var log = InterfaceTestLog()
    /// The rows of each settings tab built so far, by the tab's place in the row.
    @ObservationIgnored private var tabRows: [Int: Int] = [:]

    /// Debug info's row: starts the test; a toast says how it ended.
    func start() {
        guard let router else { return }
        let toasts = router.toasts
        Task {
            switch await run() {
            case .finished: toasts.show(L("debug_interface_test_finished"), icon: Symbols.checkCircle, durationMs: 10_000, maxLines: 4)
            case .stopped: toasts.show(L("debug_interface_test_stopped"), icon: Symbols.info, durationMs: 6500, maxLines: 3)
            case .refused: toasts.show(L("debug_interface_test_no_log"), icon: Symbols.warning, durationMs: 6500, maxLines: 3)
            }
        }
    }

    /// The full test (Debug info's first row): the interface first, then the next PC stream is a stream test ([stream]). Ended
    /// early, it arms nothing.
    func startFull(stream: StreamTest = .shared) {
        guard let router else { return }
        let toasts = router.toasts
        Task {
            switch await run() {
            case .finished:
                stream.arm()
                toasts.show(L("full_test_stream_next"), icon: Symbols.checkCircle, durationMs: 15_000, maxLines: 4)
            case .stopped: toasts.show(L("debug_interface_test_stopped"), icon: Symbols.info, durationMs: 6500, maxLines: 3)
            case .refused: toasts.show(L("stream_test_needs_logs"), icon: Symbols.warning, durationMs: 6500, maxLines: 3)
            }
        }
    }

    /// Runs the whole test and returns once the screens are back as they were: what the full test awaits before it goes on to the
    /// stream.
    func run() async -> Outcome {
        guard !running, let router else { return .refused("not ready") }
        guard write != nil || DiagLog.isEnabled else { return .refused("Keep diagnostic logs is off") }
        guard !router.actions.connection.isActive else { return .refused("a PC is being opened") }
        begin(router)
        let work = Task { try await self.walk(router) }
        self.work = work
        let result = await work.result
        if case .failure(let error) = result, reason == nil { reason = "\(error)" }
        let stopped = reason
        end()
        if let stopped { log.line("end stopped: \(stopped)") } else { log.line("end finished") }
        return stopped.map(Outcome.stopped) ?? .finished
    }

    /// Ends a running test now and gives the screens back; [reason] goes into the log. Without one nothing happens.
    func stop(_ reason: String) {
        guard running, before != nil else { return }
        self.reason = reason
        work?.cancel()
        restore()
    }

    // MARK: Begin and end

    private func begin(_ router: ShellRouter) {
        let actions = router.actions
        let hostID = libraryHost(actions)
        before = Before(stack: router.navigator.stack, focused: router.navigator.focus.focused, tab: session.tab, overview: actions.overviewGame,
                        homeGame: hostID.map { ($0, actions.homeGame(hostID: $0)) }, idleTimer: IdleTimer.disabled,
                        benchmarkHold: GpuFitRunner.shared.gate.streamStarted())
        reason = nil
        log = InterfaceTestLog(write: write ?? { DiagLog.i(InterfaceTestLog.tag, $0) })
        tabRows = [:]
        running = true
        router.layers.close()
        router.layers.userPress = { [weak self] in
            self?.stop("a press")
            return true
        }
        actions.hosts.holdsRequests = true
        actions.hints.held = true
        IdleTimer.disabled = true
        let meter = InterfaceTestMeter()
        meter.focused = { [weak router] in
            guard let router else { return nil }
            let focus = router.modalFocus ?? router.navigator.focus
            return focus.focused.flatMap { focus.frameNow($0) }
        }
        meter.start()
        self.meter = meter
    }

    /// Everything as it was before the test; once.
    private func restore() {
        guard let before, let router else { return }
        self.before = nil
        let actions = router.actions
        switchOff(nil)
        meter?.stop()
        meter = nil
        streamMenu?.setOpen(false)
        router.layers.close()
        actions.overviewGame = before.overview
        if let game = before.homeGame { actions.rememberHomeGame(hostID: game.hostID, appID: game.appID) }
        session.tab = before.tab
        giveBack(before.stack, focused: before.focused, router)
        actions.hosts.holdsRequests = false
        actions.hints.held = false
        GpuFitRunner.shared.gate.streamEnded(before.benchmarkHold)
        IdleTimer.disabled = before.idleTimer
        // The press that ended the test may still be down, and its release is a press to some items: it is the test's to the end
        let layers = router.layers
        layers.userPress = { true }
        Task { [weak self] in
            try? await Task.sleep(for: Self.pressGrace)
            if self?.before == nil { layers.userPress = nil }
        }
    }

    /// The screens the test started from, the top one's focus where it was: Debug info opens on its first row, but the next thing to do
    /// is beside the row that started the test.
    private func giveBack(_ stack: [Navigator.Entry], focused: AnyHashable?, _ router: ShellRouter) {
        let navigator = router.navigator
        router.transition { navigator.restore(stack) }
        guard let focused, let focus = stack.last?.focus else { return }
        Task {
            try? await Task.sleep(for: Self.focusReturn)
            if navigator.focus === focus, focus.registeredFrames[focused] != nil { focus.focus(focused) }
        }
    }

    private func end() {
        restore()
        streamMenu = nil
        work = nil
        running = false
    }

    // MARK: The walk

    /// A step or leg that cannot run here; the reason goes into the log.
    private struct Skipped: Error { let reason: String }

    private func walk(_ router: ShellRouter) async throws {
        header(router)
        var results: [InterfaceTestResult] = []
        let steps = plan(SettingsTab.on(.pc).count)
        for step in steps {
            try await attempt(step.name) {
                var measured = step.legs.map { InterfaceTestResult(step: step.name, leg: $0.name, apart: $0.apart) }
                defer { report(measured, into: &results) }
                for _ in 0..<step.rounds {
                    try await prepare(step, router)
                    for index in step.legs.indices {
                        measured[index].samples.append(try await measure(step.legs[index], router))
                    }
                }
            }
        }
        let comparisons = try await compare(InterfaceTestRanking.worstSteps(results, count: repeats), of: steps, router)
        // The screens are back before the GPU's own measurement, which needs nothing on them and nothing beside it
        meter?.stop()
        if let before { giveBack(before.stack, focused: before.focused, router) }
        try await gpu(router)
        for line in InterfaceTestLog.verdict(results, comparisons: comparisons) { log.line(line) }
    }

    /// Runs [work]; one that cannot run here is said in the log and the test goes on.
    private func attempt(_ step: String, _ work: () async throws -> Void) async throws {
        do { try await work() } catch let skipped as Skipped { log.line("step=\(step) skipped: \(skipped.reason)") }
    }

    /// The lines of a step's legs: the cold round apart from the warm ones.
    private func report(_ measured: [InterfaceTestResult], into results: inout [InterfaceTestResult]) {
        for result in measured where !result.samples.isEmpty {
            results.append(result)
            log.line(InterfaceTestLog.text(result), reserve: InterfaceTestLog.reserved)
        }
    }

    private func measure(_ leg: InterfaceTestLeg, _ router: ShellRouter) async throws -> InterfaceTestSample {
        guard let meter else { throw CancellationError() }
        let screen = "\(router.navigator.current)".prefix { $0 != "(" }
        meter.begin()
        for move in leg.moves { try await make(move, router) }
        var (sample, events) = meter.end(leg.ending)
        noteLists(events)
        let after = "\(router.navigator.current)".prefix { $0 != "(" }
        if let opens = leg.opens {
            // A screen in a graph of its own tells the shell a few turns later
            for _ in 0..<20 where !opens.isOpen(in: context(router)) { try await Task.sleep(for: .milliseconds(10)) }
            guard opens.isOpen(in: context(router)) else { throw Skipped(reason: "it did not open") }
        }
        for index in sample.misses.indices { sample.misses[index].screen = screen == after ? "\(screen)" : "\(screen)>\(after)" }
        return sample
    }

    /// The second round: each of the [worst] steps as it is, then with one costly thing off at a time.
    private func compare(_ worst: [String], of steps: [InterfaceTestStep], _ router: ShellRouter) async throws -> [InterfaceTestComparison] {
        var comparisons: [InterfaceTestComparison] = []
        defer { switchOff(nil) }
        for name in worst {
            guard let step = steps.first(where: { $0.name == name }) else { continue }
            try await attempt("\(name) compare") {
                @MainActor func round(_ effect: InterfaceTestEffect?) async throws -> InterfaceTestSample {
                    try await prepare(step, router)
                    switchOff(effect)
                    try await pause(InterfaceTestPlan.switchSettle)
                    var samples: [InterfaceTestSample] = []
                    for leg in step.again ?? step.legs {
                        samples.append(try await measure(leg, router))
                    }
                    var sample = InterfaceTestSample.merged(samples)!
                    sample.rounds = 1
                    return sample
                }
                var comparison = InterfaceTestComparison(step: name, plain: try await round(nil))
                for effect in InterfaceTestEffect.allCases where canSwitchOff(effect) { comparison.without.append((effect, try await round(effect))) }
                switchOff(nil)
                comparisons.append(comparison)
                for line in InterfaceTestLog.lines(comparison) { log.line(line) }
            }
        }
        return comparisons
    }

    /// Switches [effect] off, and what was off on again.
    private func switchOff(_ effect: InterfaceTestEffect?) {
        guard effect != off else { return }
        #if os(iOS)
        if effect == .scale { AppScene.window?.traitOverrides.displayScale = 1 }
        if off == .scale { AppScene.window?.traitOverrides.remove(UITraitDisplayScale.self) }
        #endif
        off = effect
    }

    /// Apple TV draws its interface at 1x already (``TVInterfaceScale``); the Mac's scale is the window server's.
    private func canSwitchOff(_ effect: InterfaceTestEffect) -> Bool {
        // The light look has neither a moving background nor glass and blur to switch off
        if LightLook.on, effect == .ambient || effect == .glass { return false }
        guard effect == .scale else { return true }
        #if os(iOS)
        return (AppScene.window?.traitCollection.displayScale ?? 1) >= 2
        #else
        return false
        #endif
    }

    // MARK: Moves

    private func pause(_ ms: Int) async throws {
        try await Task.sleep(for: .milliseconds(Double(ms) * pace))
        // A test that was stopped meanwhile does nothing more
        try Task.checkCancellation()
    }

    private func make(_ move: InterfaceTestMove, _ router: ShellRouter) async throws {
        switch move {
        case let .press(press, ms):
            try give(press, repeatCount: 0, router)
            try await pause(ms)
        case let .hold(press, count):
            // Held as the player holds it: what follows the focus waits for the release (``HoldPace/holding``)
            defer { HoldPace.shared.release() }
            for step in 0..<InterfaceTestPlan.steps(count == .library ? library(router.actions).count : tabRows.values.max() ?? 0) {
                _ = HoldPace.shared.drops(press.command, repeatCount: step)
                try give(press, repeatCount: step, router)
                try await pause(HoldPace.stepMs)
            }
        case let .show(place, ms):
            meter?.command()
            show(place, router)
            try await pause(ms)
        case let .streamMenu(open, ms):
            meter?.command()
            streamMenu?.setOpen(open)
            try await pause(ms)
        case let .streamPage(open, ms):
            meter?.command()
            streamMenu?.setPage(open)
            try await pause(ms)
        case let .wait(ms):
            try await pause(ms)
        }
    }

    private func give(_ press: InterfaceTestPress, repeatCount: Int, _ router: ShellRouter) throws {
        guard InterfaceTestGuard.allows(press, in: context(router)) else { throw Skipped(reason: "\(press.rawValue) is no navigation here") }
        meter?.command()
        router.route(press.command, repeatCount: repeatCount)
    }

    /// What is open now.
    func context(_ router: ShellRouter) -> InterfaceTestContext {
        let navigator = router.navigator, hints = navigator.screenHints
        var context = InterfaceTestContext()
        context.place = switch navigator.current {
        case .start: .start
        case .home: .home
        case .settings: .settings
        case .streamMenuPreview: .streamMenu
        default: nil
        }
        context.overview = hints.overview || router.actions.overviewGame != nil
        context.search = hints.settingsSearch
        context.popup = !context.search && !context.overview && navigator.screenModal != nil
        context.layer = router.layers.isOpen
        context.page = streamMenu?.controller.menu.isOpen == true
        context.blocked = router.sideMenu != nil || router.actions.connection.isActive || router.problemCard() != nil || router.updateCard() != nil
            || navigator.isEditingText || router.textEntry?.isOpen == true || router.toasts.current?.action != nil
        return context
    }

    // MARK: Places

    private func library(_ actions: ShellActions) -> [HostApp] {
        guard let id = libraryHost(actions), let apps = actions.hosts.apps[id] else { return [] }
        let filters = actions.metadata.enabled ? actions.libraryFilters.filters(hostID: id) : MetadataFilters()
        return LibraryFilter.apply(filters, to: actions.libraryOrder(hostID: id, apps: apps)) { actions.metadata.data(for: $0) }
    }

    /// The PC whose library is walked: the one open below Debug info, else the default one, else the first with a library.
    private func libraryHost(_ actions: ShellActions) -> String? {
        let paired = actions.hosts.startOrder.map(\.id)
        return ([actions.libraryHostID, actions.profiles.startup.defaultPC].compactMap(\.self) + paired)
            .first { id in paired.contains(id) && actions.hosts.apps[id]?.isEmpty == false }
    }

    #if DEBUG
    /// The stream menu's preview without a test (-DelosScreen streampreview, ``DemoHarness``).
    func demoStreamMenu() { streamMenu = StreamMenuPreviewModel() }
    #endif

    /// Opens [place] as its button in the interface does, from the place before it.
    private func show(_ place: InterfaceTestPlace, _ router: ShellRouter) {
        let navigator = router.navigator, actions = router.actions
        router.transition {
            switch place {
            case .start: navigator.reset(to: .start, focus: actions.startFocus())
            case .home:
                // Without the portal a choice on the start screen opens: that one asks the PC
                if let id = libraryHost(actions) { navigator.openHome(hostID: id) }
            case .settings: navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
            case .streamMenu:
                streamMenu = StreamMenuPreviewModel()
                navigator.push(.streamMenuPreview)
            }
        }
    }

    /// The step's place is on the screen with nothing open over it, and what the step needs is focused.
    private func prepare(_ step: InterfaceTestStep, _ router: ShellRouter) async throws {
        let navigator = router.navigator
        let now = context(router)
        guard !now.blocked else { throw Skipped(reason: "something else is open") }
        if step.place == .home, library(router.actions).isEmpty { throw Skipped(reason: "no library is loaded") }
        if now.place != step.place || now.overview || now.search || now.popup || now.layer || now.page || (step.place == .streamMenu && streamMenu?.open == true) {
            router.layers.close()
            router.actions.overviewGame = nil
            switch step.place {
            case .start: show(.start, router)
            case .home:
                show(.start, router)
                show(.home, router)
            case .settings, .streamMenu:
                show(.start, router)
                if !library(router.actions).isEmpty { show(.home, router) }
                show(step.place, router)
            }
            try await pause(InterfaceTestPlan.settle(step.place))
        }
        if step.place == .home, (navigator.focus.focused as? String)?.hasPrefix("app-") != true { try await tap(.down, router) }
        switch step.preparation {
        case nil: break
        case .gameWithInfo: try await findGame(router)
        case .popupRow: try await findPopupRow(router)
        case .longestTab: try await findLongestTab(router)
        }
    }

    /// A press while a step is prepared; not measured.
    private func tap(_ press: InterfaceTestPress, ms: Int = 200, _ router: ShellRouter) async throws {
        try give(press, repeatCount: 0, router)
        try await pause(ms)
    }

    private func findGame(_ router: ShellRouter) async throws {
        let games = library(router.actions)
        for step in 0..<min(games.count, 12) {
            let focused = router.navigator.focus.focused as? String
            if let game = games.first(where: { GameLibrary.id($0) == focused }), router.actions.metadata.hasOverview(game) {
                // The row has come to rest: the cover flies from where it stands
                if step > 0 { try await pause(500) }
                return
            }
            try await tap(.right, router)
        }
        throw Skipped(reason: "no game with Game info near the start of the library")
    }

    private func findPopupRow(_ router: ShellRouter) async throws {
        for _ in 0..<12 {
            if router.navigator.screenHints.rowOptions { return }
            try await tap(.down, router)
        }
        throw Skipped(reason: "no row with a list of values")
    }

    /// On to the tab with the most rows; first once through all of them where the test has not seen each yet.
    private func findLongestTab(_ router: ShellRouter) async throws {
        let tabs = SettingsTab.on(.pc)
        noteLists(InterfaceTestSignals.take())
        if tabRows.count < tabs.count {
            for _ in tabs {
                try await tap(.nextTab, ms: 450, router)
                noteLists(InterfaceTestSignals.take())
            }
        }
        guard let longest = tabRows.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key else { throw Skipped(reason: "no list was built") }
        for _ in tabs where session.tab != tabs[longest] { try await tap(.nextTab, ms: 300, router) }
        try await pause(600)
    }

    private func noteLists(_ events: [InterfaceTestSignals.Event]) {
        for event in events where event.kind == .list { tabRows[Int(event.extra)] = Int(event.value) }
    }

    // MARK: Header and GPU

    private func header(_ router: ShellRouter) {
        let actions = router.actions, look = appearance
        let info = Bundle.main.infoDictionary
        func word(_ on: Bool) -> String { on ? "on" : "off" }
        log.line("start version=\(info?["CFBundleShortVersionString"] as? String ?? "?") build=\(info?["CFBundleVersion"] as? String ?? "?") \(DeviceFacts.buildType)"
            + " model=\(DeviceFacts.model) system=\(DeviceFacts.system) (\(DeviceFacts.systemBuild)) chip=\(DeviceFacts.chip) cores=\(ProcessInfo.processInfo.activeProcessorCount)")
        #if canImport(UIKit)
        let drawn = AppScene.window?.traitCollection.displayScale ?? 0
        let size = AppScene.window?.bounds.size ?? .zero
        #else
        let drawn = NSScreen.main?.backingScaleFactor ?? 0
        let size = NSScreen.main?.frame.size ?? .zero
        #endif
        log.line("output screen=\(DeviceFacts.screen) window=\(Int(size.width))x\(Int(size.height))pt drawn_at=\(InterfaceTestLog.number(drawn, 1))x"
            + " interface_rate=\(InterfaceTestLog.number(1 / InterfaceTestMeter.period, 0))fps interface_size=\(look.interfaceSize)%"
            + " low_power=\(word(ProcessInfo.processInfo.isLowPowerModeEnabled)) heat=\(InterfaceTestLog.heat(ProcessInfo.processInfo.thermalState.rawValue))")
        let glass = if #available(iOS 26, tvOS 26, macOS 26, *), !LightLook.on { "liquid" } else { "plate" }
        log.line("look background=\(look.background.rawValue) game_background=\(word(look.heroBackground)) blur=\(look.heroBlur) opacity=\(look.heroOpacity)%"
            + " edge_blur=\(look.edgeBlur.rawValue) glass=\(glass) light_look=\(word(LightLook.on)) plain_covers=\(word(PlainCovers.on)) reduced_motion=\(word(reducedMotion)) theme=\(look.showsDark ? "dark" : "light")"
            + " video_renderer=\(RendererChoice.read().rawValue)")
        log.line("library apps=\(library(actions).count) pcs=\(actions.hosts.paired.count) profiles=\(actions.profiles.profiles.all.count)"
            + " covers=\(word(actions.artwork.enabled)) metadata=\(word(actions.metadata.enabled))")
        log.line("reading hitch=missed on the screen (without app=: by the app's display link), app=missed by the app itself, the rest: GPU and render server")
    }

    /// DELOS Pearl's and DELOS Tide's cost at the profile's stream size, measured now and not kept (``GpuBenchmark/run(_:stop:)``), and
    /// whether the device benchmark ran.
    private func gpu(_ router: ShellRouter) async throws {
        guard measuresGPU else { return }
        let settings = StreamSettingsStore().load(profile: router.actions.profiles.current?.id ?? "")
        let size = StreamSettingsForm(settings: settings, device: .current).gpuSize
        let store = GpuFitStore()
        let slowdown = store.slowdown
        let stored = "benchmark_ran=\(store.deviceBenchmarkRan) slowdown=\(slowdown.encoded) kept=\(size.flatMap(store.cost)?.encoded ?? "none")"
        let stop = DeviceBenchmarkStop()
        let cost = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) { size.flatMap { size in GpuBenchmark.run(size, stop: { stop.stopped }) } }.value
        } onCancel: { stop.stop() }
        try Task.checkCancellation()
        log.line("gpu stream=\(size.map { "\($0.streamWidth)x\($0.streamHeight)" } ?? "none") now=\(cost?.encoded ?? "not measured") \(stored)"
            + " (ms: pearl, tide first, tide step, present)")
    }
}
