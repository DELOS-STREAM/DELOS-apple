#if DELOS_XBOX
import CoreMedia
import DelosCore
import DelosData
import DelosMedia
@testable import DelosXbox
import Foundation
import QuartzCore
import Testing
@testable import DelosUI

/// A phone call has the device's sound.
@MainActor private final class CallSession: StreamAudioSession {
    private struct Busy: Error {}
    private(set) var prepared = 0
    private(set) var restored = 0
    func prepare(microphone: Bool) async throws {
        prepared += 1
        throw Busy()
    }
    func restore() async { restored += 1 }
}

private final class NoPicture: VideoRenderer, @unchecked Sendable {
    let name = "Test"
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { true }
    func flush() {}
    func presentationCounters() async -> VideoPresentationCounters? { nil }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}

/// The service, the decoder and the sound of an account that is signed out: a start ends at its first step, and nothing leaves the device.
private final class SignedOut: XboxHttp, XboxStore, XboxDecoder, XboxSpeaker, @unchecked Sendable {
    func send(_ request: XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer { throw XboxNoAnswer(reason: "test") }
    var refreshToken: String?
    var pendingSession: String?
    var account: String?
    var server: String?
    let installID = "test"
    func setup(width: Int, height: Int, framesPerSecond: Int) -> Bool { true }
    func submit(_ frame: XboxVideoFrame) -> Bool { true }
    func cleanup() {}
    func open(samples: Int, swapChannels: Bool) -> Bool { true }
    func received() {}
    func hold(keepMs: Int, atMostMs: Int) -> Int { atMostMs }
    func play(_ units: [[UInt8]?]) {}
    func close() {}
}

@MainActor @Suite struct XboxLiveStreamTests {
    /// As a PC's stream does: it starts silent, and the audio output takes the sound once the call is over.
    @Test func aPhoneCallDoesNotKeepTheStreamFromStarting() async throws {
        let call = CallSession(), suite = "xbox-live-stream-tests"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let prefs = XboxPrefs.prepared(try #require(UserDefaults(suiteName: suite)))
        var opened = 0
        let stream = XboxLiveStream(
            .console("console"), name: "XBOX", mode: XboxVideoMode(width: 1920, height: 1080, framesPerSecond: 60),
            settings: PlayStationSettings(defaults: prefs), renderer: NoPicture(), audioSession: call
        ) { target, mode, metered, renderer, _, listener in
            opened += 1
            let parts = SignedOut(), clock = SystemXboxClock(), log = XboxLog { _ in }, tokens = XboxTokens(parts, clock, parts, log)
            let connection = XboxConnection(
                target, mode: mode, prefs: prefs, metered: metered,
                parts: XboxConnection.Parts(http: parts, tokens: { tokens }, store: parts, clock: clock, log: log, transports: { _, _, _ in nil },
                                            decoder: parts, speaker: parts, counters: { nil }),
                listener: listener)
            let watchdog = WatchdogVideoRenderer(renderer: renderer), video = VideoOutput(renderer: watchdog, supportedFormats: .h264)
            return (connection, StreamStatisticsSource(video: video.statistics, renderer: renderer, watchdog: watchdog, roundTrip: { nil }, console: { nil }))
        }
        do throws(StreamError) {
            try await stream.connect()
            Issue.record("a signed-out account streams")
        } catch {
            // The service's own first step, not the sound
            guard case .consoleFailed = error else { Issue.record("\(error)"); return }
        }
        #expect(call.prepared == 1 && opened == 1)
        await stream.stop()
        #expect(call.restored == 1)
    }
}
#endif
