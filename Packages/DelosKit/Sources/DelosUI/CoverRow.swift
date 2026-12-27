import SwiftUI

/// Home's row of covers in its viewport, stage pixels: how far it is scrolled when a cover rests, and how it leaves out iPhone Duo's active fold
/// (``CoverGeometry/fold``). The covers lie in the content with their ordinary gaps; those after the fold are shown further on (``shift(_:at:)``), so
/// at every rest none lies across it. Between two rests that room grows and shrinks with the scroll, so a cover crosses the fold in one movement,
/// whoever moves the row: a focus step, a trip round it or a finger, which comes to a rest too (``settled(_:)``).
struct CoverRow: Equatable {
    let covers: CoverGeometry
    let count: Int
    /// The viewport's width.
    let room: Double
    /// How far the row scrolls.
    let end: Double
    /// The covers that stand whole between the row's start and the fold when one of them rests at the start.
    private let slots: Int
    /// The first cover after the fold where the row ends.
    private let lastSplit: Int

    init(covers: CoverGeometry, count: Int, room: Double) {
        self.covers = covers
        self.count = count
        self.room = room
        let last = max(count - 1, 0)
        guard let fold = covers.fold, count > 0 else {
            let content = covers.start + covers.itemStart(last) + (count <= 1 ? covers.wide : covers.tile) + covers.endPadding(start: covers.start)
            (end, slots, lastSplit) = (max(content - room, 0), 0, 0)
            return
        }
        // A cover at the start leaves its focus the same room before it as the last one behind it
        let start = covers.start - covers.restShift, pitch = covers.tile + covers.gap
        func fit(_ width: Double) -> Int { max(Int(((width + covers.gap) / pitch + 0.001).rounded(.down)), 1) }
        slots = fit(fold.lowerBound - start)
        // The row ends with as many covers after the fold as fit there whole; the ones before it stand where they always do
        lastSplit = max(count - fit(room - start - fold.upperBound), min(count, 1))
        end = lastSplit < 2 ? 0 : covers.restPlace(1) + Double(lastSplit - 1 - slots) * pitch
    }

    /// The room after the last cover, which lets the row scroll to its ``end``.
    var trailing: Double {
        guard covers.fold != nil, count > 0 else { return covers.endPadding(start: covers.start) }
        return max(end + room - covers.start - covers.itemStart(count - 1) - (count == 1 ? covers.wide : covers.tile), 0)
    }

    /// How far the row is scrolled when cover [index] rests.
    func restPlace(_ index: Int) -> Double { min(covers.restPlace(index), end) }

    /// The row at rest: how far it is scrolled, its first cover after the fold and how much further on that one and all after it are shown.
    private struct Rest {
        let place: Double
        let split: Int
        let extra: Double
    }

    /// Where the row rests with cover [index] at its start, or at its end.
    private func rest(_ index: Int) -> Rest {
        let place = restPlace(index)
        let split = index == 0 || end == 0 ? 1 : place == end ? lastSplit : index + slots
        guard let fold = covers.fold else { return Rest(place: place, split: count, extra: 0) }
        return Rest(place: place, split: split, extra: fold.upperBound - covers.start - covers.itemStart(split) + place)
    }

    /// The rests before and after the row at [offset], and how far it is from the one to the other. Its speed is the row's own at both.
    private func around(_ offset: Double) -> (from: Rest, to: Rest, way: Double) {
        let first = covers.restPlace(1)
        let index = offset < min(first, end) ? 0 : Int(((offset - first) / (covers.tile + covers.gap) + 1e-6).rounded(.down)) + 1
        let from = rest(max(index, 0)), to = rest(max(index, 0) + 1)
        guard to.place > from.place else { return (from, from, 0) }
        let way = min(max((offset - from.place) / (to.place - from.place), 0), 1)
        return (from, to, way * way * (3 - 2 * way))
    }

    /// How much further on than its place in the content each cover is shown in a row at [offset].
    func shifts(at offset: Double) -> (Int) -> Double {
        guard covers.fold != nil else { return { _ in 0 } }
        let (from, to, way) = around(offset)
        return { index in
            let old = index >= from.split ? from.extra : 0, new = index >= to.split ? to.extra : 0
            return old + (new - old) * way
        }
    }

    func shift(_ index: Int, at offset: Double) -> Double { shifts(at: offset)(index) }

    /// Where a row left at [offset] comes to rest: at the nearest cover while the fold is active, else where it is.
    func settled(_ offset: Double) -> Double {
        guard covers.fold != nil else { return offset }
        let (from, to, way) = around(offset)
        return way < 0.5 ? from.place : to.place
    }

    /// Where cover [index] starts in the viewport of a row at rest with the focus on cover [focused].
    func shown(_ index: Int, focused: Int) -> Double {
        let place = restPlace(focused)
        return covers.start + covers.itemStart(index) + shift(index, at: place) - place
    }
}

/// A finger's scroll of Home's row ends where a cover rests while iPhone Duo's fold is active (``CoverRow/settled(_:)``); elsewhere it ends
/// where it ends.
struct CoverRowRest: ScrollTargetBehavior {
    let row: CoverRow
    /// Points per stage pixel.
    let unit: Double

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard row.covers.fold != nil else { return }
        target.rect.origin.x = row.settled(target.rect.minX / unit) * unit
    }
}
