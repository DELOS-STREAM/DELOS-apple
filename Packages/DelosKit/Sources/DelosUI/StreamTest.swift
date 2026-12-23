import DelosCore
import DelosData
import DelosMedia
import Foundation
import Observation

/// Whether the next PC stream is a guided stream test (the Debug info screen's Stream test row, in every build): armed
/// there, taken by the stream that starts next. Kept in memory only.
@MainActor
@Observable
final class StreamTest {
    static let shared = StreamTest()
    static let rowID = "stream_test"

    private(set) var armed = false

    func toggle() { armed.toggle() }
    func arm() { armed = true }

    /// Whether the stream that starts now is the test; the one after it is not. A console's stream never is, and leaves the
    /// test armed for the next PC stream: it has none of the phases' reconnecting.
    func take(console: Bool = false) -> Bool {
        guard armed, !console else { return false }
        armed = false
        return true
    }

    var row: DebugRow {
        DebugRow(id: Self.rowID, section: .diagnostics, icon: Symbols.speed, label: L("stream_test_label"),
                 value: .action(label: armed ? L("stream_test_ready") : nil), description: L("stream_test_description"))
    }
}

/// One guided stream test (``StreamTestPlan``): its phases one after another, each a connection of its own to the game that
/// keeps running on the PC, measured by a ``StreamTestRecorder``. ``StreamController`` drives it: it begins a phase when its
/// picture is the player's, reconnects between them, and ends the test when the stream is left, closed or sent to the
/// background. The player's settings are never written: a phase lays its three choices over a copy.
@MainActor
@Observable
final class StreamTestRun {
    /// Why a test is over; the raw value goes into the log.
    enum End: String {
        case finished
        case left = "the player left"
        case background = "the app went to the background"
        case closed = "the stream ended"
        case failed = "the stream failed"
    }

    /// How long a phase streams, from the moment its picture is the player's.
    static let phaseDuration = Duration.seconds(40)

    /// The phases go on; false for good once the test is over, and the stream then uses the player's own settings.
    private(set) var active = true
    @ObservationIgnored let phases: [StreamTestPhase]
    @ObservationIgnored private(set) var index = 0
    /// What measures the connection being made or running; nil once the test is over.
    @ObservationIgnored private(set) var recorder: StreamTestRecorder?
    /// What the phase's header adds about the renderer and the device; the screen sets it.
    @ObservationIgnored var facts: () -> String = { "" }

    @ObservationIgnored private let own: StreamSettings
    @ObservationIgnored private let ownRenderer: RendererChoice
    @ObservationIgnored private let refreshRate: Int
    @ObservationIgnored private let duration: Duration
    @ObservationIgnored private let write: @Sendable (String) -> Void
    @ObservationIgnored private var results: [String] = []
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// The renderer that exists was made for this setup, and for this phase's recorder.
    @ObservationIgnored private var rendererSetup: StreamTestSetup
    @ObservationIgnored private var rendererIndex = 0
    /// The test ended while the stream goes on (the background): the player is told once it is back.
    @ObservationIgnored private var owesNotice = false

    init(
        settings: StreamSettings, renderer: RendererChoice = .current, refreshRate: Int = 60, duration: Duration = phaseDuration,
        write: @escaping @Sendable (String) -> Void = StreamTestLog.write
    ) {
        own = settings
        ownRenderer = renderer
        self.refreshRate = refreshRate
        self.duration = duration
        self.write = write
        let setup = StreamTestSetup(framePacing: settings.framePacing, asyncDecode: settings.bool(.asyncDecode), renderer: renderer)
        phases = StreamTestPlan.phases(own: setup, pyroWave: settings.codec == .pyroWave)
        rendererSetup = setup
        write("start: \(phases.count) phases of \(Int(duration / .seconds(1))) s: "
            + phases.map(\.kind.rawValue).joined(separator: ", "))
        recorder = makeRecorder()
    }

    /// The setup the next connection streams with: the phase's, or the player's own once the test is over.
    var setup: StreamTestSetup { active ? phases[index].setup : phases[0].setup }

    /// The player's settings with the phase's choices over them, for the connection and its renderer.
    var settings: StreamSettings {
        var settings = own
        // The player's own go through untouched
        guard setup != phases[0].setup else { return settings }
        settings.framePacing = setup.framePacing
        settings.set(.asyncDecode, .bool(setup.asyncDecode))
        return settings
    }

    /// Makes the renderer of the next connection with `make` when the one that exists was made for another phase. A renderer
    /// of the player's own settings stays when the test is over.
    func prepareRenderer(_ make: (StreamSettings, RendererChoice, StreamTestRecorder?) -> Void) {
        guard rendererSetup != setup || active && rendererIndex != index else { return }
        rendererSetup = setup
        rendererIndex = index
        make(settings, setup.renderer, recorder)
    }

    /// The connection's picture is the player's: its phase begins, and `over` is called when its time is up. False when it
    /// has begun already or the test is over.
    func begin(video: NegotiatedVideo?, bitrateKbps: Int, over: @escaping @MainActor () -> Void) -> Bool {
        guard active, !begun, let recorder else { return false }
        begun = true
        var stream = ""
        if let video {
            stream = "codec=\(video.codecName ?? "unknown") hdr=\(video.format.isDisjoint(with: .tenBit) ? "off" : "on") "
                + "size=\(video.width)x\(video.height) "
        }
        let process = ProcessInfo.processInfo
        recorder.begin(facts: stream + "fps=\(settings.streamFPS(refreshRate: refreshRate)) bitrate=\(bitrateKbps)kbps "
            + "device=\(DeviceFacts.model) os=\"\(DeviceFacts.system)\" heat=\(process.thermalState.rawValue) "
            + "lowpower=\(process.isLowPowerModeEnabled ? "on" : "off") \(facts())", bitrateKbps: bitrateKbps)
        let duration = duration
        timer = Task {
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            over()
        }
        return true
    }

    /// The phase is over. True when another one follows, which needs a new connection; else the test has finished and the
    /// stream goes on: the last phase runs with the player's own settings.
    func next() -> Bool {
        guard active else { return false }
        guard index + 1 < phases.count else {
            end(.finished)
            return false
        }
        closePhase()
        index += 1
        recorder = makeRecorder()
        return true
    }

    /// The connection failed or was lost. True when the next phase tries instead: each phase gets one connection. A failure
    /// with the player's own settings is the stream's, not the test's, and ends it.
    func goesOn(afterFailure reason: String) -> Bool {
        guard active else { return false }
        write("failed \(index + 1)/\(phases.count) \(phases[index].kind.rawValue): \(reason)")
        guard index > 0, index + 1 < phases.count else {
            end(.failed)
            return false
        }
        return next()
    }

    /// Ends the test, once: the phase's summary and the comparison of all of them.
    func end(_ reason: End) {
        guard active else { return }
        closePhase()
        active = false
        recorder = nil
        owesNotice = reason == .background
        for result in results { write(result) }
        write("end: \(reason.rawValue)")
    }

    /// Whether the player has yet to be told that the test stopped, once.
    func takeNotice() -> Bool {
        defer { owesNotice = false }
        return owesNotice
    }

    private func closePhase() {
        timer?.cancel()
        timer = nil
        begun = false
        if let result = recorder?.finish() { results.append(result) }
    }

    private func makeRecorder() -> StreamTestRecorder {
        StreamTestRecorder(
            phase: phases[index], number: index + 1, of: phases.count, fps: settings.streamFPS(refreshRate: refreshRate), write: write)
    }
}
