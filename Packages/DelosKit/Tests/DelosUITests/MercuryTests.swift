#if os(macOS)
import AppKit
import Metal
import QuartzCore
#endif
import DelosMercury
@testable import DelosUI
import simd
import Testing

/// The liquid focus border (``Mercury``): its outline, its drops' reach, its light, and that nothing of it ever jumps (Android `MercuryTest.kt`).
@MainActor
struct MercuryTests {
    struct Border: CustomStringConvertible, Sendable {
        let description: String
        let width: Float, height: Float, corner: Float, band: Float, drops: Float
    }

    nonisolated static let borders = [
        Border(description: "circle", width: 220, height: 220, corner: 110, band: 5, drops: 1),
        Border(description: "cover", width: 310, height: 460, corner: 32, band: 5, drops: 0.95),
        Border(description: "pill", width: 300, height: 84, corner: 42, band: 4, drops: 0.93),
        Border(description: "row", width: 1500, height: 96, corner: 25, band: 3, drops: Float(Mercury.row)),
        Border(description: "widest row", width: 1880, height: 260, corner: 25, band: 3, drops: Float(Mercury.row)),
        Border(description: "key", width: 66, height: 60, corner: 8, band: 4, drops: 0.5),
        Border(description: "menu row", width: 420, height: 61, corner: 27, band: 3, drops: 0.5),
        Border(description: "almost nothing", width: 3, height: 2, corner: 40, band: 4, drops: 1),
    ]

    nonisolated static let colors = MercuryColors(accent: SIMD4(0xF0, 0xB4, 0x29, 255), light: SIMD4(255, 255, 255, 255), dark: SIMD4(0, 0, 0, 255))

    private func show(_ shape: inout MercuryShape, _ b: Border, _ motion: inout MercuryMotion, unit: Float = 1) {
        shape.outline(width: b.width, height: b.height, corner: b.corner)
        motion.place(shape.length)
        shape.build(motion, band: b.band, drops: b.drops, unit: unit, origin: .zero, colors: Self.colors)
    }

    private func arrived(_ hit: Float) -> MercuryMotion {
        var motion = MercuryMotion()
        motion.arrive(hit)
        return motion
    }

    @Test(arguments: borders) func theOutlineIsClosedAndEvenRoundItsCorners(_ b: Border) {
        var shape = MercuryShape()
        shape.outline(width: b.width, height: b.height, corner: b.corner)
        let r = min(max(b.corner, 1), max(1, min(b.width, b.height) / 2))
        let step = shape.length / Float(shape.points)
        for i in 0..<shape.points {
            let j = (i + 1) % shape.points
            #expect(simd_distance(shape.point(i), shape.point(j)) <= step * 1.01 + 0.01)
            #expect(abs(simd_length(shape.normal(i)) - 1) < 0.001)
            #expect(simd_distance(shape.normal(i), shape.normal(j)) <= step / r * 1.01 + 0.001)
        }
    }

    @Test func aRoundOutlineIsACircle() {
        var circle = MercuryShape()
        circle.outline(width: 200, height: 200, corner: 100)
        #expect(abs(circle.length - 200 * .pi) < 0.01)
        for i in 0..<circle.points { #expect(abs(simd_distance(circle.point(i), SIMD2(100, 100)) - 100) < 0.01) }
    }

    @Test(arguments: borders) func noDropReachesFartherThanItsShareOfAWholeOne(_ b: Border) {
        var motion = arrived(0.12)
        var shape = MercuryShape()
        shape.outline(width: b.width, height: b.height, corner: b.corner)
        var highest: Float = 0
        for frame in 0..<60 * 40 {
            motion.advance(1 / 60, length: shape.length)
            if frame % 7 == 0 {
                show(&shape, b, &motion)
                for i in 0..<shape.points { highest = max(highest, shape.rise(i)) }
            }
        }
        let past = Double(highest + Mercury.film * b.band - b.band / 2)
        #expect(past <= Mercury.past(band: Double(b.band), drops: Double(b.drops)) + 0.001)
        // and they are there: a border of a film alone would be no waves
        #expect(highest >= 0.6 * Mercury.drop * b.drops * Mercury.scale(shape.length))
    }

    @Test(arguments: borders) func theLightStaysOnTheMetalAndOutsideItIsOnlyTheAccentsGlow(_ b: Border) {
        var motion = arrived(0)
        var shape = MercuryShape()
        shape.outline(width: b.width, height: b.height, corner: b.corner)
        for _ in 0..<200 { motion.advance(1 / 60, length: shape.length) }
        show(&shape, b, &motion, unit: 2)
        var lit = 0
        for v in 0..<shape.vertexCount {
            let p = (v / MercuryShape.across) % shape.points
            let vertex = shape.vertices[v]
            let off = simd_dot(SIMD2(vertex.x, vertex.y) / 2 - shape.point(p), shape.normal(p))
            let metal = off >= -b.band / 2 && off <= b.band * Mercury.film + shape.rise(p)
            #expect(metal == (vertex.color.w == 255), "metal at \(off) is solid, all else is not")
            var solid = vertex.color
            solid.w = 255
            if !metal { #expect(solid == Self.colors.accent, "only the accent glows at \(off)") } else if solid != Self.colors.accent { lit += 1 }
        }
        if b.width > 60 { #expect(lit > 0, "nothing shines") }
    }

    @Test func aBorderThatMovesAndChangesItsSizeNeverJumps() {
        // A pill's border glides to a wide row and on to a circle, as in one host, with every number of drops between
        var motion = arrived(0.3)
        var length: Float = 560
        for _ in 0..<300 { motion.advance(1 / 60, length: length) }
        motion.place(length)
        func drops() -> [SIMD2<Float>] { (0..<motion.drops).map { SIMD2(motion.at[$0] / length, motion.height[$0]) } }
        var before = drops()
        var counts: Set = [before.count]
        for frame in 0..<300 {
            length = frame < 30 ? 560 + 3000 * Float(frame) / 30 : frame < 150 ? 3560 : frame < 180 ? 3560 - 3280 * Float(frame - 150) / 30 : 280
            motion.advance(1 / 60, length: length)
            motion.place(length)
            let now = drops()
            counts.insert(now.count)
            // Each drop was there a frame ago, about as high and close by on the outline; one that comes or goes does it from and to nothing
            func missing(_ of: [SIMD2<Float>], _ among: [SIMD2<Float>]) -> [SIMD2<Float>] {
                of.filter { drop in
                    drop.y > 1 && !among.contains { other in
                        let way = abs(other.x - drop.x)
                        return abs(other.y - drop.y) < 1 && min(way, 1 - way) < 0.1
                    }
                }
            }
            #expect(missing(now, before).isEmpty, "frame \(frame): from nowhere")
            #expect(missing(before, now).isEmpty, "frame \(frame): gone at once")
            before = now
        }
        #expect(counts.min() == Mercury.leastDrops && counts.max()! >= 10)
    }

    /// How far the drops ran in each of [frames] on an outline [length] long, px; [each] is called before a frame.
    private func run(_ motion: inout MercuryMotion, _ frames: Int, _ length: Float, _ each: (Int, inout MercuryMotion) -> Void = { _, _ in }) -> [Float] {
        (0..<frames).map { frame in
            each(frame, &motion)
            motion.place(length)
            let before = motion.at[..<motion.drops]
            motion.advance(1 / 60, length: length)
            motion.place(length)
            #expect(before.count == motion.drops)
            // The way of the slowest: forwards at the shortest, so a step back would be nearly a whole round
            let ways = before.indices.map { MercuryMotion.mod(motion.at[$0] - before[$0], length) }
            #expect(ways.min()! > 0 && ways.max()! < length / 6, "frame \(frame): a drop went back or jumped")
            return ways.min()!
        }
    }

    private func steady(_ length: Float) -> MercuryMotion {
        var motion = arrived(0.3)
        for _ in 0..<600 { motion.advance(1 / 60, length: length) }
        return motion
    }

    /// A move within one screen: the border glides on from element to element and never appears anew.
    @Test(arguments: [280, 830, 1500, 3400] as [Float]) func aGlidingBordersDropsRushOnEveryMoveTheSameWayAndComeBackToTheirSpeed(_ length: Float) throws {
        var still = steady(length), moved = steady(length)
        let plain = run(&still, 240, length)
        let ways = run(&moved, 240, length) { frame, motion in if frame == 0 { motion.rush() } }
        #expect(ways.indices.allSatisfy { ways[$0] >= plain[$0] - 0.01 }, "no slower than without a move")
        let extra = ways.indices.map { ways[$0] - plain[$0] }
        let top = try #require(extra.indices.max { extra[$0] < extra[$1] })
        #expect(ways[top] > 3 * plain[top], "it is seen")
        // A flywheel: it gathers speed softly, is fastest as the border lands, and coasts down for long
        #expect((6...12).contains(top))
        #expect(extra[0] < 0.35 * extra[top], "a soft start")
        #expect(zip(extra[...top], extra[...top].dropFirst()).allSatisfy { $1 >= $0 - 0.01 }, "one rise")
        #expect(zip(extra[top...], extra[top...].dropFirst()).allSatisfy { $1 <= $0 + 0.01 }, "one fall")
        let half = try #require(extra[top...].firstIndex { $0 < extra[top] / 2 }) - top
        #expect((24...36).contains(half), "half of it is gone \(half) frames after the top")
        #expect(abs(Mercury.rush * min(length, Mercury.round) - extra.reduce(0, +)) < 0.02 * length, "it runs its way")
        #expect(abs(plain.last! - ways.last!) < 0.0005 * length, "back at the steady speed")
    }

    /// Right on the circles, far too long round a settings row and in Game info, where a round is four times as long.
    @Test(arguments: [1500, 2600, 4300] as [Float]) func roundALargeElementTheDropsRushAsFarAndAsFastAsRoundACircle(_ length: Float) {
        func extra(_ length: Float) -> [Float] {
            var still = steady(length), moved = steady(length)
            let plain = run(&still, 240, length)
            return zip(run(&moved, 240, length) { frame, motion in if frame == 0 { motion.rush() } }, plain).map { $0 - $1 }
        }
        #expect(zip(extra(Mercury.round), extra(length)).allSatisfy { abs($0 - $1) < 1 })

        // The same where a border appears: how far the drops that part run at most in the first second
        func longest(_ length: Float) -> Float {
            var motion = arrived(0.12)
            motion.advance(0, length: length)
            motion.place(length)
            var ways = [Float](repeating: 0, count: motion.drops)
            for _ in 0..<60 {
                let before = motion.at
                motion.advance(1 / 60, length: length)
                motion.place(length)
                for i in ways.indices { ways[i] += MercuryMotion.mod(motion.at[i] - before[i], length) }
            }
            return ways.max()!
        }
        // A drop wanders on its own by up to twice its wander
        #expect(longest(length) <= longest(Mercury.round) + 2 * Mercury.wander)
    }

    @Test func movesInARowNeverAddUp() {
        var one = steady(830), held = steady(830)
        let once = run(&one, 1, 830)[0]
        let most = Mercury.rush / Mercury.part * Mercury.tempo / 60 * 830
        // A held direction: a move every 150 ms, then in every frame
        let ways = run(&held, 120, 830) { frame, motion in if frame % 9 == 0 || frame > 90 { motion.rush() } }
        #expect(ways.max()! < most + 1.5 * once)
        #expect(ways[9..<90].min()! > 3 * once, "it stays up between the moves")
    }

    @Test func noDropEverGoesBackNotEvenWhenTheyPartOrTheirNumberChanges() {
        var motion = arrived(0.12)
        motion.advance(0, length: 1500)
        _ = run(&motion, 240, 1500) { frame, motion in if frame == 100 { motion.rush() } }
        for length in [560, 3500, 900, 280, 2000] as [Float] {
            // The change of the outline itself moves every place on it; from then on all go one way
            motion.advance(1 / 60, length: length)
            var before: ArraySlice<Float> = []
            for _ in 0..<120 {
                motion.advance(1 / 60, length: length)
                motion.place(length)
                let now = motion.at[..<motion.drops]
                if before.count == now.count {
                    for i in now.indices { #expect((0.0001...length / 3).contains(MercuryMotion.mod(now[i] - before[i], length)), "\(length) px, drop \(i)") }
                }
                before = now
            }
        }
    }

    @Test func anotherBorderTakesTheDropsOverWhereTheyAre() {
        let card = FocusWave(), flight = FocusWave()
        card.arrive(0.5)
        for frame in 0..<100 { card.step(to: Double(frame) / 60, length: 1500) }
        flight.arrive(0)
        flight.takeOver(card)
        flight.step(to: 99.0 / 60, length: 1500)
        #expect(flight.motion.drops == card.motion.drops)
        #expect(flight.motion.at == card.motion.at && flight.motion.height == card.motion.height)
    }

    /// Game info's Play stood still for good once the cover's flight had ended without landing (Android, 2026-12-30).
    @Test func aFlightThatIsNoLongerDrawnHoldsNoOtherBorder() {
        let hub = FocusWaveHub(), wave = FocusWave()
        #expect(hub.fly(wave, at: 1), "it takes off")
        for frame in 1...60 {
            let now = 1 + Double(frame) / 60
            #expect(!hub.fly(wave, at: now), "still the same flight")
            #expect(hub.flight(at: now) === wave)
        }
        #expect(hub.flight(at: 2 + 4.0 / 60) == nil, "over without landing")
        #expect(hub.fly(wave, at: 3), "the next one takes off again")
        hub.land(wave)
        #expect(hub.flight(at: 3) == nil)
    }

    /// The link of a border sleeps only once the border is drawn as it stands, and wakes with the level that uncovers it (on Android a border
    /// drawn as the clock gave up left every border asleep, 2026-12-30).
    @Test func aBorderSleepsOnlyWhenItIsDrawnAndCovered() {
        func surface(still: Bool) -> MercurySurface {
            MercurySurface(corner: 20, band: 4, drops: 1, color: .white, unit: 1, key: nil, magnify: 1, still: still, rushes: false, flies: false)
        }
        let renderer = MercuryRenderer()
        for still in [false, true, false, true, true] {
            renderer.inputs = surface(still: still)
            // Nothing could be drawn yet: it has no view
            #expect(!renderer.drawn && !renderer.rests)
        }
    }

    #if os(macOS)
    /// In a window: covered it rests as it is, uncovered it runs again, every time.
    @Test func aBorderRunsAgainEachTimeItsLevelIsUncovered() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        let view = MercuryView(frame: NSRect(x: 0, y: 0, width: 280, height: 280))
        func surface(still: Bool) -> MercurySurface {
            MercurySurface(corner: 1000, band: 5, drops: 0.95, color: .white, unit: 1, key: nil, magnify: 1, still: still, rushes: false, flies: false)
        }
        view.renderer.inputs = surface(still: false)
        window.contentView?.addSubview(view)
        func frames(_ count: Int) async throws { for _ in 0..<count { try await Task.sleep(for: .milliseconds(35)); view.renderer.frame(CACurrentMediaTime()) } }
        for _ in 0..<4 {
            view.renderer.inputs = surface(still: true)
            try await frames(2)
            let stood = view.renderer.wave.motion.at
            #expect(view.renderer.rests && view.renderer.sleeps)
            try await frames(1)
            #expect(view.renderer.wave.motion.at == stood)
            view.renderer.inputs = surface(still: false)
            #expect(!view.renderer.rests && !view.renderer.sleeps)
            try await frames(2)
            #expect(view.renderer.wave.motion.at != stood)
        }
        window.contentView?.subviews.first?.removeFromSuperview()
    }
    #endif

    @Test func theDropsStartWhereTheFocusComesFrom() throws {
        var shape = MercuryShape()
        shape.outline(width: 300, height: 100, corner: 50)
        var motion = MercuryMotion()
        for _ in 0..<500 { motion.advance(1 / 60, length: 700) }
        motion.arrive(shape.nearest(900, 50))
        motion.advance(0, length: 700)
        show(&shape, Border(description: "", width: 300, height: 100, corner: 50, band: 4, drops: 1), &motion)
        let top = try #require((0..<shape.points).max { shape.rise($0) < shape.rise($1) })
        #expect(shape.point(top).x > 290)
    }

    /// Under another level a border stands as it is, however long, and goes on from there.
    @Test func aCoveredBorderStandsStill() {
        let wave = FocusWave()
        wave.arrive(0.2)
        for frame in 0..<60 { wave.step(to: Double(frame) / 60, length: 830) }
        let stood = wave.motion.at
        for frame in 60..<120 { wave.step(to: Double(frame) / 60, length: 830, still: true) }
        #expect(wave.motion.at == stood)
        wave.step(to: 2, length: 830)
        #expect((0..<wave.motion.drops).allSatisfy { MercuryMotion.mod(wave.motion.at[$0] - stood[$0], 830) < 60 })
    }

    @Test func bordersAreStillWithReducedMotionOnATvAndInLowPowerMode() {
        #expect(FocusWaves.move(reduced: false, light: false, lowPower: false))
        #expect(!FocusWaves.move(reduced: true, light: false, lowPower: false))
        #expect(!FocusWaves.move(reduced: false, light: true, lowPower: false))
        #expect(!FocusWaves.move(reduced: false, light: false, lowPower: true))
    }

    @Test func aBorderUnderAnotherLevelIsCovered() {
        var layer = false, picker = false
        let page = FocusWaves().under { layer }, over = page.under { picker }
        #expect(!page.covered() && !over.covered())
        picker = true
        #expect(!page.covered() && over.covered())
        picker = false
        layer = true
        #expect(page.covered() && over.covered())
    }

    /// The largest drops leave ``Mercury/air`` of the focus air: 0.95 of a whole one on a cover's band, 0.93 on a pill's.
    @Test func theLargestDropsLeaveTheFocusAirItsClearance() {
        #expect(abs(Mercury.fitting(5) - 0.95) < 0.005 && abs(Mercury.fitting(4) - 0.93) < 0.005)
        for band in [3.0, 4, 5] { #expect(abs(Mercury.past(band: band, drops: Mercury.fitting(band)) - (FocusSpacing.air - Mercury.air)) < 0.001) }
    }

    @Test func theLightAndTheDepthKeepTheAccentsHue() {
        let red = MercuryColors(SIMD3(0.9, 0.2, 0.2))
        #expect(red.light.x > red.light.y && red.light.y > 0x80)
        #expect(red.dark.x > 2 * red.dark.y && red.dark.x < red.accent.x)
    }

}
