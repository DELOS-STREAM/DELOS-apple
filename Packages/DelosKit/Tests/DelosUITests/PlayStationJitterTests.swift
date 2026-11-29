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

    @Test func aGapRebuildsTheStartDepthFromCurrentPackets() {
        var j = PSAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 10, now: start).isEmpty)
        #expect(j.offer([2], index: 11, now: start) == [[1], [2]])

        let resumed = start.advanced(by: .milliseconds(201))
        #expect(j.offer([3], index: 30, now: resumed).isEmpty)
        #expect(j.offer([4], index: 31, now: resumed) == [[3], [4]])
    }

    @Test func aGapAcceptsRestartedIndicesInsteadOfRejectingThemUntilWrap() {
        var j = PSAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 10_000, now: start).isEmpty)
        #expect(j.offer([2], index: 10_001, now: start) == [[1], [2]])

        // Rejected units must not keep the old clock alive.
        #expect(j.offer([3], index: 1, now: start.advanced(by: .milliseconds(100))).isEmpty)
        let resumed = start.advanced(by: .milliseconds(201))
        #expect(j.offer([4], index: 2, now: resumed).isEmpty)
        #expect(j.offer([5], index: 3, now: resumed) == [[4], [5]])
    }

    @Test func aGapDiscardsAnIncompleteStartupBuffer() {
        var j = PSAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 1, now: start).isEmpty)
        let resumed = start.advanced(by: .milliseconds(201))
        #expect(j.offer([2], index: 50, now: resumed).isEmpty)
        #expect(j.offer([3], index: 51, now: resumed) == [[2], [3]])
    }

    @Test func aShortGapStillConcealsOneMissingUnitWithoutRefilling() {
        var j = PSAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 1, now: start).isEmpty)
        #expect(j.offer([2], index: 2, now: start) == [[1], [2]])
        #expect(j.offer([4], index: 4, now: start.advanced(by: .milliseconds(100))) == [nil, [4]])
    }
}
