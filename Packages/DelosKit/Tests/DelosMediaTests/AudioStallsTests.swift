@testable import DelosMedia
import Testing

struct AudioStallsTests {
    /// Packets of 5 ms for `seconds`, with a pause of `pauseMs` at the end of every second while `paused`; its packets come at once after it.
    private func run(_ stalls: inout AudioStalls, from start: Int, seconds: Int, pauseMs: Int) {
        for second in 0..<seconds {
            for ms in stride(from: 0, to: 1000, by: 5) {
                let came = pauseMs > 5 && ms >= 1000 - pauseMs ? 995 : ms
                _ = stalls.packet(nowMs: start + second * 1000 + came)
            }
        }
    }

    @Test func pausesThatRepeatAreCoveredUntilTheyStop() {
        var stalls = AudioStalls()
        run(&stalls, from: 0, seconds: 2, pauseMs: 110)
        #expect(stalls.reserveMs == 0)
        run(&stalls, from: 2_000, seconds: 3, pauseMs: 110)
        #expect((110...125).contains(stalls.reserveMs) && !stalls.isRegular)
        run(&stalls, from: 5_000, seconds: 2, pauseMs: 110)
        #expect(stalls.isRegular)
        run(&stalls, from: 7_000, seconds: 20, pauseMs: 0)
        #expect(stalls.reserveMs > 0)
        run(&stalls, from: 27_000, seconds: 15, pauseMs: 0)
        #expect(stalls.reserveMs == 0)
    }

    @Test(arguments: [0, 25, 400]) func aSteadyNetworkAndOutagesKeepNoSoundBack(_ pause: Int) {
        var stalls = AudioStalls()
        run(&stalls, from: 0, seconds: 20, pauseMs: pause)
        #expect(stalls.reserveMs == 0)
    }

    /// The sound of a stream with a pause of 110 ms each second, through the real ring: gaps are heard only until the reserve is there.
    @Test func theRingPlaysThroughRepeatedPauses() {
        func gaps(reserve: Bool) -> Int {
            let ring = AudioRing(channels: 1, capacityFrames: 12_000, maxFrames: 60 * 48)
            var stalls = AudioStalls()
            let packet = [Float](repeating: 0.5, count: 240)
            var block = [Float](repeating: 0, count: 240)
            var before = 0
            for step in 0..<4_000 {
                let inSecond = step % 200
                let packets = inSecond < 178 ? 1 : inSecond == 199 ? 22 : 0
                for _ in 0..<packets {
                    if stalls.packet(nowMs: step * 5), reserve { ring.keep(frames: (stalls.reserveMs + 25) * 48) }
                    packet.withUnsafeBufferPointer { ring.write($0) }
                }
                block.withUnsafeMutableBufferPointer { _ = ring.read(into: $0) }
                if step == 1_000 { before = ring.health.underruns }
            }
            return ring.health.underruns - before
        }
        #expect(gaps(reserve: false) > 100)
        #expect(gaps(reserve: true) == 0)
    }
}
