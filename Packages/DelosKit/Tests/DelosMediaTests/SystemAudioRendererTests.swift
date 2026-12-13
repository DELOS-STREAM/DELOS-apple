import AVFAudio
import CoreMedia
import Testing
@testable import DelosMedia

/// The system renderer for surround streams (``SystemAudioRenderer``) and the choices around it.
@Suite struct SystemAudioRendererTests {
    /// Stereo keeps the engine. On iOS, iPadOS and tvOS surround plays every channel through the engine where the output
    /// has them, goes through the spatial mixer on built-in speakers that spatialize (the system renderer crackled there),
    /// to the system renderer on spatial headphones, and is mixed down elsewhere. The Mac keeps the system renderer.
    @Test func surroundTakesThePathItsRouteNeeds() {
        let speakers = AudioOutputRoute(ports: ["Speaker"], channels: 2, spatialAudio: true)
        let airPods = AudioOutputRoute(ports: ["BluetoothA2DPOutput"], channels: 2, spatialAudio: true)
        let hdmi = AudioOutputRoute(ports: ["HDMIOutput"], channels: 8, spatialAudio: false)
        let wired = AudioOutputRoute(ports: ["Headphones"], channels: 2, spatialAudio: false)
        func path(_ channels: Int, _ route: AudioOutputRoute, mac: Bool = false) -> AudioRendererPath {
            AudioRendererPath.choose(channels: channels, route: route, isMac: mac)
        }
        #expect(path(2, speakers) == .engine)
        #expect(path(8, speakers) == .spatialMixer)
        #expect(path(6, speakers) == .spatialMixer)
        #expect(path(8, airPods) == .system)
        #expect(path(8, hdmi) == .engine)
        #expect(path(8, AudioOutputRoute(ports: ["HDMIOutput"], channels: 6, spatialAudio: false)) == .engine)
        #expect(path(8, wired) == .engine)
        #expect(path(8, speakers, mac: true) == .system)
        #expect(path(2, airPods, mac: true) == .engine)
        #expect(AudioRendererPath.choose(channels: 8, route: airPods, isMac: false, systemRendererAvailable: false) == .engine)
    }

    /// The renderer gets interleaved float with the host's WAVE layout, so the system knows which speaker each channel is.
    @Test(arguments: [(6, kAudioChannelLayoutTag_WAVE_5_1_A), (8, kAudioChannelLayoutTag_WAVE_7_1)])
    func theFormatNamesTheStreamsSpeakers(channels: Int, tag: AudioChannelLayoutTag) throws {
        let description = try #require(SystemAudioRenderer.formatDescription(sampleRate: 48000, channels: channels))
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        #expect(Int(format.channelCount) == channels)
        #expect(format.isInterleaved)
        #expect(format.commonFormat == .pcmFormatFloat32)
        #expect(format.channelLayout?.layoutTag == tag)
        #expect(SystemAudioRenderer.formatDescription(sampleRate: 48000, channels: 3) == nil)
    }

    /// A decoded block becomes one sample buffer with its frames, its place on the clock and the samples themselves.
    @Test func aBlockBecomesASampleBufferAtItsTime() throws {
        let description = try #require(SystemAudioRenderer.formatDescription(sampleRate: 48000, channels: 6))
        let samples = (0..<(240 * 6)).map { Float($0) / 10000 }
        let buffer = try #require(samples.withUnsafeBufferPointer {
            SystemAudioRenderer.sampleBuffer($0, frames: 240, at: 4800, sampleRate: 48000, format: description)
        })
        #expect(buffer.numSamples == 240)
        #expect(buffer.presentationTimeStamp == CMTime(value: 4800, timescale: 48000))
        #expect(CMSampleBufferDataIsReady(buffer))
        var copy = [Float](repeating: 0, count: samples.count)
        let block = try #require(buffer.dataBuffer)
        copy.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        #expect(copy == samples)
    }

    /// The lead is the route's output latency plus a 40 ms margin; the clock does not run before sound, and the first block
    /// (however late it comes) starts it one lead ahead, with the next blocks following it.
    @Test func theFirstBlockStartsTheClockOneLeadAhead() {
        var timeline = AudioTimeline(sampleRate: 48000, latencyMilliseconds: 200)
        #expect(timeline.lead == 11520)
        #expect(timeline.guardFrames == 9600)
        #expect(!timeline.started)
        // The first packet came 35 s after start: nothing ran meanwhile, so it still gets the whole lead
        #expect(timeline.place(frames: 240, now: 0) == .play(at: 11520, lead: 11520))
        #expect(timeline.started)
        #expect(timeline.place(frames: 240, now: 240) == .play(at: 11760, lead: 11520))
        #expect(timeline.underruns == 0)
    }

    /// A block that would reach the renderer inside the output latency is an underrun and moves a whole lead ahead; a
    /// burst beyond the lead plus 60 ms is dropped (no lasting delay).
    @Test func lateBlocksMoveAheadAndBurstsAreDropped() {
        var timeline = AudioTimeline(sampleRate: 48000, latencyMilliseconds: 10)
        // Lead 50 ms (2400 frames), guard 10 ms (480 frames)
        _ = timeline.place(frames: 480, now: 0)
        // Within the margin: still plays where it follows
        #expect(timeline.place(frames: 480, now: 2000) == .play(at: 2880, lead: 880))
        // Inside the output latency: an underrun, one lead from the clock
        #expect(timeline.place(frames: 480, now: 3000) == .play(at: 5400, lead: 2400))
        #expect(timeline.underruns == 1)
        // A burst: up to 2400 + 2880 (60 ms) ahead is kept
        for _ in 0..<6 { _ = timeline.place(frames: 480, now: 3000) }
        #expect(timeline.place(frames: 480, now: 3000) == .drop)
        #expect(timeline.staleFrames == 480)
        #expect(timeline.lead == 2400)
    }

    /// More than two underruns within a second raise the lead by 20 ms, up to 400 ms; underruns spread out do not.
    @Test func repeatedUnderrunsRaiseTheLead() {
        var timeline = AudioTimeline(sampleRate: 48000, latencyMilliseconds: 350)
        // Lead 390 ms (18720 frames); every block below comes after the clock passed the queue
        _ = timeline.place(frames: 240, now: 0)
        for now in [100_000, 200_000, 300_000] as [Int64] { _ = timeline.place(frames: 240, now: now) }
        #expect(timeline.underruns == 3)
        #expect(timeline.lead == 18720)
        _ = timeline.place(frames: 240, now: 400_000)
        _ = timeline.place(frames: 240, now: 410_000)
        #expect(timeline.place(frames: 240, now: 420_000) == .play(at: 420_000 + 19200, lead: 19200))
        #expect(timeline.raises == 1)
        for now in [500_000, 510_000, 520_000] as [Int64] { _ = timeline.place(frames: 240, now: now) }
        #expect(timeline.raises == 1)
        #expect(timeline.lead == 19200)
    }

    @Test func theLayoutNamesItsChannels() {
        #expect(AudioPlaybackState(channels: 8, path: .system, spatial: true, delayMilliseconds: nil).layoutName == "7.1")
        #expect(AudioPlaybackState(channels: 6, path: .system, spatial: false, delayMilliseconds: nil).layoutName == "5.1")
        #expect(AudioPlaybackState(channels: 2, path: .engine, spatial: false, delayMilliseconds: nil).layoutName == "2.0")
    }
}

/// Surround's Auto choice (Android `SurroundAuto.decide`) and what an output route gives it.
@Suite struct SurroundAutoTests {
    @Test func theRouteOrItsSpatialAudioDecidesTheChannels() {
        #expect(SurroundAuto.decide(routeChannels: 8, spatializes71: false, spatializes51: false) == SurroundAuto(channels: 8, spatial: false))
        #expect(SurroundAuto.decide(routeChannels: 6, spatializes71: false, spatializes51: false) == SurroundAuto(channels: 6, spatial: false))
        #expect(SurroundAuto.decide(routeChannels: 2, spatializes71: true, spatializes51: true) == SurroundAuto(channels: 8, spatial: true))
        #expect(SurroundAuto.decide(routeChannels: 2, spatializes71: false, spatializes51: true) == SurroundAuto(channels: 6, spatial: true))
        #expect(SurroundAuto.decide(routeChannels: 2, spatializes71: false, spatializes51: false) == SurroundAuto(channels: 2, spatial: false))
        // An eight-channel output that also spatializes only 5.1 plays 7.1 as it is
        #expect(SurroundAuto.decide(routeChannels: 8, spatializes71: false, spatializes51: true) == SurroundAuto(channels: 8, spatial: false))
        // Unknown channels (0) are stereo
        #expect(SurroundAuto.decide(routeChannels: 0, spatializes71: false, spatializes51: false).channels == 2)
    }

    /// AirPods (two channels, spatial audio on) give 7.1 spatial audio where the system renderer exists; the Mac's engine
    /// mixes down, so there they give stereo.
    @Test func spatialHeadphonesGive71WhereTheSystemRendererPlaysIt() {
        let airPods = AudioOutputRoute(ports: ["BluetoothA2DPOutput"], channels: 2, spatialAudio: true)
        #expect(airPods.surroundAuto(systemRendererAvailable: true) == SurroundAuto(channels: 8, spatial: true))
        #expect(airPods.surroundAuto(systemRendererAvailable: false) == SurroundAuto(channels: 2, spatial: false))
        let headphones = AudioOutputRoute(ports: ["Headphones"], channels: 2, spatialAudio: false)
        #expect(headphones.surroundAuto(systemRendererAvailable: true) == SurroundAuto(channels: 2, spatial: false))
        let hdmi = AudioOutputRoute(ports: ["HDMIOutput"], channels: 8, spatialAudio: false)
        #expect(hdmi.surroundAuto(systemRendererAvailable: true) == SurroundAuto(channels: 8, spatial: false))
    }
}
