import DelosCore
import DelosData
import DelosInput
import DelosMedia
import DelosPlayStation
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

@MainActor private final class ConsoleCalls {
    var values: [String] = []
}

@MainActor private final class ConsoleSteps: StreamSteps {
    let pcName = "Console"
    let appName = ""
    let events: AsyncStream<StreamEvent>
    private let emit: AsyncStream<StreamEvent>.Continuation
    let calls: ConsoleCalls
    let input: (any StreamInputSink)?
    private let failure: StreamError?
    init(_ calls: ConsoleCalls, input: (any StreamInputSink)? = nil, failure: StreamError? = nil) {
        self.calls = calls
        self.input = input
        self.failure = failure
        (events, emit) = AsyncStream.makeStream(of: StreamEvent.self)
    }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {
        if let failure { throw failure }
        emit.yield(.connectionStarted)
    }
    func stop() async { calls.values.append("stop"); emit.finish() }
    func quitApp() async -> Bool { calls.values.append("quit"); return true }
}

@MainActor private final class ConsoleActions: PlayStationStreamActions {
    let calls: ConsoleCalls
    var microphoneAvailable = false
    var microphoneMuted = false
    init(_ calls: ConsoleCalls) { self.calls = calls }
    func restMode() async -> Bool { await Task.yield(); calls.values.append("rest"); return rests }
    var rests = true
    var leavingQuits = false
    func create() { calls.values.append("create") }
    func setMicrophoneMuted(_ muted: Bool) { microphoneMuted = muted }
    func setGyroAim(_ mode: String) {}
    func park() { calls.values.append("park") }
    /// The session streams at once when it is taken back; nil: it was told to wait, and ``streams`` says when.
    var streamsAtOnce = true
    private(set) var streams: (@MainActor () -> Void)?
    func takeBack(_ streams: @escaping @MainActor () -> Void) {
        calls.values.append("takeBack")
        if streamsAtOnce { streams() } else { self.streams = streams }
    }
}

/// The system's background time as a test sets it: `granted` nil grants none.
@MainActor private final class FakeGrace: BackgroundGrace {
    var granted: Duration?
    var expired: (@MainActor () -> Void)?
    private(set) var running = false
    init(_ granted: Duration?) { self.granted = granted }
    func begin(expired: @escaping @MainActor () -> Void) -> Duration? {
        guard let granted else { return nil }
        self.expired = expired
        running = true
        return granted
    }
    func end() { running = false }
}

@MainActor
private func eventually(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<500 where !condition() {
        try? await Task.sleep(for: .milliseconds(2))
    }
}

private let display = DisplayInfo(pixelWidth: 2752, pixelHeight: 2064, maxFramesPerSecond: 120)

@MainActor struct PlayStationLifecycleTests {
    /// A PS4's motor command holds until the next one, which went to the session that was lost.
    @Test func aConsoleThatWentSilentLeavesNoMotorRunning() async {
        let (events, emit) = AsyncStream.makeStream(of: StreamEvent.self)
        let receiver = Receiver(video: VideoOutput(renderer: DisplayLayerRenderer(), supportedFormats: .h264), audio: AudioOutput(), hdr: false,
                                hevc: false, fps: 60, buffer: (2, 6), events: emit)
        receiver.silent = { emit.finish() }
        receiver.psStreamRumble(left: 200, right: 100)
        receiver.psStreamSilent()
        var strengths: [[UInt16]] = []
        for await event in events { if case .rumble(_, let low, let high) = event { strengths.append([low, high]) } }
        #expect(strengths == [[0xC8C8, 0x6464], [0, 0]] as [[UInt16]])
    }

    /// A start that failed holds the device's sound and perhaps the console's session: they are given back before the player leaves the message.
    @Test func aConsolesFailedStartIsStopped() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls, failure: .stageFailed(.audioStreamStart, errorCode: -1)) }
        controller.menuVariant = .playStation
        controller.start(display: display)
        await eventually { calls.values == ["stop"] }
        #expect(calls.values == ["stop"])
        guard case .failed = controller.phase else { Issue.record("\(controller.phase)"); return }
        await controller.leave(quit: false)
        #expect(controller.phase == .ended)
    }

    /// Turned on again in the stream menu, the statistics are as compact as the console's settings keep them.
    @Test func theStreamMenuKnowsTheConsolesCompactStatistics() async {
        let suite = "ps-compact-test-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults), controller = StreamController { ConsoleSteps(ConsoleCalls()) }
        settings.keepStatisticsOverlay(.compact)
        settings.keepStatisticsOverlay(.off)
        controller.menuVariant = .playStation
        controller.playStationSettings = settings
        controller.statisticsChosen = { settings.keepStatisticsOverlay($0) }
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        controller.openMenu()
        controller.openMenuPage(.overlay)
        controller.statisticsRows.first { $0.id == MenuRowID.statisticsEnabled.rawValue }?.activate()
        #expect(controller.statisticsOverlay == .compact && settings.streamSettings.statisticsOverlay == .compact)
        await controller.leave(quit: false)
    }

    #if DELOS_XBOX
    /// Chosen again while the console is still being asked, it is asked once and nothing says that it failed.
    @Test func aConsoleIsAskedToSleepOnce() async {
        let calls = ConsoleCalls(), actions = ConsoleActions(calls), controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .xbox
        controller.playStationActions = actions
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        async let first: Void = controller.leave(quit: true)
        async let second: Void = controller.leave(quit: true)
        _ = await (first, second)
        await eventually { controller.phase == .ended }
        #expect(calls.values.filter { $0 == "rest" } == ["rest"] && controller.phase == .ended)
    }

    /// A console that refuses to sleep keeps its stream; one that takes the command is left, not quit (`StreamMenu.android.kt:716-722`).
    @Test func aConsoleIsAskedToSleepBeforeItsStreamEnds() async {
        for rests in [false, true] {
            let calls = ConsoleCalls(), actions = ConsoleActions(calls), controller = StreamController { ConsoleSteps(calls) }
            actions.rests = rests
            controller.menuVariant = .xbox
            controller.playStationActions = actions
            var toasts: [String] = []
            controller.toast = { text, _, _ in toasts.append(text) }
            controller.start(display: display)
            await eventually { controller.phase == .streaming }
            await controller.leave(quit: true)
            #expect(calls.values.filter { $0 != "stop" } == ["rest"])
            #expect((controller.phase == .streaming) == !rests)
            #expect(toasts == (rests ? [] : [L("xbox_menu_sleep_failed")]))
            if !rests { await controller.leave(quit: false) }
        }
    }

    /// From the stream menu, whose exit keeps the input paused until the stream is left: with a console that refuses, the player plays on and the
    /// menu opens again.
    @Test func aConsoleThatRefusesToSleepGivesTheControlsBack() async {
        let calls = ConsoleCalls(), actions = ConsoleActions(calls), console = PlayStationInput()
        let controller = StreamController { ConsoleSteps(calls, input: console) }
        actions.rests = false
        controller.menuVariant = .xbox
        controller.playStationActions = actions
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        controller.openMenu()
        await controller.leaveFromMenu(quit: true)
        #expect(controller.phase == .streaming && calls.values == ["rest"])
        #expect(controller.input?.paused == false, "the game takes the controls again")
        controller.openMenu()
        #expect(controller.menuOpen)
        await controller.leave(quit: false)
    }

    #if DELOS_XBOX_CLOUD
    /// A game of the cloud has one way out, which quits it: nothing is asked to sleep.
    @Test func leavingAGameOfTheCloudQuitsIt() async {
        let calls = ConsoleCalls(), actions = ConsoleActions(calls), controller = StreamController { ConsoleSteps(calls) }
        actions.leavingQuits = true
        controller.menuVariant = .xbox
        controller.playStationActions = actions
        #expect(!controller.tiles.contains(.disconnect) && controller.tiles.last == .quit)
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        await controller.leave(quit: true)
        #expect(controller.phase == .ended && calls.values.contains("stop") && !calls.values.contains("quit"))
    }
    #endif
    #endif

    @Test func h264SelectionAndConsoleResolutionAreRespected() {
        let suite = "ps-routing-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.codec = "neverh265"
        settings.hdr = true
        settings.resolution = "960x540"
        let request = PlayStationStreamTarget.request(settings: settings, target: .ps5v1, supportsHDR: true)
        #expect(request.codec == .h264 && !request.hdr)
        #expect(request.width == 960 && request.height == 540)
        #expect(request.bitrateKbps == 8_000)
    }

    /// A stored HDR switch asks a PS5 for HDR only where the device shows and decodes it (PsConnection.kt:254 with the switch
    /// hidden by SettingsCapabilities.kt:135 elsewhere).
    @Test func hdrIsAskedOnlyWhereTheDeviceShowsIt() {
        let suite = "ps-routing-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.codec = "auto"
        settings.hdr = true
        #expect(PlayStationStreamTarget.request(settings: settings, target: .ps5v1, supportsHDR: true).codec == .hevcHDR)
        #expect(PlayStationStreamTarget.request(settings: settings, target: .ps5v1, supportsHDR: false).codec == .hevc)
    }

    /// The chosen size on every route (owner, 2026-12-12); only a PS4 stops at 720p (PsSmallPartsTest
    /// theInternetRouteKeepsTheChosenSize… of DELOS for Android).
    @Test func theChosenSizeIsKeptOnEveryRoute() {
        #expect(PlayStationStreamTarget.streamSize(height: 1080, ps5: true) == (1920, 1080))
        #expect(PlayStationStreamTarget.streamSize(height: 540, ps5: true) == (960, 540))
        #expect(PlayStationStreamTarget.streamSize(height: 1080, ps5: false) == (1280, 720))
    }

    /// Home and metered networks keep their own choice of automatic or fixed bitrate (owner, 2026-12-12; PsPrefsModelTest
    /// aMeteredNetworkHasItsOwnAutomaticBitrateChoice of DELOS for Android), and the metered bitrate caps either.
    @Test func aMeteredNetworkHasItsOwnAutomaticBitrateChoice() {
        let suite = "ps-routing-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.resolution = "1920x1080"
        func session(_ metered: Bool) -> (request: PSStreamRequest, options: PSStream.Options) {
            PlayStationStreamTarget.plan(settings: settings, target: .ps5v1, supportsHDR: true).session(metered: metered)
        }
        // Defaults: automatic everywhere; on a metered network the ceiling is the metered bitrate
        #expect(session(false).request.bitrateKbps == 50_000 && !session(false).options.holdBitrate)
        #expect(session(true).request.bitrateKbps == 5_000 && !session(true).options.holdBitrate)
        // Fixed at home, automatic on mobile data
        settings.autoBitrate = false
        settings.bitrateKbps = 30_000
        #expect(session(false).request.bitrateKbps == 30_000 && session(false).options.holdBitrate)
        #expect(session(true).request.bitrateKbps == 5_000 && !session(true).options.holdBitrate)
        // Automatic at home, fixed on mobile data: never raised to the metered value
        settings.autoBitrate = true
        settings.meteredAutoBitrate = false
        settings.bitrateKbps = 3_000
        #expect(!session(false).options.holdBitrate)
        #expect(session(true).request.bitrateKbps == 3_000 && session(true).options.holdBitrate)
    }

    @Test func restModeFinishesBeforeStreamCloseAndNeverQuitsAGame() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        await controller.leave(quit: true)
        #expect(calls.values == ["rest", "stop"])
        #expect(controller.phase == .ended)
    }

    @Test func backgroundEndsConsoleInsteadOfReconnectingOnReturn() async {
        let calls = ConsoleCalls()
        var sessions = 0
        let controller = StreamController { sessions += 1; return ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        await controller.enteredBackground()?.value
        controller.returnedToForeground()
        #expect(controller.phase == .ended)
        #expect(calls.values == ["stop"])
        #expect(sessions == 1)
    }

    /// PsSessionPark of DELOS for Android within the system's background time: the running session stays, and a return
    /// in time plays the same session again, without a new one.
    @Test func backgroundParksARunningConsoleSessionAndTheReturnTakesItBack() async {
        let calls = ConsoleCalls()
        var sessions = 0
        let controller = StreamController { sessions += 1; return ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        let grace = FakeGrace(.seconds(30))
        controller.backgroundGrace = grace
        var told = 0
        controller.onTakeBack = { told += 1 }
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        #expect(controller.enteredBackground() == nil)
        #expect(controller.consoleParked && grace.running && told == 0)
        controller.returnedToForeground()
        #expect(controller.phase == .streaming)
        #expect(!controller.consoleParked && !grace.running && told == 1)
        #expect(calls.values == ["park", "takeBack"])
        #expect(sessions == 1)
    }

    /// The Picture in Picture window may come after the app left: a console waits for it as a PC does, then parks or ends.
    @Test func aConsoleWaitsForThePictureInPictureWindow() async {
        for parks in [true, false] {
            let calls = ConsoleCalls(), grace = FakeGrace(.seconds(30))
            let controller = StreamController { ConsoleSteps(calls) }
            controller.menuVariant = .playStation
            controller.playStationActions = ConsoleActions(calls)
            if parks { controller.backgroundGrace = grace }
            controller.pictureInPictureEnabled = true
            controller.pictureInPictureGrace = .milliseconds(50)
            controller.start(display: display)
            await eventually { controller.phase == .streaming }
            controller.loaderEnded()

            let wait = controller.enteredBackground()
            controller.pictureInPicture(.starting)
            await wait?.value
            #expect(calls.values.isEmpty && controller.pictureInPictureShown && controller.phase == .streaming)
            controller.returnedToForeground()

            // Without the window the session is parked, with the system's time held, or ends
            await controller.enteredBackground()?.value
            #expect(calls.values == [parks ? "park" : "stop"])
            #expect(controller.consoleParked == parks && grace.running == parks)
            #expect(controller.phase == (parks ? .streaming : .ended))
            // The window's late failure changes nothing of it
            controller.pictureInPicture(.failed)
            #expect(controller.consoleParked == parks && !controller.suspended)
            controller.returnedToForeground()
            #expect(controller.phase == (parks ? .streaming : .ended))
            await controller.leave(quit: false)
        }
    }

    /// Nothing stays held in the game while nobody plays, and the player has the controls again on the return, also from an open menu
    /// (`PsConnection.stop`, which parks).
    @Test func aParkLetsGoOfWhatIsHeldAndTheReturnGivesTheControlsBack() async throws {
        for menu in [false, true] {
            let (controller, console, geranos, lt) = await touchPlay()
            geranos.touch(1, .began, at: lt, time: 0)
            geranos.touch(1, .ended, at: lt, time: 50)
            #expect(console.sent.l2 == 255, "a tap holds it")
            if menu { controller.openMenu() }
            _ = controller.enteredBackground()
            #expect(controller.consoleParked && console.sent.l2 == 0)
            controller.loaderEnded()
            #expect(controller.input?.paused == true, "nothing is played behind the app")
            controller.returnedToForeground()
            #expect(!controller.menuOpen && controller.input?.paused == false, "menu \(menu)")
            geranos.touch(2, .began, at: lt, time: 1000)
            geranos.touch(2, .ended, at: lt, time: 1050)
            #expect(console.sent.l2 == 255)
            await controller.leave(quit: false)
        }
    }

    /// Control Center takes the fingers, and a latch has none: it is let go with the focus (`GeranosControls.onWindowFocusChanged`).
    @Test func aLatchedTriggerIsLetGoWithTheFocus() async {
        let (controller, console, geranos, lt) = await touchPlay()
        geranos.touch(1, .began, at: lt, time: 0)
        geranos.touch(1, .ended, at: lt, time: 50)
        #expect(console.sent.l2 == 255)
        controller.focusLost()
        #expect(console.sent.l2 == 0)
        await controller.leave(quit: false)
    }

    /// A PlayStation stream played with DELOS Geranos, and where its LT is.
    private func touchPlay() async -> (StreamController, PlayStationInput, GeranosControls, CGPoint) {
        var values = StreamSettings()
        values.set(.geranos, .bool(true))
        values.set(.geranosLayout, .text("action"))
        let geranos = GeranosControls(values: values, playStation: true), console = PlayStationInput(), calls = ConsoleCalls()
        geranos.layOut(size: CGSize(width: 1500, height: 700), insets: EdgeInsets(), mmPerPoint: 0.1)
        let controller = StreamController(geranos: geranos) { ConsoleSteps(calls, input: console) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        controller.backgroundGrace = FakeGrace(.seconds(30))
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        controller.loaderEnded()
        let spot = geranos.touch!.layout.controls.first { $0.button == .lt }!
        return (controller, console, geranos, CGPoint(x: Double(spot.x) * 10, y: Double(spot.y) * 10))
    }

    /// Away before the first picture: nothing is shown there, so the wait for it begins anew with the return.
    @Test func aSessionParkedBeforeItsFirstPictureWaitsForItAfterTheReturn() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        controller.backgroundGrace = FakeGrace(.seconds(30))
        controller.presentedFrames = { 0 }
        controller.noFrameDeadline = .milliseconds(200)
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        _ = controller.enteredBackground()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(controller.phase == .streaming && controller.consoleParked)
        controller.returnedToForeground()
        #expect(controller.phase == .streaming)
        await eventually { controller.phase == .failed(StreamText.noVideoFrame()) }
        #expect(controller.phase == .failed(StreamText.noVideoFrame()))
    }

    /// Back on another network the session is opened anew, which may take longer than the first picture may: its wait begins with the session.
    @Test func aSessionOpenedAnewAfterTheParkHasItsWholeTimeForThePicture() async {
        let calls = ConsoleCalls(), actions = ConsoleActions(calls)
        actions.streamsAtOnce = false
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = actions
        controller.backgroundGrace = FakeGrace(.seconds(30))
        controller.presentedFrames = { 0 }
        controller.noFrameDeadline = .milliseconds(200)
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        _ = controller.enteredBackground()
        controller.returnedToForeground()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(controller.phase == .streaming, "it still connects")
        actions.streams?()
        await eventually { controller.phase == .failed(StreamText.noVideoFrame()) }
        #expect(controller.phase == .failed(StreamText.noVideoFrame()))
    }

    /// The park ends before the system's time does: the session is closed as without a park and the time given back.
    @Test func aParkThatRunsOutClosesTheSessionAndGivesTheTimeBack() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        let grace = FakeGrace(StreamController.parkMargin + .milliseconds(20))
        controller.backgroundGrace = grace
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        _ = controller.enteredBackground()
        await eventually { calls.values.contains("stop") && !grace.running }
        #expect(calls.values == ["park", "stop"])
        #expect(controller.phase == .ended)
        #expect(!controller.consoleParked && !grace.running)
        controller.returnedToForeground()
        #expect(controller.phase == .ended)
    }

    /// The system ends its time first (its expiration handler): the same clean close.
    @Test func theSystemEndingTheTimeClosesTheParkedSession() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        let grace = FakeGrace(.seconds(30))
        controller.backgroundGrace = grace
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        _ = controller.enteredBackground()
        grace.expired?()
        await eventually { !grace.running }
        #expect(calls.values == ["park", "stop"])
        #expect(controller.phase == .ended)
    }

    /// Without background time (or less than the margin) the stream ends at once, as before.
    @Test func withoutBackgroundTimeTheConsoleStreamEnds() async {
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = ConsoleActions(calls)
        controller.backgroundGrace = FakeGrace(.seconds(3))
        controller.start(display: display)
        await eventually { controller.phase == .streaming }
        await controller.enteredBackground()?.value
        #expect(calls.values == ["stop"])
        #expect(controller.phase == .ended)
    }

    @Test func microphoneMenuOnlyMutesAnExistingCaptureWithoutChangingSettings() {
        let calls = ConsoleCalls()
        let actions = ConsoleActions(calls)
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        controller.playStationActions = actions
        guard case .rows(let absent) = controller.menuContent(.category(.console)) else { Issue.record("Missing rows"); return }
        #expect(!absent.contains { $0.id == "ps-microphone" })
        actions.microphoneAvailable = true
        guard case .rows(let present) = controller.menuContent(.category(.console)) else { Issue.record("Missing rows"); return }
        #if !os(tvOS)
        let settingBefore = controller.playStationSettings.microphone
        present.first { $0.id == "ps-microphone" }?.activate()
        #expect(actions.microphoneMuted)
        #expect(controller.playStationSettings.microphone == settingBefore)
        #else
        #expect(!present.contains { $0.id == "ps-microphone" })
        #endif
    }

    @Test func microphoneMenuReadsTheCurrentSessionAfterReplacement() throws {
        #if !os(tvOS)
        let calls = ConsoleCalls()
        let controller = StreamController { ConsoleSteps(calls) }
        controller.menuVariant = .playStation
        let old = ConsoleActions(calls)
        old.microphoneAvailable = true
        controller.playStationActions = old
        guard case .rows(let first) = controller.menuContent(.category(.console)) else { Issue.record("Missing rows"); return }
        try #require(first.first { $0.id == "ps-microphone" }).activate()
        #expect(old.microphoneMuted)

        let fresh = ConsoleActions(calls)
        fresh.microphoneAvailable = true
        controller.playStationActions = fresh
        guard case .rows(let next) = controller.menuContent(.category(.console)) else { Issue.record("Missing rows"); return }
        let row = try #require(next.first { $0.id == "ps-microphone" })
        guard case .toggle(let on) = row.value else { Issue.record("Missing toggle"); return }
        #expect(on)
        row.activate()
        #expect(fresh.microphoneMuted)
        #expect(old.microphoneMuted)
        #endif
    }
}

/// A kept console session is taken back only on the same network and while it still streams; otherwise the same start
/// opens a new session, LAN first (PsParserBehaviorTest parkedSessionOnAnotherNetwork… and PsConnection.resumeParked of
/// DELOS for Android, 4669f9dbb).
struct PlayStationParkResumeTests {
    private static let home = "192.168.1.20"
    private static let hotspot = "172.20.10.2"

    final class Quiet: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64?
        init(_ value: UInt64?) { self.value = value }
        var ms: UInt64? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    @Test func onlyTheSameNetworkKeepsTheSessionsPath() {
        #expect(!PlayStationLiveStream.sameNetwork(Self.home, nil))
        #expect(!PlayStationLiveStream.sameNetwork(nil, nil))
        #expect(!PlayStationLiveStream.sameNetwork(Self.hotspot, Self.home))
        #expect(PlayStationLiveStream.sameNetwork(Self.home, Self.home))
    }

    @Test func aSessionKeptOnAnotherNetworkIsNotTakenBack() async {
        // A hotspot left for home Wi-Fi: the session's path is gone, a new session takes the LAN first
        let why = await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.hotspot, network: Self.home, quietMs: { 0 })
        #expect(why?.contains("another network") == true)
        #expect(await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: nil, quietMs: { 0 }) != nil)
    }

    @Test func aSessionThatStreamsOnTheSameNetworkIsTakenBack() async {
        #expect(await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: Self.home, quietMs: { 20 }) == nil)
        // Packets come again within the wait: taken back. The first look and the first of the wait are still quiet
        let looks = Quiet(0)
        #expect(await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: Self.home, quietMs: {
            looks.ms = (looks.ms ?? 0) + 1
            return (looks.ms ?? 0) <= 2 ? 3_000 : 10
        }) == nil)
        #expect(looks.ms == 3)
    }

    @Test func aSessionThatWentQuietOrSendsNothingIsNotTakenBack() async {
        // Quiet longer than the park allows, or the stream gone: closed at once
        #expect(await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: Self.home,
                                                         quietMs: { PlayStationLiveStream.parkQuietMs + 1 }) != nil)
        #expect(await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: Self.home, quietMs: { nil }) != nil)
        // No fresh packet within the wait
        let started = ContinuousClock.now
        let why = await PlayStationLiveStream.notTakenBack(parkedNetwork: Self.home, network: Self.home, quietMs: { 3_000 }, resumePacketMs: 200)
        #expect(why?.contains("no packet") == true)
        #expect(ContinuousClock.now - started >= .milliseconds(200))
    }
}
