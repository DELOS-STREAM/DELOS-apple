import Testing
@testable import DelosUI

/// The PlayStation audio jitter buffer: order, start depth, one lost unit concealed, a larger gap jumped over, wrap-around.
struct PlayStationJitterTests {
    @Test func startsAtDepthAndPlaysInOrder() {
        var j = PSAudioJitter(startFrames: 3, maxFrames: 8)
        #expect(j.offer([1], index: 10).isEmpty)
        #expect(j.offer([3], index: 12).isEmpty)
        #expect(j.offer([2], index: 11) == [[1], [2], [3]])
        #expect(j.offer([4], index: 13) == [[4]])
    }

    @Test func oneMissingIsConcealedMoreIsSkipped() {
        var j = PSAudioJitter(startFrames: 1, maxFrames: 8)
        #expect(j.offer([1], index: 1) == [[1]])
        #expect(j.offer([3], index: 3) == [nil, [3]])
        #expect(j.offer([9], index: 9) == [[9]])
        #expect(j.offer([5], index: 5).isEmpty)
    }

    @Test func wrapsAround() {
        var j = PSAudioJitter(startFrames: 2, maxFrames: 8)
        #expect(j.offer([1], index: 0xFFFF).isEmpty)
        #expect(j.offer([2], index: 0x10000) == [[1], [2]])
    }
}
