import Testing
@testable import DelosData

/// Android `TrailerQualityTest.kt`, 1:1.
struct TrailerQualityTests {
    private struct Variant {
        let name: String
        let width: Int64
        let height: Int64
        let bitrate: Int64
        init(_ name: String, _ width: Int64, _ height: Int64, _ bitrate: Int64) {
            self.name = name; self.width = width; self.height = height; self.bitrate = bitrate
        }
    }

    private func ladder(_ variants: Variant...) -> [String] {
        TrailerQuality.ladder(variants, pixels: { $0.width * $0.height }, bitrate: \.bitrate).map(\.name)
    }

    private func steamTrailer() -> TrailerQuality {
        let quality = TrailerQuality()
        quality.rungs = 4
        return quality
    }

    @Test func theBestVariantLeadsWhateverOrderThePlaylistListsThemIn() {
        // Steam's ladder (2026-12-04 master playlists), listed out of order
        let order = ladder(
            Variant("480p", 854, 480, 1_400_000),
            Variant("1080p", 1920, 1080, 5_800_000),
            Variant("360p", 640, 360, 1_000_000),
            Variant("720p", 1280, 720, 2_600_000)
        )
        #expect(order == ["1080p", "720p", "480p", "360p"])
    }

    @Test func ofTwoVariantsOfOneSizeTheOneWithMoreBitsPerSecondIsBetter() {
        #expect(ladder(Variant("lean", 1920, 1080, 3_000_000), Variant("rich", 1920, 1080, 6_000_000)) == ["rich", "lean"])
    }

    @Test func theTrailerStartsAtTheBestVariantAndTheFirstBufferingIsNoStall() {
        let quality = steamTrailer()
        #expect(quality.rung == 0)
        #expect(!quality.buffering())
        #expect(!quality.playing(aheadMs: 2_500))
        #expect(quality.rung == 0)
    }

    @Test func runningDryWhilePlayingStepsDownExactlyOneVariant() {
        let quality = steamTrailer()
        quality.playing()
        #expect(quality.buffering())
        #expect(quality.rung == 1)
        // Still waiting, and the switch's own buffering: no further step until it played again
        #expect(!quality.buffering())
        #expect(!quality.buffering())
        #expect(quality.rung == 1)
    }

    @Test func eachFurtherStallStepsDownOneMoreAndTheLowestVariantStays() {
        let quality = steamTrailer()
        for _ in 0..<5 {
            quality.playing()
            quality.buffering()
        }
        #expect(quality.rung == 3)
        quality.playing()
        #expect(!quality.buffering())
        #expect(quality.rung == 3)
    }

    @Test func theBufferingOfASeekIsNoStall() {
        let quality = steamTrailer()
        quality.playing()
        quality.restart()
        #expect(!quality.buffering())
        #expect(quality.rung == 0)
    }

    @Test func thePartAheadDrainingBelowTheResumeThresholdStepsDownOnceItWasFull() {
        let quality = steamTrailer()
        #expect(!quality.playing(aheadMs: 3_000))
        #expect(!quality.playing(aheadMs: TrailerQuality.resumeAheadMs))
        #expect(quality.playing(aheadMs: 4_000))
        #expect(quality.rung == 1)
        // The new variant starts with little ahead: no step until it filled up and drained again
        #expect(!quality.playing(aheadMs: 1_000))
        #expect(quality.rung == 1)
    }

    @Test func theEndOfTheTrailerDrainingThePartAheadIsNoStall() {
        let quality = steamTrailer()
        quality.playing()
        #expect(!quality.playing(aheadMs: 1_000, loadedToEnd: true))
        #expect(quality.rung == 0)
    }

    @Test func aTrailerWithOneVariantNeverSteps() {
        let quality = TrailerQuality()
        quality.playing()
        #expect(!quality.buffering())
        #expect(quality.rung == 0)
    }
}

private extension TrailerQuality {
    @discardableResult
    func playing(aheadMs: Int64 = 20_000, loadedToEnd: Bool = false) -> Bool {
        update(playing: true, buffering: false, aheadMs: aheadMs, loadedToEnd: loadedToEnd)
    }

    @discardableResult
    func buffering() -> Bool { update(playing: false, buffering: true, aheadMs: 0, loadedToEnd: false) }
}
