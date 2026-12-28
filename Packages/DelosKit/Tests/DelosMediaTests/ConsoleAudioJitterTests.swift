import Testing
@testable import DelosMedia

/// The jitter buffer of a console's sound: order, start depth, one lost unit concealed, a larger gap jumped over, wrap-around.
struct ConsoleAudioJitterTests {
    @Test func startsAtDepthAndPlaysInOrder() {
        var j = ConsoleAudioJitter(startFrames: 3, maxFrames: 8)
        #expect(j.offer([1], index: 10).isEmpty)
        #expect(j.offer([3], index: 12).isEmpty)
        #expect(j.offer([2], index: 11) == [[1], [2], [3]])
        #expect(j.offer([4], index: 13) == [[4]])
    }

    @Test func oneMissingIsConcealedMoreIsSkipped() {
        var j = ConsoleAudioJitter(startFrames: 1, maxFrames: 8)
        #expect(j.offer([1], index: 1) == [[1]])
        #expect(j.offer([3], index: 3) == [nil, [3]])
        #expect(j.offer([9], index: 9) == [[9]])
        #expect(j.offer([5], index: 5).isEmpty)
    }

    @Test func wrapsAround() {
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
        #expect(j.offer([1], index: 0xFFFF).isEmpty)
        #expect(j.offer([2], index: 0x10000) == [[1], [2]])
    }

    @Test func aGapRebuildsTheStartDepthFromCurrentPackets() {
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 10, now: start).isEmpty)
        #expect(j.offer([2], index: 11, now: start) == [[1], [2]])

        let resumed = start.advanced(by: .milliseconds(201))
        #expect(j.offer([3], index: 30, now: resumed).isEmpty)
        #expect(j.offer([4], index: 31, now: resumed) == [[3], [4]])
    }

    @Test func aGapAcceptsRestartedIndicesInsteadOfRejectingThemUntilWrap() {
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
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
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 1, now: start).isEmpty)
        let resumed = start.advanced(by: .milliseconds(201))
        #expect(j.offer([2], index: 50, now: resumed).isEmpty)
        #expect(j.offer([3], index: 51, now: resumed) == [[2], [3]])
    }

    @Test func aShortGapStillConcealsOneMissingUnitWithoutRefilling() {
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        #expect(j.offer([1], index: 1, now: start).isEmpty)
        #expect(j.offer([2], index: 2, now: start) == [[1], [2]])
        #expect(j.offer([4], index: 4, now: start.advanced(by: .milliseconds(100))) == [nil, [4]])
    }

    /// A packet carries copies of earlier units before its own: a lost one is played from its copy instead of concealed.
    @Test func aRepeatedUnitFillsOnlyAHole() {
        var j = ConsoleAudioJitter(startFrames: 2, maxFrames: 8)
        let start = ContinuousClock.now
        // Before playback a copy would fill the start depth with older sound
        #expect(j.offerRepeat([1], index: 9, now: start).isEmpty)
        #expect(j.offer([2], index: 10, now: start).isEmpty)
        #expect(j.offerRepeat([2], index: 10, now: start).isEmpty)
        #expect(j.offer([3], index: 11, now: start) == [[2], [3]])
        #expect(j.offerRepeat([3], index: 11, now: start).isEmpty)
        // 12 was lost; the packet of 13 brings it along
        #expect(j.offerRepeat([4], index: 12, now: start) == [[4]])
        #expect(j.offer([5], index: 13, now: start) == [[5]])
        // The late original is not played again
        #expect(j.offer([4], index: 12, now: start).isEmpty)
        #expect(j.takeCounters() == ConsoleAudioJitter.Counters(received: 4, late: 1, repaired: 1))
        // After a gap the buffer starts over, from new units only
        #expect(j.offerRepeat([9], index: 14, now: start.advanced(by: .milliseconds(300))).isEmpty)
        #expect(j.takeCounters() == ConsoleAudioJitter.Counters())
    }

    /// The audio diagnostic's counts: what came too late, what was concealed or jumped over and the restarts after a gap.
    @Test func countsWhatHappenedToTheUnits() {
        var j = ConsoleAudioJitter(startFrames: 1, maxFrames: 8)
        let start = ContinuousClock.now
        _ = j.offer([1], index: 1, now: start)
        _ = j.offer([3], index: 3, now: start)          // 2 concealed
        _ = j.offer([9], index: 9, now: start)          // 4…8 jumped over
        _ = j.offer([5], index: 5, now: start)          // too late
        var counters = j.takeCounters()
        #expect(counters == ConsoleAudioJitter.Counters(received: 4, late: 1, concealed: 1, skipped: 5, resets: 0))
        #expect(j.takeCounters() == ConsoleAudioJitter.Counters())
        _ = j.offer([2], index: 2, now: start.advanced(by: .milliseconds(201)))
        counters = j.takeCounters()
        #expect(counters.resets == 1)
        #expect(counters.late == 0)
    }
}
