import Foundation
import Testing
@testable import DelosMedia

/// A 5.1 stream's packets arriving over a network with jitter and a stall every few seconds, replayed on simulated clocks through
/// the two ways its sound is timed (DELOS-apple#104): ``AudioRing`` under the engine (HDMI with every channel) and
/// ``AudioTimeline`` under the system renderer (spatial headphones). Counts what is heard: gaps and dropped sound.
@Suite struct AudioJitterReplayTests {
    static let sampleRate = 48000
    static let seconds = 120.0

    /// When each packet of [packet] ms reaches the decoder, seconds: up to [jitter] ms late, and all packets of a stall of 30 to
    /// 60 ms together at its end, one stall every 4 s. The same sequence every time.
    private static func arrivals(packet: Double, jitter: Double) -> [Double] {
        var state: UInt64 = 7
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(1 << 31)
        }
        var times: [Double] = [], nextStall = 4.0, stallEnd = 0.0
        for index in 0..<Int(seconds * 1000 / packet) {
            let sent = Double(index) * packet / 1000
            if sent >= nextStall {
                stallEnd = sent + (30 + 30 * random()) / 1000
                nextStall += 4
            }
            times.append(max(sent + jitter * random() / 1000, stallEnd, times.last ?? 0))
        }
        return times
    }

    /// The gaps and drops in the first and the second half of a replay.
    struct Heard: Equatable {
        var gaps = [0, 0], drops = [0, 0]
    }

    private static func half(_ time: Double) -> Int { time < seconds / 2 ? 0 : 1 }

    private static func replayRing(packet: Double, jitter: Double, block: Int) -> Heard {
        let ring = AudioRing(channels: 6, capacityFrames: sampleRate / 4, maxFrames: sampleRate * 60 / 1000)
        let arrivals = arrivals(packet: packet, jitter: jitter)
        let samples = [Float](repeating: 0.5, count: Int(packet) * sampleRate / 1000 * 6)
        var out = [Float](repeating: 0, count: block * 6), heard = Heard(), next = 0
        for read in 1...(Int(seconds) * sampleRate / block) {
            let time = Double(read * block) / Double(sampleRate), before = ring.health
            while next < arrivals.count, arrivals[next] <= time {
                samples.withUnsafeBufferPointer { ring.write($0) }
                next += 1
            }
            out.withUnsafeMutableBufferPointer { _ = ring.read(into: $0) }
            if ring.health.underruns > before.underruns { heard.gaps[half(time)] += 1 }
            if ring.health.staleFrames > before.staleFrames { heard.drops[half(time)] += 1 }
        }
        return heard
    }

    private static func replayTimeline(packet: Double, jitter: Double, latency: Double) -> Heard {
        var timeline = AudioTimeline(sampleRate: sampleRate, latencyMilliseconds: latency)
        let arrivals = arrivals(packet: packet, jitter: jitter)
        let frames = Int(packet) * sampleRate / 1000
        var heard = Heard(), end: Int64?
        for time in arrivals {
            let placement = timeline.place(frames: frames, now: Int64((time - arrivals[0]) * Double(sampleRate)))
            guard case .play(let at, _) = placement else {
                heard.drops[half(time)] += 1
                continue
            }
            // Blocks follow one another without a gap or an overlap, or the time line says it made one
            if let end, at != end { heard.gaps[half(time)] += 1 }
            end = at + Int64(frames)
        }
        #expect(timeline.underruns == heard.gaps[0] + heard.gaps[1])
        return heard
    }

    /// The time line takes the first stall longer than its margin as one gap and has room for every later one: nothing is dropped.
    @Test(arguments: [5.0, 10.0], [3.0, 15.0])
    func theTimeLineAbsorbsStallsAfterOneGap(packet: Double, jitter: Double) {
        for latency in [10.0, 100.0] {
            #expect(Self.replayTimeline(packet: packet, jitter: jitter, latency: latency) == Heard(gaps: [1, 0], drops: [0, 0]))
        }
    }

    /// The ring fills up to the longest stall by its first gaps, then plays on through the stalls: with the 5 ms output blocks the
    /// session is asked for and the core's 5 ms packets nothing is heard any more.
    @Test(arguments: [3.0, 15.0])
    func theRingAbsorbsStallsOnceItHasFilled(jitter: Double) {
        let heard = Self.replayRing(packet: 5, jitter: jitter, block: 240)
        #expect(heard.gaps[0] > 0)
        #expect(heard.gaps[1] == 0)
        #expect(heard.drops == [0, 0])
    }
}

/// The engine's health line (``EngineAudioHealth``).
@Suite struct EngineAudioHealthTests {
    @Test func theLineHasWhatHappenedSinceTheLastOne() {
        var health = EngineAudioHealth()
        func line(_ second: UInt64, units: Int, callbacks: Int, _ counts: (Int, Int, Int)) -> String? {
            health.line(at: second * 1_000_000_000, channels: 6, sampleRate: 48000, activity: (units, 0, 0, callbacks), health: counts, queuedFrames: 960)
        }
        #expect(line(100, units: 500, callbacks: 100, (3, 480, 0)) == nil)
        #expect(line(105, units: 1500, callbacks: 1100, (3, 480, 0)) == nil)
        #expect(line(110, units: 2480, callbacks: 2100, (5, 1440, 240))
            == "Engine audio 10 s: channels=6 packets=1980 underruns=2 dropped-stale-ms=20 dropped-full-ms=5 queued-ms=20.0 block-ms=5.0")
        // A stopped engine renders nothing: no line, and the next one starts from there
        #expect(line(120, units: 4480, callbacks: 2100, (5, 1440, 240)) == nil)
        #expect(line(130, units: 6480, callbacks: 2350, (6, 1440, 240))
            == "Engine audio 10 s: channels=6 packets=2000 underruns=1 dropped-stale-ms=0 dropped-full-ms=0 queued-ms=20.0 block-ms=40.0")
    }
}

/// The longer I/O buffer of an output that misses cycles (``AudioIOWatch``, DELOS-apple#104).
@Suite struct AudioIOWatchTests {
    /// The checks a second apart in which [shares] of the sound were asked for that call for a longer buffer.
    private func raised(_ shares: [Double]) -> [Int] {
        var watch = AudioIOWatch()
        var frames = 0
        _ = watch.misses(at: 1_000_000_000, askedFrames: 1, sampleRate: 48_000)
        return shares.enumerated().compactMap { index, share in
            frames += Int(share * 48_000)
            return watch.misses(at: UInt64(index + 2) * 1_000_000_000, askedFrames: frames + 1, sampleRate: 48_000) ? index : nil
        }
    }

    @Test func aQuarterOfTheCyclesMissedForTwoSecondsRaisesTheBuffer() {
        #expect(raised([0.77, 0.77]) == [1])
        #expect(raised([0.77, 0.77, 0.77, 0.77]) == [1, 3])
    }

    @Test func aSteadyOutputOneBadSecondAndAPauseDoNot() {
        #expect(raised([1, 1, 0.99, 1.01]).isEmpty)
        #expect(raised([1, 0.6, 1, 0.6, 1]).isEmpty)
        #expect(raised([0.6, 0, 0.6, 1]).isEmpty)
    }

    @Test func aLongerBufferKeepsTheRoomForJitter() {
        #expect(AudioIOBuffer.short.longer == .medium && AudioIOBuffer.medium.longer == .long && AudioIOBuffer.long.longer == nil)
        #expect(AudioIOBuffer.short.ringFrames(sampleRate: 48_000) == 2_880)
        for buffer in [AudioIOBuffer.short, .medium, .long] {
            #expect(buffer.ringFrames(sampleRate: 48_000) - buffer.rawValue * 48 == 55 * 48)
        }
    }

    @Test func aRingToldToKeepMoreSkipsOnlyWhatIsBeyondIt() {
        let ring = AudioRing(channels: 1, capacityFrames: 100, maxFrames: 10)
        ring.keep(frames: 20)
        [Float](repeating: 1, count: 25).withUnsafeBufferPointer { ring.write($0) }
        var out = [Float](repeating: 0, count: 5)
        _ = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
        #expect(ring.health.staleFrames == 5 && ring.queuedFrames == 15)
    }
}
