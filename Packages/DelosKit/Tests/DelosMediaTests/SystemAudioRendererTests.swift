import AVFAudio
import CoreMedia
import Testing
@testable import DelosMedia

/// The system renderer for surround streams (``SystemAudioRenderer``) and the choices around it.
@Suite struct SystemAudioRendererTests {
    /// Only a surround stream on a platform that can announce multichannel content leaves the engine; stereo (every
    /// PlayStation stream) and the Mac keep it.
    @Test func onlySurroundOnIOSAndTvOSGoesToTheSystemRenderer() {
        #expect(AudioRendererPath.choose(channels: 8, systemRendererAvailable: true) == .system)
        #expect(AudioRendererPath.choose(channels: 6, systemRendererAvailable: true) == .system)
        #expect(AudioRendererPath.choose(channels: 2, systemRendererAvailable: true) == .engine)
        #expect(AudioRendererPath.choose(channels: 8, systemRendererAvailable: false) == .engine)
        #if os(macOS)
        #expect(!AudioRendererPath.systemRendererAvailable)
        #endif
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

    /// Before the clock runs, blocks queue back to back up to the limit; past it they are dropped as a full ring drops them.
    @Test func beforeTheClockRunsTheQueueIsBounded() {
        var timeline = AudioTimeline(sampleRate: 48000, excessMilliseconds: 60, preStartMilliseconds: 20)
        #expect(timeline.place(frames: 480, now: 0) == .play(at: 0, lead: 0))
        #expect(timeline.place(frames: 480, now: 0) == .play(at: 480, lead: 480))
        // 960 + 480 frames is past 20 ms (960 frames)
        #expect(timeline.place(frames: 480, now: 0) == .drop)
        #expect(timeline.overflowFrames == 480)
    }

    /// Once the clock runs, the lead it started with is the margin; a burst beyond it plus 60 ms is dropped (no lasting
    /// delay), and a block the clock already passed (an underrun) moves to the clock plus the starting lead.
    @Test func burstsAreDroppedAndLateBlocksMoveAhead() {
        var timeline = AudioTimeline(sampleRate: 48000)
        for _ in 0..<4 { _ = timeline.place(frames: 480, now: 0) }
        // The clock runs: 1920 frames queued, 480 played; the lead is 1440 frames (30 ms)
        #expect(timeline.place(frames: 480, now: 480) == .play(at: 1920, lead: 1440))
        #expect(timeline.startLead == 1440)
        // A burst: 1440 + 2880 (60 ms) is the most kept ahead
        #expect(timeline.place(frames: 480, now: 480) == .play(at: 2400, lead: 1920))
        for _ in 0..<5 { _ = timeline.place(frames: 480, now: 480) }
        #expect(timeline.place(frames: 480, now: 480) == .drop)
        #expect(timeline.staleFrames == 480)
        // The network stalls: the clock passes the queue; the next block plays the starting lead after the clock
        #expect(timeline.place(frames: 480, now: 20000) == .play(at: 21440, lead: 1440))
        #expect(timeline.underruns == 1)
    }

    /// A renderer that starts on almost nothing still keeps a 10 ms margin.
    @Test func theStartingLeadHasAFloor() {
        var timeline = AudioTimeline(sampleRate: 48000)
        _ = timeline.place(frames: 240, now: 0)
        _ = timeline.place(frames: 240, now: 240)
        #expect(timeline.startLead == 480)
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
