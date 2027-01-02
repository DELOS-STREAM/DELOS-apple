import AVFAudio
import Synchronization
import Testing
@testable import DelosCore
@testable import DelosMedia

@Suite struct AudioRingTests {
    @Test func readsInOrderAndPadsWithSilence() {
        let ring = AudioRing(channels: 2, capacityFrames: 8, maxFrames: 8)
        [1, 2, 3, 4].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        var out = [Float](repeating: 9, count: 6)
        let real = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        #expect(real == 4)
        #expect(out == [1, 2, 3, 4, 0, 0])
        #expect(ring.queuedFrames == 0)
    }

    @Test func aBurstPastTheLimitDropsTheOldestSamples() {
        // At most 2 frames of 2 channels: writing 4 frames keeps the newest 2
        let ring = AudioRing(channels: 2, capacityFrames: 8, maxFrames: 2)
        (1...8).map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(ring.queuedFrames == 2)
        var out = [Float](repeating: 0, count: 4)
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        #expect(out == [5, 6, 7, 8])
    }

    @Test func wrapsAroundTheEndOfTheBuffer() {
        let ring = AudioRing(channels: 1, capacityFrames: 4, maxFrames: 4)
        var out = [Float](repeating: 0, count: 3)
        [1, 2, 3].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        [4, 5, 6].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        #expect(out == [4, 5, 6])
    }

    @Test func aFullRingKeepsTheFramesThatFitWhileNothingReads() {
        let ring = AudioRing(channels: 1, capacityFrames: 4, maxFrames: 2)
        [1, 2, 3].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        [4, 5, 6].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        var out = [Float](repeating: 9, count: 4)
        let real = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        // The ring held 1…4; the reader keeps the newest two
        #expect(real == 2)
        #expect(out == [3, 4, 0, 0])
    }

    @Test func aStoppedReaderRecoversAfterOverflowAndThenUnderflow() {
        let ring = AudioRing(channels: 2, capacityFrames: 4, maxFrames: 2)
        (1...8).map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        [9, 10].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        var out = [Float](repeating: 0, count: 4)
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 4)
        #expect(out == [5, 6, 7, 8])

        [11, 12, 13, 14].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 4)
        #expect(out == [11, 12, 13, 14])
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 0)
        #expect(out == [0, 0, 0, 0])

        [15, 16].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 2)
        #expect(out == [15, 16, 0, 0])
        #expect(ring.queuedFrames == 0)
    }

    /// The audio diagnostic's counts: gaps heard once sound began, frames skipped from a late burst, frames a full ring
    /// could not take.
    @Test func countsUnderrunsAndDroppedFrames() {
        let ring = AudioRing(channels: 2, capacityFrames: 4, maxFrames: 2)
        var out = [Float](repeating: 0, count: 4)
        // Silence before the first sound is not an underrun
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        #expect(ring.health == (0, 0, 0))
        // 6 frames into room for 4: 2 do not fit; reading keeps the newest 2 of the 4, skipping 2 as stale
        (1...12).map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(ring.health == (0, 0, 2))
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 4)
        #expect(ring.health == (0, 2, 2))
        // One frame for a read of two: an underrun
        [13, 14].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 2)
        #expect(ring.health == (1, 2, 2))
    }

    /// An output that starts again after a full ring (an interruption) plays what comes from now on, all of it; its start is no gap.
    @Test func whatWaitedWhileTheOutputStoodStillIsLeftOut() {
        let ring = AudioRing(channels: 1, capacityFrames: 4, maxFrames: 4)
        var out = [Float](repeating: 9, count: 2)
        [1, 2, 3].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        [4, 5, 6, 7, 8].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(ring.dropQueued() == 4)
        #expect(ring.queuedFrames == 0 && ring.takeLowestFrames() == nil)
        let gaps = ring.health.underruns
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 0)
        #expect(out == [0, 0] && ring.health.underruns == gaps && ring.takeLowestFrames() == nil)
        [9, 10, 11, 12].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        #expect(out.withUnsafeMutableBufferPointer { ring.read(into: $0) } == 2)
        #expect(out == [9, 10] && ring.queuedFrames == 2 && ring.takeLowestFrames() == 2)
    }

    /// A callback of the stopped engine may still run while the ring is emptied for the next one: no sound comes twice or out of order.
    @Test func aCallbackThatStillRunsNeverPlaysOldSoundAgain() async {
        let ring = AudioRing(channels: 2, capacityFrames: 64, maxFrames: 64), over = Atomic(false)
        let drops = Task.detached {
            let until = ContinuousClock.now + .milliseconds(300)
            while ContinuousClock.now < until { ring.dropQueued() }
        }
        let writer = Task.detached {
            var next: Float = 1
            // Whole numbers a Float tells apart
            while !over.load(ordering: .relaxed), next < 16_000_000 {
                [next, next, next + 1, next + 1, next + 2, next + 2].withUnsafeBufferPointer { ring.write($0) }
                next += 3
            }
        }
        let reader = Task.detached { () -> (frames: Int, wrong: Int) in
            var out = [Float](repeating: 0, count: 2 * 7), last: Float = 0, frames = 0, wrong = 0
            while !over.load(ordering: .relaxed) {
                let real = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
                for frame in 0..<(real / 2) {
                    if out[2 * frame] <= last || out[2 * frame + 1] != out[2 * frame] { wrong += 1 }
                    last = out[2 * frame]
                }
                frames += real / 2
            }
            return (frames, wrong)
        }
        await drops.value
        over.store(true, ordering: .relaxed)
        await writer.value
        let result = await reader.value
        #expect(result.frames > 0 && result.wrong == 0)
    }

    /// The decoder's thread writes while the render thread reads, without a lock: every frame arrives once, in order,
    /// with its channels together.
    @Test func aWriterAndAReaderOnTwoThreadsSeeEveryFrameInOrder() async {
        let ring = AudioRing(channels: 2, capacityFrames: 64, maxFrames: 64)
        let frames = 200_000
        let writer = Task.detached {
            var block = [Float](repeating: 0, count: 2 * 5)
            var next = 1
            while next <= frames {
                let count = min(5, frames - next + 1)
                // Wait for room: nothing is dropped, so the reader must see every frame
                while ring.queuedFrames + count > ring.maxFrames { await Task.yield() }
                for i in 0..<count {
                    block[2 * i] = Float(next + i)
                    block[2 * i + 1] = Float(next + i)
                }
                block.withUnsafeBufferPointer { ring.write(UnsafeBufferPointer(rebasing: $0.prefix(count * 2))) }
                next += count
            }
        }
        let reader = Task.detached { () -> (next: Int, torn: Int) in
            var out = [Float](repeating: 0, count: 2 * 7)
            var next = 1
            var torn = 0
            let deadline = ContinuousClock.now + .seconds(20)
            while next <= frames, ContinuousClock.now < deadline {
                let real = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
                if real == 0 { await Task.yield() }
                for frame in 0..<(real / 2) {
                    if out[2 * frame] != Float(next) || out[2 * frame + 1] != Float(next) { torn += 1 }
                    next += 1
                }
            }
            return (next, torn)
        }
        await writer.value
        let result = await reader.value

        #expect(result.next == frames + 1)
        #expect(result.torn == 0)
    }
}

@Suite struct VideoOutputTests {
    @Test func theHostsFormatSelectsTheCodec() {
        #expect(VideoOutput.codec(for: .h264) == .h264)
        #expect(VideoOutput.codec(for: .hevcMain10) == .hevc)
        #expect(VideoOutput.codec(for: .av1Main10) == .av1)
        #expect(VideoOutput.codec(for: .pyroWave) == nil)
    }
}

@Suite struct AudioOutputTests {
    /// What a stall held back comes at once and is a console's to keep: only the system's own buffer is added to it.
    @Test func aSourceKeepsTheSoundItMayHold() {
        #expect(AudioOutput().keepSound(ms: 20, atMost: 140) == 145)
    }

    /// The engine accepts the stream's audio format: the first device stream crashed in setup when it did not.
    @Test(arguments: [AudioConfiguration.stereo, .surround51, .surround71])
    func setupConnectsTheEngine(audio: AudioConfiguration) {
        let channels = audio.channelCount
        let opus = OpusMultistreamConfiguration(
            // The host's layouts: stereo 1 coupled stream, 5.1 four streams (two coupled), 7.1 five (three coupled)
            sampleRate: 48000, channelCount: channels, streams: [2: 1, 6: 4, 8: 5][channels]!,
            coupledStreams: [2: 1, 6: 2, 8: 3][channels]!, samplesPerFrame: 240, mapping: (0..<channels).map(UInt8.init))
        let output = AudioOutput()
        #expect(output.setup(configuration: audio, opus: opus))
        output.cleanup()
    }

    /// The statistics ask once a second on a thread of their own, also while a stream ends.
    @Test func theReadingsMayComeWhileTheSoundGoes() {
        let opus = OpusMultistreamConfiguration(
            sampleRate: 48000, channelCount: 2, streams: 1, coupledStreams: 1, samplesPerFrame: 240, mapping: [0, 1])
        let output = AudioOutput(), over = Atomic(false), left = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            while !over.load(ordering: .relaxed) { _ = (output.playbackState, output.playbackHealth) }
            left.signal()
        }
        for _ in 0..<20 {
            #expect(output.setup(configuration: .stereo, opus: opus))
            output.cleanup()
        }
        over.store(true, ordering: .relaxed)
        left.wait()
        #expect(output.playbackState == nil)
    }

    @Test func theRenderBlockSplitsInterleavedSamplesIntoChannels() throws {
        let ring = AudioRing(channels: 2, capacityFrames: 16, maxFrames: 16)
        [1, -1, 2, -2, 3, -3].map(Float.init).withUnsafeBufferPointer { ring.write($0) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        pcm.frameLength = 4
        var silence = ObjCBool(false)
        var time = AudioTimeStamp()
        let block = AudioOutput.renderBlock(ring: ring)
        #expect(block(&silence, &time, 4, pcm.mutableAudioBufferList) == noErr)
        let left = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: 4))
        let right = Array(UnsafeBufferPointer(start: pcm.floatChannelData![1], count: 4))
        #expect(left == [1, 2, 3, 0])
        #expect(right == [-1, -2, -3, 0])
    }

    /// The engine stands still while the system renderer plays on headphones, or during an interruption, which fills the ring: it starts again
    /// with the sound of now.
    @Test(arguments: [1, 64]) func anEngineThatStartsAgainLeavesOutTheSoundFromBefore(blocks: Int) throws {
        let ring = AudioRing(channels: 2, capacityFrames: 1024, maxFrames: 512)
        func write(_ value: Float) { [Float](repeating: value, count: 2 * 128).withUnsafeBufferPointer { ring.write($0) } }
        let format = try #require(AudioOutput.format(sampleRate: 48000, channels: 2))
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 128)
        let source = AVAudioSourceNode(format: format, renderBlock: AudioOutput.renderBlock(ring: ring))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 128))
        func rendered() throws -> [Float] {
            #expect(try engine.renderOffline(128, to: buffer) == .success)
            return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: 128))
        }
        try AudioOutput.start(engine, ring: ring)
        write(0.25)
        #expect(try rendered().last == 0.25)
        for _ in 0..<blocks { write(0.5) }
        engine.stop()
        try AudioOutput.start(engine, ring: ring)
        defer { engine.stop() }
        #expect(try rendered().allSatisfy { $0 == 0 })
        write(0.75)
        #expect(try rendered().last == 0.75)
    }

    @Test func rejectedControllerRouteRendersSilenceAndDoesNotReplayQueuedSound() throws {
        let ring = AudioRing(channels: 2, capacityFrames: 16, maxFrames: 16)
        let gate = AudioOutputGate()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        pcm.frameLength = 4
        var silence = ObjCBool(false)
        var time = AudioTimeStamp()
        let block = AudioOutput.renderBlock(ring: ring, gate: gate)
        gate.setMuted(true)
        [Float](repeating: 1, count: 8).withUnsafeBufferPointer { ring.write($0) }
        #expect(block(&silence, &time, 4, pcm.mutableAudioBufferList) == noErr)
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: 4)) == [0, 0, 0, 0])
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![1], count: 4)) == [0, 0, 0, 0])
        #expect(ring.queuedFrames == 0)
        gate.setMuted(false)
        [Float(2), -2].withUnsafeBufferPointer { ring.write($0) }
        #expect(block(&silence, &time, 4, pcm.mutableAudioBufferList) == noErr)
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: 4)) == [2, 0, 0, 0])
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![1], count: 4)) == [-2, 0, 0, 0])
    }

    @Test func renderUnderflowNeverReplaysThePreviousScratchContents() throws {
        let ring = AudioRing(channels: 2, capacityFrames: 16, maxFrames: 16)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
        var silence = ObjCBool(false)
        var time = AudioTimeStamp()
        let block = AudioOutput.renderBlock(ring: ring, maxFrames: 4)
        [Float](repeating: 1, count: 8).withUnsafeBufferPointer { ring.write($0) }
        #expect(block(&silence, &time, 4, pcm.mutableAudioBufferList) == noErr)
        [Float(2), -2].withUnsafeBufferPointer { ring.write($0) }
        #expect(block(&silence, &time, 8, pcm.mutableAudioBufferList) == noErr)
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: 8)) == [2, 0, 0, 0, 0, 0, 0, 0])
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![1], count: 8)) == [-2, 0, 0, 0, 0, 0, 0, 0])
        #expect(block(&silence, &time, 4, pcm.mutableAudioBufferList) == noErr)
        #expect(Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: 4)) == [0, 0, 0, 0])
        #expect(ring.activity.callbacks == 3)
        #expect(ring.activity.written == 10)
    }

    @Test func incomingSamplesRemainVisibleWhenAStalledRenderFillsTheRing() {
        let ring = AudioRing(channels: 2, capacityFrames: 4, maxFrames: 4)
        let samples = [Float](repeating: 1, count: 8)
        samples.withUnsafeBufferPointer { ring.write($0) }
        samples.withUnsafeBufferPointer { ring.write($0) }
        #expect(ring.activity.submitted == 16)
        #expect(ring.activity.written == 8)
        #expect(ring.activity.callbacks == 0)
    }

    /// The host's 5.1 order (front left, front right, center, LFE, back left, back right) with a different constant on
    /// each channel, through the stream's format into an engine that renders offline into [output].
    private func renderSurround(into output: AVAudioFormat, speakers: [AudioChannelLabel] = []) throws -> [[Float]] {
        let values: [Float] = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
        let ring = AudioRing(channels: 6, capacityFrames: 4096, maxFrames: 4096)
        let frames = 512
        let interleaved = (0..<frames).flatMap { _ in values }
        interleaved.withUnsafeBufferPointer { ring.write($0) }
        let format = try #require(AudioOutput.format(sampleRate: 48000, channels: 6))
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: AVAudioFrameCount(frames))
        let source = AVAudioSourceNode(format: format, renderBlock: AudioOutput.renderBlock(ring: ring))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        if let named = AudioOutput.outputFormat(hardware: engine.outputNode.outputFormat(forBus: 0), speakers: speakers) {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: named)
        }
        try engine.start()
        defer { engine.stop() }
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(frames)))
        #expect(try engine.renderOffline(AVAudioFrameCount(frames), to: buffer) == .success)
        // The last sample of each channel: the mixer's ramps are over by then
        return (0..<Int(buffer.format.channelCount)).map { channel in
            Array(UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength)))
        }
    }

    /// A device with two speakers plays a surround stream mixed down (Android's audio framework does the same with a
    /// 5.1 track): the center reaches both sides, each side keeps its own front channel.
    @Test func surroundIsMixedDownOnStereo() throws {
        let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let channels = try renderSurround(into: stereo)
        let left = try #require(channels[0].last), right = try #require(channels[1].last)
        #expect(left > 0.1 && right > 0.2)
        #expect(right - left > 0.05)
    }

    /// Six channels in a discrete layout: an output that does not name its speakers (AVAudioFormat needs a layout above
    /// two channels; an output without names has a discrete one).
    private func unnamedSixChannels() throws -> AVAudioFormat {
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 6))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channelLayout: layout)
        #expect(!AudioOutput.namesSpeakers(format.channelLayout))
        #expect(AudioOutput.namesSpeakers(AudioOutput.format(sampleRate: 48000, channels: 6)?.channelLayout))
        return format
    }

    /// An output of six channels in another order (HDMI's: left, right, LFE, center, surrounds) gets every channel of
    /// the stream on the speaker of the same name.
    @Test func surroundKeepsItsChannelsOnASurroundRoute() throws {
        let hdmi = try unnamedSixChannels()
        let speakers = [
            kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_LFEScreen, kAudioChannelLabel_Center,
            kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
        ]
        let channels = try renderSurround(into: hdmi, speakers: speakers)
        let last = channels.map { $0.last ?? 0 }
        for (got, want) in zip(last, [Float(0.1), 0.2, 0.4, 0.3, 0.5, 0.6]) { #expect(abs(got - want) < 0.001) }
    }

    @Test func anOutputThatNamesItsSpeakersOrHasTwoKeepsTheEnginesConnection() throws {
        let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        #expect(AudioOutput.outputFormat(hardware: stereo, speakers: [kAudioChannelLabel_Left, kAudioChannelLabel_Right]) == nil)
        let named = try #require(AudioOutput.format(sampleRate: 48000, channels: 6))
        #expect(AudioOutput.outputFormat(hardware: named, speakers: Array(repeating: kAudioChannelLabel_Left, count: 6)) == nil)
        let unnamed = try unnamedSixChannels()
        #expect(AudioOutput.outputFormat(hardware: unnamed, speakers: []) == nil)
        #expect(AudioOutput.outputFormat(hardware: unnamed, speakers: Array(repeating: kAudioChannelLabel_Unknown, count: 6)) == nil)
    }
}

struct TotalLatencyTests {
    @Test func totalLatencyIsHalfTheRoundTripThePcAndTheClientsWay() {
        var s = StreamStatistics(width: 1, height: 1, codec: "H.264", hdr: false, incomingFPS: 60, bandwidthKiBPerSecond: 0, videoPackets: 0, fecPackets: 0)
        s.networkMilliseconds = 6
        s.hostAverageMilliseconds = 3
        // Nothing without the client's own part
        #expect(s.totalLatencyMilliseconds == nil)
        s.clientMilliseconds = 10
        #expect(s.totalLatencyMilliseconds == 16)
        // A PC that reports no processing time adds nothing for it
        s.hostAverageMilliseconds = nil
        #expect(s.totalLatencyMilliseconds == 13)
    }

    /// The client's part is the window's average per picture handed to the display (``ClientTime``), the difference of two
    /// cumulative readings, so any number of readers can take the renderer's counters.
    @Test func theClientsPartIsTheWindowsAveragePerPicture() throws {
        let video = VideoStatistics()
        video.configure(width: 1920, height: 1080, codec: "HEVC", now: 0)
        var counters = VideoPresentationCounters(totalFrames: 1, droppedFrames: 0, accumulatedDelaySeconds: 0)
        var client = ClientTime()
        client.record(complete: 1.000, handedOver: 1.004)
        counters.client = client
        // The first reading is the baseline
        let first = try #require(video.sample(renderer: counters, roundTrip: nil, now: 1_000_000_000))
        #expect(first.clientMilliseconds == nil && first.totalLatencyMilliseconds == nil)
        client.record(complete: 2.000, handedOver: 2.010)
        client.record(complete: 2.100, handedOver: 2.106)
        counters.client = client
        counters.totalFrames = 3
        let s = try #require(video.sample(renderer: counters, roundTrip: (.milliseconds(6), .zero), now: 2_000_000_000))
        #expect(abs(try #require(s.clientMilliseconds) - 8) < 1e-9)
        // Half the 6 ms round trip; the PC reports no processing time here
        #expect(abs(try #require(s.totalLatencyMilliseconds) - 11) < 1e-9)
    }
}
