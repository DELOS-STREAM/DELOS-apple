import Testing
@testable import DelosMedia

/// DELOS Pearl's bit-rate input (``PearlQuality``): measured bits per pixel over the last frames, the configured rate
/// before. Ported from Android's PearlQualityTest.
@Suite struct PearlQualityTests {
    static let w = 1920, h = 1080
    /// The bytes of a 1080p frame at `bpp` bits per pixel.
    static func bytes(_ bpp: Double) -> Int { Int((bpp * Double(w * h) / 8).rounded()) }

    @Test func theConfiguredRateStandsInBeforeTheFirstFrame() {
        // 20 Mbps at 1080p60 is 0.161 bits per pixel
        #expect(abs(PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc).qn
            - NacreNet.qn(20_000_000 / (60 * Float(Self.w * Self.h)))) <= 1e-6)
        // A PC stream at 150 Mbps runs as at the cap
        #expect(PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 150_000, fps: 60, codec: .hevc).qn == NacreNet.qn(NacreNet.qMaxBpp))
    }

    @Test func theFirstFrameReplacesTheConfiguredRate() {
        // The host sends less than configured (CBR without filler): the net follows what arrives
        let quality = PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc)
        quality.add(frameNumber: 1, bytes: Self.bytes(0.1))
        #expect(abs(quality.qn - NacreNet.qn(0.1)) <= 1e-4)
    }

    @Test func theBitsAreAveragedOverTheLastThirtyFrames() {
        let quality = PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc)
        var frame = 1
        func add(_ count: Int, _ bpp: Double) {
            for _ in 0..<count {
                quality.add(frameNumber: frame, bytes: Self.bytes(bpp))
                frame += 1
            }
        }
        add(PearlQuality.frames, 0.08)
        #expect(abs(quality.qn - NacreNet.qn(0.08)) <= 1e-4)
        // Half of the window at twice the rate: the mean of the two
        add(PearlQuality.frames / 2, 0.16)
        #expect(abs(quality.qn - NacreNet.qn(0.12)) <= 1e-4)
        // The older frames have left the window
        add(PearlQuality.frames / 2, 0.16)
        #expect(abs(quality.qn - NacreNet.qn(0.16)) <= 1e-4)
    }

    @Test func theUnitsOfOneFrameCountAsThatFrame() {
        // An IDR frame arrives as its parameter sets and its picture: one frame of their total size, not three frames
        let quality = PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc)
        quality.add(frameNumber: 1, bytes: 30)
        quality.add(frameNumber: 1, bytes: 20)
        quality.add(frameNumber: 1, bytes: Self.bytes(0.2) - 50)
        #expect(abs(quality.qn - NacreNet.qn(0.2)) <= 1e-4)
        quality.add(frameNumber: 2, bytes: Self.bytes(0.1))
        #expect(abs(quality.qn - NacreNet.qn(0.15)) <= 1e-4)
    }

    @Test func theBitRateIsKeptWithinTheNetsBounds() {
        let starved = PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc)
        for frame in 1...PearlQuality.frames { starved.add(frameNumber: frame, bytes: 100) }
        #expect(starved.qn == NacreNet.qn(NacreNet.qMinBpp))
        let clean = PearlQuality(width: Self.w, height: Self.h, bitrateKbps: 20_000, fps: 60, codec: .hevc)
        for frame in 1...PearlQuality.frames { clean.add(frameNumber: frame, bytes: Self.bytes(2)) }
        #expect(clean.qn == NacreNet.qn(NacreNet.qMaxBpp))
    }
}
