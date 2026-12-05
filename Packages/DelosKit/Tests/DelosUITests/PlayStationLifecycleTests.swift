import DelosCore
import DelosData
import DelosInput
import Foundation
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
    var input: (any StreamInputSink)? { nil }
    init(_ calls: ConsoleCalls) {
        self.calls = calls
        (events, emit) = AsyncStream.makeStream(of: StreamEvent.self)
    }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) { emit.yield(.connectionStarted) }
    func stop() async { calls.values.append("stop"); emit.finish() }
    func quitApp() async -> Bool { calls.values.append("quit"); return true }
}

@MainActor private final class ConsoleActions: PlayStationStreamActions {
    let calls: ConsoleCalls
    var microphoneAvailable = false
    var microphoneMuted = false
    init(_ calls: ConsoleCalls) { self.calls = calls }
    func restMode() async { await Task.yield(); calls.values.append("rest") }
    func create() { calls.values.append("create") }
    func setMicrophoneMuted(_ muted: Bool) { microphoneMuted = muted }
    func setGyroAim(_ mode: String) {}
}

@MainActor struct PlayStationLifecycleTests {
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

    /// PsConnection.kt:248-260: the step-down request is 720p at most, an automatic bitrate takes that size's ceiling and a
    /// fixed one is kept.
    @Test func stepDownRequestIs720pAtMost() {
        let suite = "ps-routing-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.resolution = "1920x1080"
        let automatic = PlayStationStreamTarget.request(settings: settings, target: .ps5v1, stepDown: true, supportsHDR: true)
        #expect(automatic.width == 1280 && automatic.height == 720)
        #expect(automatic.bitrateKbps == 20_000)
        settings.autoBitrate = false
        settings.bitrateKbps = 35_000
        #expect(PlayStationStreamTarget.request(settings: settings, target: .ps5v1, stepDown: true, supportsHDR: true).bitrateKbps == 35_000)
        settings.resolution = "640x360"
        #expect(PlayStationStreamTarget.request(settings: settings, target: .ps5v1, stepDown: true, supportsHDR: true).height == 360)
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
