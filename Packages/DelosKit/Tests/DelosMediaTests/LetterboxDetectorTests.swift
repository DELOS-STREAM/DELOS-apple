import Metal
import Testing
@testable import DelosMedia

/// Ambient mode's Remove letterboxing (DELOS-android #289): which bars count, how long they must hold, and how the cut moves.
@Suite struct LetterboxDetectorTests {
    /// A profile of `length` rows: `bar` rows at each end at `black` (compression noise), the rest a bright, varied picture.
    private func letterboxed(_ length: Int = 1080, bar: Int, black: Float = 0.03) -> [Float] {
        (0..<length).map { $0 < bar || $0 >= length - bar ? black : 0.35 + 0.5 * Float($0 % 7) / 7 }
    }

    private let picture = (0..<1920).map { 0.35 + 0.5 * Float($0 % 5) / 5 }

    /// `detector` after `count` samples of `rows` (and a plain picture's columns).
    private func feed(_ detector: inout LetterboxDetector, rows: [Float], columns: [Float]? = nil, count: Int) {
        for _ in 0..<count { _ = detector.sample(rows: rows, columns: columns ?? picture) }
    }

    @Test func steadyBarsAreCutAfterASecond() {
        var detector = LetterboxDetector()
        let rows = letterboxed(bar: 60)
        feed(&detector, rows: rows, count: LetterboxDetector.settleSamples - 1)
        #expect(detector.inset == .none, "not before the run is long enough")
        let changed = detector.sample(rows: rows, columns: picture)
        #expect(changed)
        #expect(abs(detector.inset.vertical - 60.0 / 1080) < 1e-9)
        #expect(detector.inset.horizontal == 0)
    }

    @Test func aPillarboxIsCutLeftAndRight() {
        var detector = LetterboxDetector()
        // A 4:3 picture in a 16:9 frame: 240 black columns on each side
        let columns = (0..<1920).map { $0 < 240 || $0 >= 1680 ? Float(0.02) : 0.3 + 0.6 * Float($0 % 3) / 3 }
        feed(&detector, rows: letterboxed(bar: 0), columns: columns, count: LetterboxDetector.settleSamples)
        #expect(abs(detector.inset.horizontal - 0.125) < 1e-9)
        #expect(detector.inset.vertical == 0)
    }

    @Test func aDarkSceneIsNoLetterbox() {
        // Symmetric dark edges that brighten slowly (a night sky above, dark ground below): no clear edge after the dark rows
        let soft = (0..<1080).map { row -> Float in
            let fromEdge = Float(min(row, 1079 - row))
            return min(0.6, fromEdge / 400)
        }
        #expect(LetterboxDetector.measure(soft) == nil)
        // Dark at the top only: the bars must be alike
        let sky = (0..<1080).map { $0 < 120 ? Float(0.03) : 0.5 }
        #expect(LetterboxDetector.measure(sky) == nil)
        var detector = LetterboxDetector()
        feed(&detector, rows: soft, count: 30)
        feed(&detector, rows: sky, count: 30)
        #expect(detector.inset == .none)
    }

    @Test func aBlackFrameOrThickBarsTellNothing() {
        #expect(LetterboxDetector.measure([Float](repeating: 0.01, count: 1080)) == nil)
        // A thin picture band in the middle: bars over 30 % are a loading screen, not a letterbox
        #expect(LetterboxDetector.measure(letterboxed(bar: 400)) == nil)
        // An encoder's few dark rows are no bars
        #expect(LetterboxDetector.measure(letterboxed(bar: 4)) == 0)
    }

    @Test func aFadeToBlackKeepsTheCutAndBreaksNoRun() {
        var detector = LetterboxDetector()
        let rows = letterboxed(bar: 60)
        let black = [Float](repeating: 0.0, count: 1080)
        // Black frames between the samples of a run neither count nor end it
        for _ in 0..<LetterboxDetector.settleSamples {
            _ = detector.sample(rows: rows, columns: picture)
            _ = detector.sample(rows: black, columns: black)
        }
        let cut = detector.inset
        #expect(cut.vertical > 0)
        // A fade through black and back: the cut stays
        feed(&detector, rows: black, columns: black, count: 40)
        #expect(detector.inset == cut)
        feed(&detector, rows: rows, count: 5)
        #expect(detector.inset == cut)
    }

    @Test func hysteresisKeepsTheCutThroughNoiseAndGivesWayToThePicture() {
        var detector = LetterboxDetector()
        feed(&detector, rows: letterboxed(bar: 60), count: LetterboxDetector.settleSamples)
        let cut = detector.inset
        // Noise in the bars brighter than black but darker than picture: still bars
        feed(&detector, rows: letterboxed(bar: 60, black: 0.1), count: 20)
        #expect(detector.inset == cut)
        // The game comes back full screen: the cut gives way after a few samples
        let full = letterboxed(bar: 0)
        feed(&detector, rows: full, count: LetterboxDetector.releaseSamples - 1)
        #expect(detector.inset == cut)
        let released = detector.sample(rows: full, columns: picture)
        #expect(released)
        #expect(detector.inset == .none)
    }

    @Test func widerBarsNeedTheFullRunAgain() {
        var detector = LetterboxDetector()
        feed(&detector, rows: letterboxed(bar: 60), count: LetterboxDetector.settleSamples)
        let wider = letterboxed(bar: 140)
        feed(&detector, rows: wider, count: LetterboxDetector.settleSamples - 1)
        #expect(abs(detector.inset.vertical - 60.0 / 1080) < 1e-9)
        feed(&detector, rows: wider, count: 1)
        #expect(abs(detector.inset.vertical - 140.0 / 1080) < 1e-9)
    }

    @Test func theTrimEasesBothWaysAndJumpsWithReducedMotion() {
        var trim = LetterboxTrim()
        let cut = LetterboxInset(vertical: 0.1, horizontal: 0)
        trim.move(to: cut, at: 10, reducedMotion: false)
        #expect(trim.shown(at: 10) == .none)
        let half = trim.shown(at: 10 + LetterboxTrim.duration / 2).vertical
        #expect(half > 0.05 && half < 0.1, "CSS ease is past half way at half time: \(half)")
        #expect(trim.moving(at: 10 + LetterboxTrim.duration / 2))
        #expect(trim.shown(at: 10 + LetterboxTrim.duration) == cut)
        #expect(!trim.moving(at: 10 + LetterboxTrim.duration))
        // Back to the whole picture from half way: no jump
        trim.move(to: .none, at: 20, reducedMotion: false)
        trim.move(to: cut, at: 20.2, reducedMotion: false)
        let turned = trim.shown(at: 20.2).vertical
        trim.move(to: .none, at: 20.2, reducedMotion: false)
        #expect(abs(trim.shown(at: 20.2).vertical - turned) < 1e-9)
        var reduced = LetterboxTrim()
        reduced.move(to: cut, at: 5, reducedMotion: true)
        #expect(reduced.shown(at: 5) == cut && !reduced.moving(at: 5))
    }

    @Test func theTrimmedPictureKeepsItsPlaceAndSize() {
        let viewport = MTLViewport(originX: 0, originY: 96, width: 1920, height: 1080, znear: 0, zfar: 1)
        let (whole, all) = MetalAmbient.trimmed(viewport, inset: .none)
        #expect(whole.originY == 96 && whole.height == 1080 && all == MetalPipelineCache.wholePicture)
        let (trimmed, shown) = MetalAmbient.trimmed(viewport, inset: LetterboxInset(vertical: 60.0 / 1080, horizontal: 0))
        #expect(trimmed.originX == 0 && trimmed.width == 1920)
        #expect(trimmed.originY == 156 && trimmed.height == 960)
        #expect(abs(shown.y - Float(60.0 / 1080)) < 1e-6 && abs(shown.w - Float(960.0 / 1080)) < 1e-6)
        // The fill around it: the bars across the screen above and below
        let bars = AmbientBars(viewport: trimmed, target: (1920, 1272))
        #expect(bars?.topAndBottom == true)
        #expect(bars?.rectangles(viewport: trimmed, target: (1920, 1272)).map(\.height) == [156, 156])
    }

    @Test func aPillarboxInsideTopAndBottomBarsIsFilledOnAllSides() {
        let viewport = MTLViewport(originX: 0, originY: 96, width: 1920, height: 1080, znear: 0, zfar: 1)
        let (trimmed, _) = MetalAmbient.trimmed(viewport, inset: LetterboxInset(vertical: 0, horizontal: 0.125))
        let bars = AmbientBars(viewport: trimmed, target: (1920, 1272))
        let rects = bars?.rectangles(viewport: trimmed, target: (1920, 1272)) ?? []
        #expect(rects.map(\.width) == [1920, 1920, 240, 240])
        #expect(rects.map(\.height) == [96, 96, 1080, 1080])
        // Glow lights the pair with the larger area: the side bars
        #expect(bars?.topAndBottom == false)
    }
}
