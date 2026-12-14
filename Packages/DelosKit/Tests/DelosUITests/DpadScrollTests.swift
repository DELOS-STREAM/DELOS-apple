import Testing
@testable import DelosUI

@Suite @MainActor struct DpadScrollTests {
    @Test func repeatedDirectionsClampAndPassThroughAtTheEdge() {
        let scroll = DpadScroll()
        scroll.limit = 180
        #expect(!scroll.step(direction: -1, scale: 0.5))
        #expect(scroll.step(direction: 1, scale: 0.5))
        #expect(scroll.target == 65)
        #expect(scroll.step(direction: 1, scale: 0.5))
        #expect(scroll.target == 130)
        #expect(scroll.step(direction: 1, scale: 0.5))
        #expect(scroll.target == 180)
        #expect(!scroll.step(direction: 1, scale: 0.5))
        scroll.useObservedOffset(180)
        #expect(scroll.step(direction: -1, scale: 0.5))
        #expect(scroll.target == 115)
    }
}
