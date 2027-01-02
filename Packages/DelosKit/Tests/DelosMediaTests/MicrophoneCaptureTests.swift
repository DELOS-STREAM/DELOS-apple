#if os(macOS)
import AppKit
import AVFAudio
import Foundation
import Synchronization
import Testing
@testable import DelosMedia

/// A microphone the system can stop, and whose starts it can refuse.
private final class FakeMicrophone: MicrophoneInput, @unchecked Sendable {
    struct State {
        var running = false
        var refused = false
        var rate = 48_000.0
        var opens = 0
        var starts = 0
        var tap: (@Sendable (AVAudioPCMBuffer) -> Void)?
        var tapped: AVAudioFormat?
    }

    struct Refused: Error {}
    let state = Mutex(State())

    private static func format(_ rate: Double) -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)! }
    var isRunning: Bool { state.withLock { $0.running } }
    var hardware: AVAudioFormat? { Self.format(state.withLock { $0.rate }) }

    func open(_ tap: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat {
        state.withLock {
            $0.opens += 1
            $0.running = false
            $0.tap = tap
            $0.tapped = Self.format($0.rate)
            return $0.tapped!
        }
    }

    func start() throws {
        try state.withLock {
            $0.starts += 1
            if $0.refused { throw Refused() }
            $0.running = true
        }
    }

    func close() {
        state.withLock {
            $0.running = false
            $0.tap = nil
        }
    }

    /// The system stops it, and refuses the next starts.
    func breaks(refused: Bool = true) { state.withLock { ($0.running, $0.refused) = (false, refused) } }
    func mends() { state.withLock { $0.refused = false } }

    /// 10 ms of the device's sound, [times] over, as long as it records.
    func speak(_ times: Int = 10) {
        let (tap, format) = state.withLock { ($0.running ? $0.tap : nil, $0.tapped) }
        guard let tap, let format else { return }
        for _ in 0..<times {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 100))!
            buffer.frameLength = buffer.frameCapacity
            for index in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][index] = Float(sin(Double(index) * 0.1)) / 4 }
            tap(buffer)
        }
    }
}

/// The console's voice chat over a changed device, an interruption and a reset. Serialized: the captures hear the same notifications.
@Suite(.serialized) final class MicrophoneCaptureTests: Sendable {
    private let microphone = FakeMicrophone()
    private let sent = Mutex<[Int]>([])
    private let permitted = Mutex(true)
    private let active = Mutex(true)

    private func capture(activateAgain: TimeInterval = 60) throws -> MicrophoneCapture {
        let capture = MicrophoneCapture(microphone, permitted: { [self] in permitted.withLock { $0 } }, activate: { [self] in active.withLock { $0 } },
                                        activateAgain: activateAgain) { [self] packet in sent.withLock { $0.append(packet.count) } }
        try capture.start()
        #expect(capture.isRecording)
        return capture
    }

    private func tell(_ capture: MicrophoneCapture, _ event: AudioRestarter.Event) {
        capture.tell(event)
        capture.settle()
    }

    private func starts() -> Int { microphone.state.withLock { $0.starts } }

    private func eventually(_ condition: () -> Bool) async {
        let until = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < until { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test(arguments: [AudioRestarter.Event.interruptionEnded(shouldResume: true), .appBecameActive, .retry])
    func aFailedRestartIsMadeUpForAtTheNextGoodMoment(moment: AudioRestarter.Event) throws {
        let capture = try capture()
        defer { capture.stop() }
        capture.muted = true
        microphone.breaks()
        tell(capture, .configurationChange)
        #expect(!capture.isRecording, "the console hears nothing, so the menu has no microphone")
        microphone.mends()
        tell(capture, moment)
        #expect(capture.isRecording && capture.muted)
        microphone.speak()
        #expect(sent.withLock { $0 } == [], "muted as before")
        capture.muted = false
        microphone.speak()
        #expect(sent.withLock { $0.count >= 9 && $0.allSatisfy { $0 == MicrophoneCapture.packet } })
        let before = starts()
        tell(capture, moment)
        #expect(starts() == before, "a microphone that records is left alone")
    }

    @Test func itWaitsForTheEndOfAnInterruption() throws {
        let capture = try capture()
        defer { capture.stop() }
        microphone.breaks(refused: false)
        tell(capture, .interruptionBegan)
        #expect(!capture.isRecording)
        tell(capture, .configurationChange)
        #expect(!capture.isRecording && starts() == 1)
        tell(capture, .interruptionEnded(shouldResume: false))
        #expect(capture.isRecording)
    }

    @Test func aDeviceWithAnotherFormatGetsATapAndAConverterOfItsOwn() throws {
        let capture = try capture()
        defer { capture.stop() }
        microphone.breaks(refused: false)
        tell(capture, .configurationChange)
        #expect(capture.isRecording && microphone.state.withLock { $0.opens } == 1, "the same format keeps its tap")
        microphone.breaks(refused: false)
        microphone.state.withLock { $0.rate = 16_000 }
        tell(capture, .configurationChange)
        #expect(capture.isRecording && microphone.state.withLock { $0.opens } == 2)
        microphone.speak(20)
        #expect(sent.withLock { (17...20).contains($0.count) && $0.allSatisfy { $0 == MicrophoneCapture.packet } }, "20 times 10 ms, less the converter's start")
    }

    @Test func aResetIsMadeUpForOnceTheSessionIsSetUpAnew() throws {
        let capture = try capture()
        defer { capture.stop() }
        // The old engine may say that it runs
        microphone.state.withLock { $0.refused = true }
        tell(capture, .mediaServicesReset)
        #expect(!capture.isRecording)
        microphone.mends()
        capture.sessionRenewed()
        capture.settle()
        #expect(capture.isRecording && microphone.state.withLock { $0.opens } == 3)
    }

    @Test func aSessionThatCannotBeActivatedYetIsAskedAgain() async throws {
        let capture = try capture(activateAgain: 0.01)
        defer { capture.stop() }
        active.withLock { $0 = false }
        microphone.breaks(refused: false)
        tell(capture, .interruptionEnded(shouldResume: true))
        #expect(!capture.isRecording && starts() == 1)
        active.withLock { $0 = true }
        await eventually { capture.isRecording }
        #expect(capture.isRecording)
    }

    @Test func aChangedConfigurationAloneIsFollowedOnlySoManyTimes() throws {
        let capture = try capture()
        defer { capture.stop() }
        microphone.breaks()
        for _ in 0..<10 { tell(capture, .configurationChange) }
        let opens = microphone.state.withLock { $0.opens }
        #expect(opens == 1 + MicrophoneCapture.changeLimit)
        microphone.mends()
        tell(capture, .appBecameActive)
        #expect(capture.isRecording)
    }

    @Test func nothingRecordsWithoutThePermissionOrAfterTheStop() async throws {
        let capture = try capture(activateAgain: 0.01)
        microphone.breaks(refused: false)
        permitted.withLock { $0 = false }
        tell(capture, .appBecameActive)
        #expect(!capture.isRecording && starts() == 1)
        permitted.withLock { $0 = true }
        // Asked again while it stops
        active.withLock { $0 = false }
        tell(capture, .appBecameActive)
        capture.stop()
        active.withLock { $0 = true }
        for event in [AudioRestarter.Event.configurationChange, .interruptionEnded(shouldResume: true), .appBecameActive, .mediaServicesReset, .retry] { tell(capture, event) }
        try await Task.sleep(for: .milliseconds(50))
        capture.settle()
        #expect(!capture.isRecording && starts() == 1 && !microphone.isRunning)
    }

    /// The system's own notifications reach it: a changed configuration, then the app in front.
    @Test func itHearsTheSystem() async throws {
        let capture = try capture()
        defer { capture.stop() }
        microphone.breaks()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: nil)
        await eventually { !capture.isRecording }
        #expect(!capture.isRecording)
        microphone.mends()
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await eventually { capture.isRecording }
        #expect(capture.isRecording)
    }
}
#endif
