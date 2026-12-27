import CoreGraphics
import Foundation
import Testing
@testable import DelosUI

/// The drawing of iPhone Duo's poses (owner, 2026-12-27; prototype `build/duo-marks-proto`).
@Suite struct DuoPoseMarkTests {
    private let marks = [DuoMark.open, .book, .desk]

    /// Every point the path's elements name, and how many of each kind it has.
    private func points(_ path: CGPath) -> (points: [CGPoint], kinds: [Int32]) {
        var points: [CGPoint] = [], kinds: [Int32] = []
        path.applyWithBlock { element in
            let count = switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            kinds.append(element.pointee.type.rawValue)
            points += (0..<count).map { element.pointee.points[$0] }
        }
        return (points, kinds)
    }

    /// The device's proportions: closed 84 × 118 mm, open 165 × 118.
    @Test func thePosesHaveTheDevicesProportions() {
        let closed = DuoMark.open.frame(0).outline.boundingBoxOfPath, open = DuoMark.open.frame(1).outline.boundingBoxOfPath
        #expect(abs(closed.width - 78) < 0.01 && abs(closed.height - 118) < 0.01)
        #expect(abs(open.width - 156) < 0.01 && abs(open.height - 118) < 0.01)
    }

    @Test func oneMovementGoesOnWhereTheOtherEnded() {
        let open = DuoMark.open.frame(1), flat = DuoMark.book.frame(0)
        for (a, b) in zip([open.outline] + open.parts.filter { $0.opacity > 0 }.map(\.path), [flat.outline] + flat.parts.map(\.path)) {
            #expect(zip(points(a).points, points(b).points).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.001 })
        }
        #expect(open.parts.filter { $0.opacity > 0 }.map(\.opacity) == flat.parts.map(\.opacity))
    }

    /// Core Animation only goes from one path to the next where both have the same curves, and a frame never moves a point by a leap.
    @Test func everyFrameLeadsSmoothlyToTheNext() {
        for mark in marks {
            var before = mark.frame(0), was = 0.0
            for step in 1...Int(DuoMarkLoop.period * 60) {
                let a = DuoMarkLoop.progress(at: Double(step) / 60), now = mark.frame(a)
                // As the front leaf stands on its edge it is one line, and goes over into the whole outline
                let turns = mark == .open && (a < 0.5) != (was < 0.5)
                #expect(now.parts.count == before.parts.count)
                for (a, b) in zip(before.parts.map(\.path), now.parts.map(\.path)) {
                    let (a, b) = (points(a), points(b))
                    #expect(a.kinds == b.kinds, "\(mark) \(step)")
                    #expect(turns || zip(a.points, b.points).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 9 }, "\(mark) \(step)")
                }
                // What the leaf still covers comes and goes unseen
                let covered = mark == .open && (a <= 0.02) != (was <= 0.02)
                #expect(turns || covered || before.parts.map(\.opacity) == now.parts.map(\.opacity), "\(mark) \(step)")
                (before, was) = (now, a)
            }
        }
    }

    /// The closed device fades in as one: nothing of the inner display is there to shine through the leaf.
    @Test func theClosedDeviceHasNothingBehindTheLeaf() {
        let parts = DuoMark.open.frame(0).parts
        #expect(parts[1...3].allSatisfy { $0.opacity == 0 } && DuoMark.open.frame(0.1).parts[1...3].allSatisfy { $0.opacity > 0 })
        // At a fiftieth of the way the leaf still lies over all of it
        let leaf = DuoMark.open.frame(0.0201).parts[4].path.boundingBoxOfPath
        #expect(DuoMark.open.frame(0.0201).parts[1...3].allSatisfy { leaf.contains($0.path.boundingBoxOfPath) })
    }

    /// The leaf turns over the hinge towards the eye: larger on its way, on its edge at the half of it, then on the other side.
    @Test func itOpensLikeABook() {
        func leaf(_ a: Double) -> CGRect { DuoMark.open.frame(a).parts[4].path.boundingBoxOfPath }
        #expect(DuoMark.open.frame(0).parts[4].ink == .body && DuoMark.open.frame(0.49).parts[4].opacity == 1 && DuoMark.open.frame(0.5).parts[4].opacity == 0)
        #expect(abs(leaf(0).width - 78) < 0.01 && abs(leaf(0).height - 118) < 0.01, "it covers the back half")
        #expect(leaf(0.25).height > 130 && leaf(0.25).width < 78 && leaf(0.499).width < 1 && leaf(0.499).height > 150)
        let half = DuoMark.open.frame(0.75).outline.boundingBoxOfPath
        #expect(half.minX < -50 && half.height > 130)
    }

    /// On its edge the leaf is the same line in the drawing before and after, and no time passes between the two.
    @Test func theLeafOnItsEdgeDoesNotFlicker() throws {
        let samples = DuoMarkSamples(seconds: DuoMarkLoop.period, DuoMarkLoop.progress)
        #expect(samples.times == samples.times.sorted() && samples.times.last == DuoMarkLoop.period)
        let turns = samples.progress.indices.dropFirst().filter { (samples.progress[$0 - 1] < 0.5) != (samples.progress[$0] < 0.5) }
        #expect(turns.count == 2, "there and back")
        for turn in turns { #expect(samples.times[turn] - samples.times[turn - 1] < 1e-5) }
        func edge(_ a: Double) -> CGRect {
            DuoMark.open.frame(a).parts.filter { $0.ink == .body && $0.opacity > 0 }.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        }
        let before = edge(0.5 - 1e-6), after = edge(0.5)
        #expect(abs(before.minX - after.minX) < 0.01 && abs(before.minY - after.minY) < 0.01 && abs(before.maxX - after.maxX) < 0.01 && abs(before.maxY - after.maxY) < 0.01)
    }

    /// No sharp corner: no curve of the outline turns within less than a few units.
    @Test func noCornerIsSharp() {
        for mark in marks {
            for step in 0...100 where mark != .open || step < 45 || step > 80 {
                let points = points(mark.frame(Double(step) / 100).outline).points
                // The outline as short straight pieces
                var line: [CGPoint] = [], at = points[0], i = 1
                while i + 2 < points.count + 1 {
                    let (c1, c2, end) = (points[i], points[i + 1], points[i + 2])
                    for t in stride(from: 0.0, to: 1, by: 0.05) {
                        let u = 1 - t, a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                        line.append(CGPoint(x: a * at.x + b * c1.x + c * c2.x + d * end.x, y: a * at.y + b * c1.y + c * c2.y + d * end.y))
                    }
                    line.append(end)
                    guard i + 3 < points.count else { break }
                    at = points[i + 3]
                    i += 4
                }
                let clear = line.enumerated().filter { $0.offset == 0 || hypot($0.element.x - line[$0.offset - 1].x, $0.element.y - line[$0.offset - 1].y) > 0.05 }.map(\.element)
                for k in clear.indices {
                    let a = clear[k], b = clear[(k + 1) % clear.count], c = clear[(k + 2) % clear.count]
                    var turn = abs(atan2(c.y - b.y, c.x - b.x) - atan2(b.y - a.y, b.x - a.x))
                    if turn > .pi { turn = 2 * .pi - turn }
                    #expect(turn < 0.7, "\(mark) \(step): \(turn) at \(b)")
                }
            }
        }
    }

    @Test func bothEndsAreInTheMiddleAndNothingLeavesTheBox() {
        for mark in marks {
            for end in [0.0, 1] {
                let box = mark.frame(end).outline.boundingBoxOfPath, center = mark.center(end)
                #expect(abs(box.midX - center.x) < 0.001 && abs(box.midY - center.y) < 0.001)
            }
            #expect(mark.extent.width < DuoMark.box.width && mark.extent.height < DuoMark.box.height)
        }
    }

    @Test func theLoopRestsInBothPosesAndClosesOnItself() {
        #expect(DuoMarkLoop.progress(at: 0) == 0 && DuoMarkLoop.progress(at: 0.6) == 0)
        #expect(DuoMarkLoop.progress(at: 2.4) == 1 && DuoMarkLoop.progress(at: 3.6) == 1)
        #expect(DuoMarkLoop.progress(at: DuoMarkLoop.period - 0.001) == 0)
    }

    /// Done, it goes on to the pose from wherever it is, also on its way back, and stays.
    @Test func doneItEndsInThePoseWithoutAJump() {
        for time in stride(from: 0.0, through: DuoMarkLoop.period, by: 0.07) {
            let finish = DuoMarkFinish(at: time)
            var before = DuoMarkLoop.progress(at: time)
            #expect(finish.seconds == 0 || abs(finish.progress(at: 0) - before) < 1e-9)
            for step in 1...120 {
                let now = finish.progress(at: Double(step) / 60)
                #expect(abs(now - before) < 0.06, "from \(time)")
                before = now
            }
            #expect(before == 1)
        }
    }
}
