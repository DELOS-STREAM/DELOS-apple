import Testing
@testable import DelosUI

/// Which covers of Home's row are built with the screen and when the others follow (``CoverBuild``, ``RowSpots``).
@MainActor @Suite struct CoverBuildTests {
    /// A row of 64 covers, 100 points each with no gap worth speaking of, in a viewport that shows about ten.
    private func row(around focused: Int = 0) -> RowSpots {
        let spots = RowSpots(), covers = CoverGeometry.standard
        spots.list(Array(0..<64), around: focused)
        spots.configure(.init(places: CoverPlaces(start: 0, pad: 0, covers: covers, scale: 0.3), row: CoverRow(covers: covers, count: 64, room: 3000), start: 40, end: 80, room: 20))
        return spots
    }
    private func built(_ spots: RowSpots) -> [Int] { (0..<64).filter { spots.spot($0).built } }

    /// A library that opens begins with the cover in focus; the ones beside it follow before they enter.
    @Test func aRowThatComesInIsBuiltFromItsFocusOn() async {
        let spots = RowSpots()
        spots.list(Array(0..<64), around: 3, entering: true)
        #expect((0..<64).filter { spots.spot($0).built } == [3])
        await spots.enter()
        #expect((0..<64).filter { spots.spot($0).built } == Array(0...(3 + CoverBuild.near)))
        // A game that joins it later is there at once
        spots.list([100] + Array(0..<64), around: 4, entering: true)
        #expect(spots.spot(0).built)
    }

    @Test func aLongLibraryOpensWithTheCoversAroundTheFocusOnly() {
        for focused in [0, 5, 31, 63] {
            #expect(built(row(around: focused)) == (0..<64).filter { abs($0 - focused) <= CoverBuild.near })
        }
    }

    @Test func aFlingFindsTheCoversMade() {
        let spots = row()
        spots.show(offset: 0, viewport: 900)
        var most = 0
        // 50 points a frame: 3000 a second at 60 Hz
        for offset in stride(from: 50.0, through: 5000, by: 50) {
            let before = built(spots).count
            spots.show(offset: offset)
            most = max(most, built(spots).count - before)
            #expect((0..<64).allSatisfy { !spots.spot($0).visible || spots.spot($0).built }, "\(offset)")
        }
        #expect(most == 1, "no frame makes two")
    }

    @Test func aJumpBuildsWhatItShowsAtOnceAndNothingBehindIt() {
        let spots = row()
        spots.show(offset: 0, viewport: 900)
        spots.show(offset: 5000)
        let shown = (0..<64).filter { spots.spot($0).visible }
        #expect(!shown.isEmpty && shown.allSatisfy { spots.spot($0).built })
        #expect(!spots.spot(20).built && !spots.spot(shown.last! + 1).built)
    }

    @Test func atRestTheNearestFollowFirst() {
        var there = Set(10..<20), order: [Int] = []
        while let next = CoverBuild.nearest(to: 12..<18, count: 24, built: { there.contains($0) }) {
            there.insert(next)
            order.append(next)
        }
        #expect(order.count == 14)
        let distances = order.map { max(12 - $0, $0 - 17) }
        #expect(distances == distances.sorted())
    }

    /// Another order keeps the covers that are made; a game that is new far away waits for its turn.
    @Test func aChangedLibraryKeepsItsCovers() {
        let spots = row(), first = spots.spot(3)
        spots.list([63] + Array(0..<63), around: 0)
        #expect(spots.spot(4) === first && spots.spot(0).built == false)
        spots.list([100] + Array(0..<63) + [101], around: 0)
        #expect(spots.spot(0).built && !spots.spot(64).built)
    }

    /// A frame of a scroll tells only the covers in the strips where the row is.
    @Test func onlyTheCoversInTheStripsFollowTheScroll() {
        let spots = row()
        spots.show(offset: 2000, viewport: 900)
        spots.show(offset: 2003)
        let follow = (0..<64).filter { spots.spot($0).offset == 2003 }
        #expect(follow == (0..<64).filter { spots.spot($0).near })
        #expect(follow.count <= 4, "\(follow)")
        // One that left its strip is told once more, so nothing of it stays dissolved
        for offset in stride(from: 2003.0, through: 2300, by: 7) { spots.show(offset: offset) }
        #expect((0..<64).allSatisfy { spots.spot($0).near || !spots.spot($0).visible || spots.spot($0).offset < 2300 })
    }

    @Test func aStepToACoverThatIsNotThereYetFindsIt() {
        let items = (0..<64).map { AnyHashable("app-\($0)") }, built = Set(items[0...8])
        func next(_ index: Int, _ direction: FocusDirection) -> AnyHashable? { CoverBuild.next(from: items[index], direction, in: items) { built.contains($0) } }
        #expect(next(8, .right) == items[9])
        // A built neighbour, the row's ends, another direction and another item keep their own way
        #expect(next(3, .right) == nil)
        #expect(next(0, .left) == nil)
        #expect(next(8, .down) == nil)
        #expect(CoverBuild.next(from: "nav-settings", .right, in: items) { _ in false } == nil)
    }
}
