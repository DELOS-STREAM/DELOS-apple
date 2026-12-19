import Testing
@testable import DelosUI

/// A narrow settings list stacks as a whole (lead's decision 2026-12-19; `RowStackTest` of DELOS for Android): one value row that has to
/// stack makes every value row stack, a list where all of them fit stays on one line, and a row that leaves (another tab, a row hidden by
/// a setting) takes its need with it.
@MainActor @Suite struct RowStackTests {
    @Test func aListWhereEveryRowFitsStaysOnOneLine() {
        let stack = RowStack()
        stack.report("aspect", need: false)
        stack.report("frameRate", need: false)
        #expect(!stack.stacked)
    }

    @Test func oneRowThatHasToStackStacksTheList() {
        let stack = RowStack()
        stack.report("aspect", need: true)
        stack.report("frameRate", need: false)
        #expect(stack.stacked)
    }

    @Test func theListReturnsToOneLineWhenTheRowFitsAgainOrLeaves() {
        let stack = RowStack()
        stack.report("aspect", need: true)
        stack.report("frameRate", need: false)
        stack.report("aspect", need: false)
        #expect(!stack.stacked)
        stack.report("aspect", need: true)
        stack.leave("aspect")
        #expect(!stack.stacked)
    }
}
