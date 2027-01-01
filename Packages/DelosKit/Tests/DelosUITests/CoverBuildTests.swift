import Testing
@testable import DelosUI

/// Which covers of Home's row are built with the screen and when the others follow (``CoverBuild``).
@Suite struct CoverBuildTests {
    @Test func aLongLibraryOpensWithTheCoversAroundTheFocusOnly() {
        for focused in [0, 5, 31, 63] {
            let first = (0..<64).filter { CoverBuild.delay(distance: abs($0 - focused)) == nil }
            #expect(first.contains(focused))
            #expect(first.count <= 2 * CoverBuild.near + 1)
        }
    }

    @Test func theOthersFollowTheTransitionNearestFirst() {
        let delays = (0..<64).compactMap { CoverBuild.delay(distance: $0) }
        #expect(delays.count == 64 - CoverBuild.near - 1)
        #expect(Double(delays[0]) >= ScreenMotion.enter * 1000)
        #expect(zip(delays, delays.dropFirst()).allSatisfy { $0 < $1 })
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
