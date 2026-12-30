import DelosCore
import DelosHost
import DelosInput
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import DelosData
@testable import DelosMedia
@testable import DelosUI

/// One connection of a tested stream, driven by the test.
@MainActor
private final class TestSteps: StreamSteps {
    let pcName = "Gaming-PC"
    let appName = "Desktop"
    let events: AsyncStream<StreamEvent>
    let continuation: AsyncStream<StreamEvent>.Continuation
    var input: (any StreamInputSink)? { nil }
    let negotiatedVideo: NegotiatedVideo? = NegotiatedVideo(format: .hevcMain10, width: 3840, height: 2160)
    let bitrateKbps: Int? = 100_000
    /// What the connection was made with.
    let settings: StreamSettings
    var launchFailure: LaunchFailure?
    private(set) var stops = 0
    private(set) var quits = 0

    init(settings: StreamSettings) {
        self.settings = settings
        (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self)
    }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        if let launchFailure { throw launchFailure }
    }

    func connect() async throws(StreamError) { continuation.yield(.connectionStarted) }

    func stop() async {
        stops += 1
        continuation.finish()
    }

    func quitApp() async -> Bool {
        quits += 1
        return true
    }
}

private final class Lines: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    var add: @Sendable (String) -> Void { { [self] line in lines.withLock { $0.append(line) } } }
    func contains(_ text: String) -> Bool { all.contains { $0.contains(text) } }
}

/// A stream with a test, as ``StreamScreen`` sets it up, with fake connections and renderers.
@MainActor
private final class TestedStream {
    let lines = Lines()
    let run: StreamTestRun
    var steps: [TestSteps] = []
    /// The renderers made after the first: their settings, choice and whether they are measured.
    var renderers: [(pacing: FramePacing, async: Bool, choice: RendererChoice, measured: Bool)] = []
    var toasts: [String] = []
    /// Fails the launches of these connections (from 0).
    var failing: Set<Int> = []
    private(set) var controller: StreamController!

    init(settings: StreamSettings = StreamSettings(), duration: Duration = .seconds(60)) {
        let run = StreamTestRun(settings: settings, renderer: .automatic, duration: duration, write: lines.add)
        self.run = run
        controller = StreamController { [unowned self] in
            let steps = TestSteps(settings: run.settings)
            if failing.contains(self.steps.count) { steps.launchFailure = .offline }
            self.steps.append(steps)
            return steps
        }
        controller.test = run
        controller.prepareAttempt = { [unowned self] in
            run.prepareRenderer { settings, choice, recorder in
                self.renderers.append((settings.framePacing, settings.bool(.asyncDecode), choice, recorder != nil))
            }
        }
        controller.toast = { [unowned self] text, _, _ in toasts.append(text) }
        controller.start(display: DisplayInfo(pixelWidth: 3840, pixelHeight: 2160, maxFramesPerSecond: 60, largeScreen: true))
    }

    /// Waits for connection `number` (from 1) and ends its launch scene.
    func arrive(_ number: Int) async {
        await eventually { self.steps.count == number && self.controller.phase == .streaming }
        controller.loaderEnded()
    }
}

@MainActor
private func eventually(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(2)) }
}

#if os(macOS)
/// The real screens: Debug info arms the test, the PC stream that opens takes it.
@MainActor
@Suite struct StreamTestScreensTests {
    @Test func debugInfosRowArmsTheNextPCStream() async {
        let shell = ShellHarness()
        await shell.open(.debugInfo)
        #expect(await shell.waitFor(StreamTest.rowID))
        shell.letGatesPass()
        shell.navigator.focus.focus(AnyHashable(StreamTest.rowID))
        shell.press(.accept)
        #expect(StreamTest.shared.armed)
        #expect(shell.fx.toasts.current?.text == L("stream_test_armed_toast"))
        shell.press(.accept)
        #expect(!StreamTest.shared.armed)
        #expect(shell.fx.toasts.current?.text == L("stream_test_off_toast"))
        shell.press(.accept)

        let fx = ShellFixture()
        fx.navigator.push(.stream(hostID: ShellFixture.hostID, appID: 1))
        let host = ScreenHost(size: CGSize(width: 1920, height: 1080)) { fx.environment(StreamOnly(navigator: fx.navigator)) }
        #expect(await host.until { !StreamTest.shared.armed })
        // The stream screen goes, and gives back what it held
        fx.navigator.back()
        await host.until { false }
    }

    private struct StreamOnly: View {
        let navigator: Navigator

        var body: some View {
            if case let .stream(hostID, appID) = navigator.current {
                StreamScreen(hostID: hostID, appID: appID, settings: StreamSettings())
            }
        }
    }
}
#endif

@MainActor
@Suite struct StreamTestRunTests {
    @Test func armingIsForTheNextStreamOnlyAndCanBeTakenBack() {
        let test = StreamTest()
        func value() -> SettingValue? { DiagnosticsActions.rows(.about, reading: false, armed: test.armed).first { $0.id == StreamTest.rowID }?.value }
        #expect(!test.take(), "not armed: a normal stream")
        test.toggle()
        #expect(test.armed && value() == .action(label: L("stream_test_ready")))
        test.toggle()
        #expect(!test.armed && value() == .action(label: nil))
        #expect(!test.take())
        test.toggle()
        #expect(!test.take(console: true) && test.armed, "a PlayStation stream is no test and keeps it for the next PC stream")
        #expect(test.take())
        #expect(!test.armed && !test.take())
    }

    @Test func thePhasesReconnectWithTheirOwnSettingsAndTheGameKeepsRunning() async {
        let stream = TestedStream(duration: .milliseconds(20))
        for number in 1...5 {
            await stream.arrive(number)
            #expect(stream.toasts.last == L("stream_test_phase", Int32(number), Int32(5)))
        }
        await eventually { !stream.run.active }
        // Each connection was closed before the next, and the last one goes on
        #expect(stream.steps.map(\.stops) == [1, 1, 1, 1, 0])
        #expect(stream.steps.allSatisfy { $0.quits == 0 })
        #expect(stream.controller.phase == .streaming)
        #expect(stream.toasts.last == L("stream_test_finished"))
        #expect(stream.steps.map(\.settings.framePacing) == [.lowestLatency, .lowestLatency, .balanced, .lowestLatency, .lowestLatency])
        let own = StreamSettings().bool(.asyncDecode)
        #expect(stream.steps.map { $0.settings.bool(.asyncDecode) } == [own, !own, own, own, own])
        // The first renderer is the screen's; each later phase gets its own
        #expect(stream.renderers.map(\.choice) == [.automatic, .automatic, .layer, .automatic])
        #expect(stream.renderers.map(\.pacing) == [.lowestLatency, .balanced, .lowestLatency, .lowestLatency])
        #expect(stream.renderers.map(\.async) == [!own, own, own, own])
        #expect(!stream.renderers.contains { !$0.measured })
        let lines = stream.lines.all
        #expect(lines.filter { $0.hasPrefix("phase ") }.count == 5)
        #expect(lines.filter { $0.hasPrefix("summary ") }.count == 5)
        #expect(lines.suffix(6).dropLast().allSatisfy { $0.hasPrefix("result ") })
        #expect(lines.last == "end: finished")
        #expect(lines.contains { $0.contains("codec=HEVC hdr=on size=3840x2160 fps=60 bitrate=100000kbps device=") })
        await stream.controller.leave(quit: false)
        #expect(stream.lines.all.count == lines.count, "the test was over")
    }

    @Test func thePlayersSettingsStayAsTheyAre() {
        var settings = StreamSettings()
        settings.framePacing = .balanced
        settings.set(.asyncDecode, .bool(true))
        settings.set(.upscaler, .bool(true))
        let own = settings
        let run = StreamTestRun(settings: settings, renderer: .automatic, write: { _ in })
        #expect(run.settings == own)
        #expect(run.next())
        #expect(run.settings != own && run.settings.bool(.upscaler), "only the phase's choice differs")
        run.end(.left)
        #expect(run.settings == own && settings == own)
    }

    @Test func leavingEndsTheTestAndTheOverrides() async {
        let stream = TestedStream()
        await stream.arrive(1)
        #expect(stream.run.next())
        await stream.controller.leave(quit: false)
        #expect(!stream.run.active && stream.run.recorder == nil)
        #expect(stream.run.setup == stream.run.phases[0].setup)
        #expect(stream.lines.all.last == "end: the player left")
        #expect(stream.steps.count == 1 && stream.controller.phase == .ended)
    }

    @Test func theBackgroundEndsTheTestAndTheStreamComesBackWithThePlayersSettings() async {
        let stream = TestedStream(duration: .milliseconds(20))
        await stream.arrive(1)
        await eventually { stream.steps.count == 2 && stream.controller.phase == .streaming }
        await stream.controller.enteredBackground()?.value
        #expect(!stream.run.active)
        #expect(stream.lines.all.last == "end: the app went to the background")
        stream.controller.returnedToForeground()
        await stream.arrive(3)
        #expect(stream.steps[2].settings == StreamSettings())
        #expect(stream.renderers.last.map { $0.choice == .automatic && !$0.measured } == true)
        #expect(stream.toasts.last == L("stream_test_stopped"))
        await stream.controller.leave(quit: false)
    }

    @Test func aPhaseThatFailsIsLoggedAndTheNextOneTries() async {
        let stream = TestedStream(duration: .milliseconds(20))
        stream.failing = [1]
        await stream.arrive(1)
        await stream.arrive(3)
        #expect(stream.lines.contains("failed 2/5 decoding: "))
        #expect(stream.toasts.last == L("stream_test_phase", Int32(3), Int32(5)))
        #expect(stream.run.active)
        await stream.controller.leave(quit: false)
    }

    @Test func aConnectionThatIsLostInAPhaseGoesOnWithTheNext() async {
        let stream = TestedStream(duration: .seconds(60))
        await stream.arrive(1)
        #expect(stream.run.next())
        // The second phase's connection
        stream.steps[0].continuation.yield(.terminated(.noVideoTraffic))
        await stream.arrive(2)
        #expect(stream.run.index == 2 && stream.controller.phase == .streaming)
        await stream.controller.leave(quit: false)
    }

    @Test func aPCThatIsGoneEndsTheTestAfterOneTryEach() async {
        let stream = TestedStream(duration: .milliseconds(20))
        stream.failing = Set(1...20)
        await stream.arrive(1)
        await eventually { if case .failed = stream.controller.phase { true } else { false } }
        #expect(stream.steps.count == 5, "one connection per phase, never a loop")
        #expect(!stream.run.active)
        #expect(stream.lines.all.last == "end: the stream failed")
        // Try again is a stream with the player's own settings, without the test
        stream.failing = []
        stream.controller.retry()
        await stream.arrive(6)
        #expect(stream.steps[5].settings == StreamSettings())
        #expect(stream.steps.count == 6)
        await stream.controller.leave(quit: false)
    }

    @Test func aFailureOfThePlayersOwnSettingsIsTheStreams() async {
        let stream = TestedStream()
        await stream.arrive(1)
        stream.steps[0].continuation.yield(.terminated(.noVideoTraffic))
        await eventually { stream.controller.phase != .streaming }
        if case .failed = stream.controller.phase {} else { Issue.record("not failed") }
        #expect(!stream.run.active && stream.steps.count == 1)
    }

    @Test func pictureInPictureWaitsUntilTheTestIsOver() async {
        let stream = TestedStream()
        stream.controller.pictureInPictureEnabled = true
        await stream.arrive(1)
        #expect(!stream.controller.pictureInPictureMayStart)
        stream.run.end(.finished)
        #expect(stream.controller.pictureInPictureMayStart)
        await stream.controller.leave(quit: false)
    }

    /// The uploaded report holds 128 KiB: a whole test at 60 fps with every value there is and as many stutters as are
    /// written down must leave room for the rest of the log.
    @Test func aWholeTestFitsTheUploadedReport() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "stream-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = DiagLogWriter(directory: folder, capacity: .max)
        let zone = try #require(TimeZone(identifier: "UTC"))
        let log: @Sendable (_ text: String, _ thread: String) -> Void = { text, thread in
            writer.offer(DiagLine.format(
                epochMilliseconds: 1_798_000_000_000, zone: zone, level: .info, tag: "Stream", thread: thread, message: text))
        }
        // The current file is nearly full: it is rotated in the middle of the test
        let old = String(repeating: "x", count: 900)
        for _ in 0..<1070 { log(old, "main") }

        let written = Lines()
        let run = StreamTestRun(settings: StreamSettings(), renderer: .automatic, write: { line in
            written.add(line)
            log("\(StreamTestLog.prefix) \(line)", "test")
        })
        run.facts = {
            "display=3840x2160/59.9Hz tvhdr=on renderer=\"VideoToolbox + Metal + AVSampleBufferDisplayLayer\" upscaler=off tide=off"
        }
        repeat {
            let recorder = try #require(run.recorder)
            let begun = run.begin(video: NegotiatedVideo(format: .hevcMain10, width: 3840, height: 2160), bitrateKbps: 100_000) {}
            #expect(begun)
            stream(recorder, from: StreamTestRecorder.now, seconds: 40)
        } while run.next()

        let lines = written.all
        #expect(lines.filter { $0.hasPrefix("dump ") }.count == 15)
        #expect(lines.filter { $0.contains(" t=") && !$0.hasPrefix("dump ") }.count >= 5 * 39)
        let raw = writer.readAll()
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "diag-1.log").path), "the log was rotated")
        let info = DeviceInfo(
            delosVersion: "1.7.2", buildType: "release", buildNumber: "10702", deviceKind: "Apple TV", model: "AppleTV11,1",
            system: "tvOS 26.2", systemBuild: "23K53", chip: "Apple A12", architecture: "arm64", gpu: "Apple A12 GPU",
            screen: "3840x2160 at 60 Hz", network: "Ethernet", locale: "en-US", timeZone: "UTC+01:00", settings: [])
        let report = DiagnosticReports.build(
            info: info, rawLog: raw, scrubber: LogScrubber(context: ScrubContext(pcNames: ["Gaming-PC"])), generated: "now")
        let fitted = ReportUploader.fit(report.text).components(separatedBy: "\n").filter { $0.contains(StreamTestLog.prefix) }
        // Every line arrives, and the scrubber changed none
        #expect(fitted.map { String($0.split(separator: "\(StreamTestLog.prefix) ", maxSplits: 1).last ?? "") } == lines)
        let bytes = fitted.reduce(0) { $0 + $1.utf8.count + 1 }
        #expect(bytes < 90 * 1024, "\(bytes) bytes")
        #expect(bytes > 60 * 1024, "the test must fill the lines: \(bytes) bytes")
    }

    /// `seconds` of a troubled 60 fps stream through a phase's recorder: 150 ms in the decoder, a stutter every second.
    private func stream(_ recorder: StreamTestRecorder, from start: Double, seconds: Int) {
        let probe = recorder.probe
        var reading = StreamStatistics(
            width: 3840, height: 2160, codec: "HEVC", hdr: true, incomingFPS: 59.94, renderingFPS: 58.75, bandwidthKiBPerSecond: 12_000,
            lostFramesPercent: 0.17, networkMilliseconds: 12.4, networkVarianceMilliseconds: 3.7, hostMinimumMilliseconds: 3,
            hostMaximumMilliseconds: 26, hostAverageMilliseconds: 14.6, presentationDelayMilliseconds: nil, videoPackets: 0, fecPackets: 0)
        reading.receiveMbps = 98.76
        reading.repeatedRefreshesPerSecond = 12
        reading.lateRefreshesPerSecond = 11
        reading.audio = AudioPlaybackState(channels: 6, path: .engine, spatial: false, delayMilliseconds: 57.3)
        let stage = StageSummary(count: 60, averageMilliseconds: 151.2, p95Milliseconds: 163.4, maximumMilliseconds: 188.8)
        let short = StageSummary(count: 60, averageMilliseconds: 11.7, p95Milliseconds: 15.6, maximumMilliseconds: 29.8)
        for i in 0..<seconds * 60 {
            let time = start + Double(i) / 60
            let host = UInt64(i) * 16_667
            probe.received(number: 10_000 + i, hostUs: host, complete: time, handed: time + 0.001, bytes: 214_000, keyFrame: i == 0)
            probe.waiting(12)
            if i >= 9 {
                let source = Double(UInt64(i - 9) * 16_667) / 1_000_000
                probe.decoded(sourceTime: source, seconds: 0.150, at: time + 0.001)
                probe.displayed(sourceTime: source, at: time + (i % 60 == 0 ? 0.049 : 0.012))
            }
            probe.drawn(gpuSeconds: 0.0123)
            guard i % 60 == 59 else { continue }
            let window = AbFrames.Window(
                seconds: 1, decoded: 59, released: 47, skipped: 12, presented: 46, unshown: 1, decode: stage, handOff: short,
                frameWait: short, present: short, toPresent: short)
            recorder.window(reading, frames: window, presents: true, audio: (i / 6, i * 48, i * 24), now: time + 0.016)
        }
    }
}
