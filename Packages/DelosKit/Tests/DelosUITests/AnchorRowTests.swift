import Testing
@testable import DelosUI

/// Anchored rows (Android `AnchorRowTest`): a held arrow glides on the library filter's spring (``GlideSpring/Pace/list``) without
/// stopping and lands exactly on the anchor, the glide aims no further than the row's end (``ScrollGlide/glide(to:unit:)`` clamps
/// its target), and a long press's menu opens where the cover will rest (``AnchorRow/menuRest(asked:laidOut:restAtLayout:restNow:frames:)``).
@Suite struct AnchorRowTests {
    /// A row of [items] spaced [gap] apart that scrolls from 0 to [end], driven as ``ScrollGlide`` drives it: a step's target is the
    /// item's start clamped to the row, retargeting the running spring from where the glide is.
    private struct FakeRow {
        let gap: Double, items: Int, end: Double
        var position = 0.0
        var spring = GlideSpring(pace: .list)

        mutating func anchor(_ index: Int) {
            let target = min(max(Double(index) * gap, 0), end)
            spring.retarget(distance: target - position)
        }

        /// One frame; whether the glide ran into the row's end (asked for more than the row has).
        mutating func frame(_ seconds: Double = 0.016) -> Bool {
            let asked = spring.step(seconds)
            let next = min(max(position + asked, 0), end)
            let hit = abs(next - position - asked) > GlideSpring.restPoints
            position = next
            return hit
        }
    }

    @Test func holdingTheArrowGlidesOnWithoutStoppingAndLandsExactlyOnTheAnchor() {
        var row = FakeRow(gap: 546, items: 12, end: 11 * 546 - 900)
        var focused = 0, stoppedBetween = false, hitEnd = false
        // Eight presses 100 ms apart (a held arrow's repeat), frames of 16 ms, then the row comes to rest
        for frame in 0..<200 {
            if frame % 6 == 0 && frame / 6 < 8 {
                focused += 1
                row.anchor(focused)
            }
            if !row.spring.active {
                if (1..<48).contains(frame) { stoppedBetween = true }
                continue
            }
            if row.frame() { hitEnd = true }
        }
        #expect(!stoppedBetween, "the glide never stops between held steps")
        #expect(!hitEnd, "the glide never runs into the row's end")
        #expect(focused == 8)
        #expect(abs(row.position - 8 * 546) < 0.5)
    }

    @Test func atTheEndOfTheRowTheGlideLandsOnTheEnd() {
        var row = FakeRow(gap: 546, items: 6, end: 5 * 546 - 900)
        for i in 1...5 {
            row.anchor(i)
            for _ in 0..<6 where row.spring.active { _ = row.frame() }
        }
        var hitEnd = false
        while row.spring.active { if row.frame() { hitEnd = true } }
        #expect(!hitEnd)
        #expect(abs(row.position - row.end) < 0.01)
    }

    @Test func aLongPressWaitsForItsStepThenOpensAtOnceWhereTheCoverWillRest() {
        // The step is not taken yet, or taken but not laid out: wait
        #expect(AnchorRow.menuRest(asked: false, laidOut: false, restAtLayout: 0, restNow: 0, frames: 0) == nil)
        #expect(AnchorRow.menuRest(asked: true, laidOut: false, restAtLayout: 0, restNow: 546, frames: 5) == nil)
        // Laid out mid-glide: open now, moved back by what the row glided on from that layout, not by what is left at this moment
        #expect(AnchorRow.menuRest(asked: true, laidOut: true, restAtLayout: 400, restNow: 380, frames: 1) == 400)
        // Nothing glides (the cover was already at the anchor, reduced motion, the pointer's focus): where it is, after the layouts
        #expect(AnchorRow.menuRest(asked: true, laidOut: false, restAtLayout: 0, restNow: 0, frames: 1) == nil)
        #expect(AnchorRow.menuRest(asked: false, laidOut: false, restAtLayout: 0, restNow: 0, frames: AnchorRow.menuFrames) == 0)
    }

    @Test func theMenusPlaceIsWhereTheLongPressedCoverLands() {
        var row = FakeRow(gap: 546, items: 12, end: 11 * 546 - 900)
        // The cover three items on is long-pressed: its step starts the glide; a few frames on, a layout records where it is drawn
        row.anchor(3)
        for _ in 0..<5 { _ = row.frame() }
        let drawnAt = 3 * 546 - row.position
        let rest = AnchorRow.menuRest(asked: true, laidOut: true, restAtLayout: row.spring.remaining, restNow: row.spring.remaining, frames: 5)!
        let menuAt = drawnAt - rest
        while row.spring.active { _ = row.frame() }
        #expect(abs(3 * 546 - row.position - menuAt) < 0.5)
        #expect(abs(menuAt) < 0.5)
    }

    @Test func homesInfoSlidesTheWayTheFocusMovedAndNotWithoutMotion() {
        // Android MotionTest: to a cover further on the new info comes in from the right, back from the left, also across many covers
        #expect(Motion.infoTravel(from: 3, to: 4, slides: true) == 1)
        #expect(Motion.infoTravel(from: 4, to: 3, slides: true) == -1)
        #expect(Motion.infoTravel(from: 30, to: 0, slides: true) == -1)
        // The same cover, an unknown one, reduced motion or a TV: the fade alone
        #expect(Motion.infoTravel(from: 4, to: 4, slides: true) == 0)
        #expect(Motion.infoTravel(from: -1, to: 4, slides: true) == 0)
        #expect(Motion.infoTravel(from: 3, to: 4, slides: false) == 0)
    }
}
