import SwiftUI
import Testing
@testable import DelosUI

/// Home's row in iPhone Duo's book pose (``CoverRow``): wherever it rests, no cover lies on the active fold.
@Suite struct CoverRowTests {
    struct Book {
        let row: CoverRow
        let layout: HomeDuoLayout
        /// The fold in the row's viewport, stage pixels.
        let fold: ClosedRange<Double>
        let name: String
    }

    static let counts = [1, 2, 3, 4, 5, 6, 7, 8, 16, 64]

    /// Every size of the book: the device's window and wider and narrower ones, folds from a line to a broad band, at every interface size.
    static func books(_ count: Int) -> [Book] {
        var books: [Book] = []
        for scale in stride(from: 0.8, through: 1.2, by: 0.05) {
            for (width, height, band) in [(951.0, 669.0, 40.0), (951, 669, 0), (951, 669, 60), (1000, 700, 40), (900, 640, 40)] {
                let size = CGSize(width: width, height: height)
                let duo = Duo(DuoTests.inner(size, CGRect(x: width / 2 - band / 2, y: 0, width: band, height: height), active: true))
                // An interface of another size has more or fewer stage pixels in the same window; the fold and the rail keep their points
                let own = duo.stage(in: duo.main), unit = duo.unit * scale, rail = duo.rail!.width / unit
                let stage = Stage(duo: own.duo, size: size, unit: unit, safe: EdgeInsets(top: 0, leading: 0, bottom: own.safe.bottom / scale, trailing: rail))
                let fold = duo.fold!.minX / unit...duo.fold!.maxX / unit
                for rich in [true, false] {
                    let layout = HomeDuoLayout(stage: stage, shape: .open, rich: rich, fold: fold, bent: true)
                    books.append(Book(row: CoverRow(covers: layout.covers, count: count, room: stage.width - layout.rowInset), layout: layout,
                                      fold: fold, name: "\(count) covers, \(width) × \(height), fold \(band), \(Int((scale * 100).rounded())) %, \(rich)"))
                }
            }
        }
        return books
    }

    /// Cover [index] in the viewport of a row at [offset], with its focus look when it has the focus.
    private func span(_ index: Int, _ book: Book, at offset: Double, focused: Bool) -> ClosedRange<Double> {
        let covers = book.row.covers, ring = HomeCompact.ring * HomeCompact.focusScale, width = index == 0 ? covers.wide : covers.tile
        let from = covers.start + covers.itemStart(index) + book.row.shift(index, at: offset) - offset, grown = width * (HomeCompact.focusScale - 1)
        guard focused else { return from...from + width }
        // The wide first cover grows to the left alone
        return index == 0 ? from - grown - ring...from + width + ring : from - grown / 2 - ring...from + width + grown / 2 + ring
    }

    /// Whichever cover the row rests at and whichever has the focus there (a tap or the pointer focuses any), nothing of it is on the fold.
    @Test func noCoverRestsOnTheFold() {
        for count in Self.counts {
            for book in Self.books(count) {
                for rest in 0..<count {
                    let offset = book.row.restPlace(rest)
                    #expect(offset >= 0 && offset <= book.row.end)
                    let air = HomeDuoLayout.foldAir - 0.01
                    let across = (0..<count).filter { index in
                        let cover = span(index, book, at: offset, focused: true)
                        return cover.upperBound > book.fold.lowerBound - air && cover.lowerBound < book.fold.upperBound + air
                    }
                    #expect(across.isEmpty, "\(book.name): \(across) at rest \(rest)")
                }
            }
        }
    }

    /// The focused cover is whole in view with its ring, the covers keep their order and gaps, and both halves have covers while there are any.
    @Test func theFocusedCoverIsWholeAndTheRowIsEven() {
        for count in Self.counts {
            for book in Self.books(count) {
                let row = book.row, covers = row.covers, end = row.room - book.layout.side + 0.01
                for focused in 0..<count {
                    let offset = row.restPlace(focused), ring = span(focused, book, at: offset, focused: true)
                    #expect(ring.lowerBound >= book.layout.side - 0.01 && ring.upperBound <= end, "\(book.name): \(focused): \(ring)")
                    let spans = (0..<count).map { span($0, book, at: offset, focused: false) }
                    let gaps = zip(spans, spans.dropFirst()).map { $1.lowerBound - $0.upperBound }
                    #expect(gaps.allSatisfy { $0 >= covers.gap - 0.01 } && gaps.count { $0 > covers.gap + 0.01 } <= 1, "\(book.name): \(focused)")
                    if count > 1 { #expect(spans.contains { $0.lowerBound >= book.fold.upperBound && $0.upperBound <= end }, "\(book.name): \(focused)") }
                }
            }
        }
    }

    /// The first cover stands where it does in every pose and the others at the row's start, until the row ends.
    @Test func theRowStartsWhereItAlwaysDoes() {
        for book in Self.books(16) {
            let row = book.row, covers = row.covers
            #expect(row.shown(0, focused: 0) == covers.start)
            for index in 1..<10 { #expect(abs(row.shown(index, focused: index) - covers.start + covers.restShift) < 0.001, "\(book.name): \(index)") }
            #expect(row.restPlace(15) == row.end && row.restPlace(14) == row.end)
        }
    }

    /// The content is exactly as long as the row needs to scroll to its end, and ends after its last cover as it is shown.
    @Test func theContentEndsWhereTheRowRests() {
        for count in Self.counts {
            for book in Self.books(count) {
                let row = book.row, covers = row.covers
                let content = covers.start + covers.itemStart(count - 1) + (count == 1 ? covers.wide : covers.tile) + row.trailing
                #expect(abs(max(content - row.room, 0) - row.end) < 0.001, "\(book.name)")
            }
        }
    }

    /// Scrolled over its whole length no cover jumps, turns back or comes nearer to its neighbour than the usual gap, and its speed never leaps.
    @Test func theCoversCrossTheFoldInOneMovement() {
        for count in [4, 6, 16] {
            for book in Self.books(count) where book.name.contains("951.0 × 669.0, fold 40") {
                // As the device has it (its interface has one size, ``Duo``) hardly faster than the row; larger covers have a longer way over the fold
                let row = book.row, step = 1.0, most = book.name.contains("100 %") ? 1.6 : 3.2
                var before = (0..<count).map { span($0, book, at: -step, focused: false).lowerBound }, speed = [Double](repeating: step, count: count)
                for offset in stride(from: 0, through: row.end, by: step) {
                    let now = (0..<count).map { span($0, book, at: offset, focused: false) }
                    for index in 0..<count {
                        let moved = before[index] - now[index].lowerBound
                        #expect(moved > 0 && moved < most * step, "\(book.name): \(index) at \(offset): \(moved)")
                        #expect(abs(moved - speed[index]) < 0.05, "\(book.name): \(index) at \(offset): \(speed[index]) → \(moved)")
                        speed[index] = moved
                        if index > 0 { #expect(now[index].lowerBound - now[index - 1].upperBound >= row.covers.gap - 0.01) }
                    }
                    before = now.map(\.lowerBound)
                }
            }
        }
    }

    /// A finger's scroll ends at the nearest rest from wherever it is let go, past the ends too; without an active fold where it ends.
    @Test func aFingersScrollComesToARest() {
        for count in Self.counts {
            for book in Self.books(count) {
                let row = book.row, rests = (0..<count).map(row.restPlace)
                for offset in stride(from: -200, through: row.end + 200, by: 17) {
                    let settled = row.settled(offset)
                    #expect(rests.contains { abs($0 - settled) < 0.001 }, "\(book.name): \(offset) → \(settled)")
                    #expect(rests.allSatisfy { abs($0 - offset) >= abs(settled - offset) - 0.001 }, "\(book.name): \(offset) → \(settled)")
                }
            }
        }
        var flat = Self.books(16)[0].row.covers
        flat.fold = nil
        let row = CoverRow(covers: flat, count: 16, room: 1517)
        #expect(row.settled(123) == 123 && row.shift(9, at: 123) == 0)
    }

    /// The covers are told their places by the frame: in view with the scroll, where the row will rest for their menus, and at once in a new pose.
    @MainActor @Test func theSpotsFollowTheRow() throws {
        let book = try #require(Self.books(16).first { $0.name.contains("100 %") }), row = book.row, spots = RowSpots(), scale = 0.5
        let places = CoverPlaces(start: row.covers.start * scale, pad: 0, covers: row.covers, scale: scale)
        spots.configure(RowSpots.Layout(places: places, row: row, start: 40, end: 40, room: 0))
        spots.show(offset: 0, viewport: row.room * scale)
        #expect(spots.spot(0).shift == 0 && spots.spot(1).shift == row.shift(1, at: 0) * scale && spots.spot(1).shift > 0)
        // A step to cover 1: its menu opens where it will rest, before the fold
        let rest = row.restPlace(1) * scale
        spots.head(for: rest)
        #expect(spots.spot(1).restShift == 0 && spots.spot(1).shift > 0)
        spots.show(offset: rest / 2)
        #expect(abs(spots.spot(1).shift - row.shift(1, at: row.restPlace(1) / 2) * scale) < 0.001)
        // Another pose holds the covers where they will be, whatever the old offset says
        let turn = spots.rest()
        #expect(spots.spot(1).shift == 0)
        spots.show(offset: rest)
        spots.wake(turn)
        #expect(spots.spot(1).shift == 0)
        var flat = row.covers
        flat.fold = nil
        spots.configure(RowSpots.Layout(places: CoverPlaces(start: 0, pad: 0, covers: flat, scale: scale), row: CoverRow(covers: flat, count: 16, room: row.room), start: 40, end: 40, room: 0))
        #expect((0..<16).allSatisfy { spots.spot($0).shift == 0 && spots.spot($0).restShift == 0 })
    }
}
