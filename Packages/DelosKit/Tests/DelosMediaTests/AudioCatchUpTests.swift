import Foundation
import Testing
@testable import DelosMedia

/// ``AudioCatchUp`` in front of the real ring, between a network that delivers packets and an output that takes blocks of 4 ms,
/// on simulated clocks (`AudioCatchUpTest.kt` of DELOS for Android).
struct AudioCatchUpTests {
    /// The same stalls in every run.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state >> 33 }
    }

    private static let rate = 48000

    /// What a replay heard: the times the output ran dry, the lowest backlog per second, the packets changed and the sound.
    private struct Heard {
        var dry: [Double] = []
        var lowest: [Float]
        var changed = 0
        var reportedMs = 0
        var sound: [Float] = []
    }

    private static func replay(seconds: Int, packetMs: Int = 5, keepMs: Float = 10, wave: (Int) -> Double = music, arrival: (Double) -> Double) -> Heard {
        var catchUp = AudioCatchUp(keepMs: keepMs, rate: rate, channels: 1)
        let ring = AudioRing(channels: 1, capacityFrames: rate / 4, maxFrames: rate * 120 / 1000)
        let frames = rate * packetMs / 1000, block = rate * 4 / 1000
        var heard = Heard(lowest: [Float](repeating: .infinity, count: seconds)), packet = 0
        var out = [Float](repeating: 0, count: block)
        for read in 1...(seconds * rate / block) {
            let now = Double(read * block) / Double(rate)
            while arrival(Double(packet * packetMs) / 1000) <= now {
                var samples = (0..<frames).map { Float(wave(packet * frames + $0)) }
                let low = ring.takeLowestFrames()
                samples.withUnsafeMutableBufferPointer {
                    let played = catchUp.play($0, backlogMs: low.map { Float($0) * 1000 / Float(rate) }, ranDry: low == 0, nowMs: Int(now * 1000))
                    if played != frames { heard.changed += 1 }
                    ring.write(UnsafeBufferPointer(rebasing: $0.prefix(played)))
                }
                heard.reportedMs += catchUp.takeFinishedMs()
                packet += 1
            }
            let before = ring.health.underruns
            let count = out.withUnsafeMutableBufferPointer { ring.read(into: $0) }
            heard.sound += out.prefix(count)
            if ring.health.underruns > before { heard.dry.append(now) }
            let second = min(seconds - 1, Int(now))
            heard.lowest[second] = min(heard.lowest[second], Float(ring.queuedFrames) * 1000 / Float(rate))
        }
        return heard
    }

    /// A chord with a bass note, about -12 dB.
    private static func music(_ i: Int) -> Double {
        let t = 2 * Double.pi * Double(i) / Double(rate)
        return 0.09 * sin(110 * t) + 0.08 * sin(440 * t) + 0.05 * sin(1320 * t)
    }

    /// All packets of a stall from `start` on, `length` seconds long, arrive at its end.
    private static func stall(_ sent: Double, _ start: Double, _ length: Double) -> Double {
        sent >= start && sent <= start + length ? start + length : sent
    }

    @Test func anEightyMillisecondStallIsCaughtUpWithinAboutFiveSecondsWithoutAGap() {
        let heard = Self.replay(seconds: 20) { Self.stall($0 + 0.006, 5, 0.08) }
        #expect(heard.dry.allSatisfy { $0 < 0.1 || (5...5.09).contains($0) }, "\(heard.dry)")
        #expect(heard.lowest[6] > 50)
        #expect((40...80).contains(heard.reportedMs), "\(heard.reportedMs)")
        #expect(heard.lowest[11...].allSatisfy { (5...20).contains($0) }, "\(heard.lowest)")
    }

    @Test func aCleanStreamIsNeverTouched() {
        #expect(Self.replay(seconds: 30) { $0 }.changed == 0)
        // Up to 8 ms of jitter, the same every time
        #expect(Self.replay(seconds: 30) { $0 + 0.008 * abs(sin($0 * 977)) }.changed == 0)
    }

    /// A network that stalls again and again needs the backlog: a few tries, then the stream keeps it for good.
    @Test(arguments: [4.0, 10, 25])
    func regularStallsKeepTheirBacklog(period: Double) {
        let heard = Self.replay(seconds: 300) { sent in
            let since = (sent + 0.006).truncatingRemainder(dividingBy: period)
            return sent > period && since < 0.06 ? sent + 0.006 - since + 0.06 : sent + 0.006
        }
        var gaps: [Double] = []
        for time in heard.dry where time > 1 && time - (gaps.last ?? 0) > 0.1 { gaps.append(time) }
        #expect(gaps.count <= 4, "\(gaps)")
    }

    @Test func theChosenConsoleBufferStays() {
        // Six frames of 10 ms are kept: 60 ms are nothing to catch up with
        #expect(Self.replay(seconds: 20, packetMs: 10, keepMs: 60) { Self.stall($0, 5, 0.06) }.changed == 0)
        let heard = Self.replay(seconds: 20, packetMs: 10, keepMs: 20) { Self.stall($0, 5, 0.08) }
        #expect(heard.changed > 0)
        #expect(heard.lowest.suffix(8).allSatisfy { (14...30).contains($0) }, "\(heard.lowest)")
        #expect(heard.dry.allSatisfy { $0 < 5.1 })
    }

    /// A cut leaves neither a click nor another pitch: no step larger than the tone's own, and the same number of periods a second.
    @Test(arguments: [110.0, 440, 1000, 3000])
    func aCutIsNotHeardInATone(tone: Double) {
        let step = 2 * Double.pi * tone / Double(Self.rate)
        let sound = Self.replay(seconds: 12, wave: { 0.25 * sin(step * Double($0)) }) { Self.stall($0, 2, 0.08) }.sound.dropFirst(Self.rate * 3)
        let pairs = zip(sound, sound.dropFirst())
        #expect(pairs.reduce(0) { max($0, abs($1.1 - $1.0)) } <= Float(0.25 * step * 1.25 + 0.006))
        guard tone >= 440 else { return } // A period longer than a cut: the bass moves by part of a period, smoothly
        let periods = pairs.count { $0 < 0 && $1 >= 0 }
        #expect(abs(Double(periods) - tone * Double(sound.count) / Double(Self.rate)) <= tone * 0.02 + 2)
    }

    @Test func everyChannelIsCutAtTheSamePlace() throws {
        var packet = (0..<960).map { Float($0 % 2 == 0 ? 0.2 : -0.2) }
        try packet.withUnsafeMutableBufferPointer { samples in
            let cut = try #require(AudioCut.find(in: samples, rate: Self.rate, channels: 2, mostMs: 40))
            #expect((96...240).contains(cut.frames))
            let frames = cut.apply(to: samples, channels: 2)
            #expect(frames == 480 - cut.frames)
            for i in 0..<(frames * 2) { #expect(abs(samples[i] - (i % 2 == 0 ? 0.2 : -0.2)) < 0.0001) }
            // Nothing under 2 ms is worth a cut, and a packet can be too short for one
            #expect(AudioCut.find(in: samples, rate: Self.rate, channels: 2, mostMs: 1.5) == nil)
            #expect(AudioCut.find(in: UnsafeMutableBufferPointer(rebasing: samples.prefix(300)), rate: Self.rate, channels: 2, mostMs: 40) == nil)
        }
    }

    /// A console on Wi-Fi that holds everything back for 82 ms every one to two seconds, with a calm stretch now and then (owner, 2026-12-30): its
    /// units of 20 ms through the jitter buffer, the catch-up and the ring as `AudioOutput` limits it. `held`: whether the console says what the ring
    /// may hold. Returns the gaps heard, the milliseconds cut away and the lowest backlog per second.
    private static func console(seconds: Int, held: Bool, stalls until: Double) -> (gaps: [Double], cut: [Double], lowest: [Float]) {
        let unit = 20, block = rate * 5 / 1000, start = ContinuousClock.now
        var random = Seeded(state: 7)
        var stalls: [Double] = [], at = 1.0
        while at < until {
            stalls.append(at)
            at += stalls.count % 6 == 0 ? 3 : Double(1000 + random.next() % 1000) / 1000
        }
        var jitter = ConsoleAudioJitter(startFrames: 1, maxFrames: 6)
        let limit = AudioIOBuffer.short.ringFrames(sampleRate: rate, held: held ? jitter.heldMs(frameMs: unit) : 0)
        let ring = AudioRing(channels: 1, capacityFrames: rate / 4, maxFrames: limit)
        var catchUp = AudioCatchUp(keepMs: 20, rate: rate, channels: 1)
        var gaps: [Double] = [], cut: [Double] = [], lowest = [Float](repeating: .infinity, count: seconds), packet = 0
        var out = [Float](repeating: 0, count: block)
        for read in 1...(seconds * rate / block) {
            let now = Double(read * block) / Double(rate)
            while true {
                let sent = Double(packet * unit) / 1000
                guard stalls.reduce(sent, { stall($0, $1, 0.082) }) <= now else { break }
                for _ in jitter.offer([1], index: packet, now: start + .milliseconds(Int(now * 1000))) {
                    var samples = (0..<(rate * unit / 1000)).map { Float(music(packet * rate * unit / 1000 + $0)) }
                    let low = ring.takeLowestFrames()
                    samples.withUnsafeMutableBufferPointer {
                        let played = catchUp.play($0, backlogMs: low.map { Float($0) * 1000 / Float(rate) }, ranDry: low == 0, nowMs: Int(now * 1000))
                        ring.write(UnsafeBufferPointer(rebasing: $0.prefix(played)))
                    }
                }
                packet += 1
            }
            let before = ring.health
            out.withUnsafeMutableBufferPointer { _ = ring.read(into: $0) }
            if ring.health.underruns > before.underruns, now - (gaps.last ?? -1) > 0.1 { gaps.append(now) }
            if ring.health.staleFrames > before.staleFrames { cut.append(now) }
            let second = min(seconds - 1, Int(now))
            lowest[second] = min(lowest[second], Float(ring.queuedFrames) * 1000 / Float(rate))
        }
        return (gaps, cut, lowest)
    }

    @Test func aConsolesStallsAreHeardOnlyUntilTheRingHasRoomForThem() {
        let before = Self.console(seconds: 120, held: false, stalls: 120)
        #expect(before.gaps.count > 60 && before.cut.count > 60, "60 ms cut every burst, and the next stall was heard again")
        let heard = Self.console(seconds: 120, held: true, stalls: 120)
        #expect(heard.gaps.count <= 4 && heard.gaps.allSatisfy { $0 < 60 }, "\(heard.gaps)")
        #expect(heard.cut.isEmpty, "\(heard.cut)")
    }

    /// Once the network is calm the sound is as early again as the chosen buffer has it.
    @Test func aConsolesSoundComesBackToTheChosenBufferInACalmNetwork() {
        let heard = Self.console(seconds: 60, held: true, stalls: 3)
        #expect(heard.cut.isEmpty && heard.gaps.allSatisfy { $0 < 3.2 }, "\(heard.gaps)")
        #expect(heard.lowest[4] > 45, "\(heard.lowest)")
        #expect(heard.lowest.suffix(20).allSatisfy { (5...35).contains($0) }, "\(heard.lowest)")
    }

    /// PC streams keep their 60 ms, and what a console holds stays when the I/O buffer is raised.
    @Test func whatAConsoleHoldsIsOnTopOfEveryBlock() {
        for buffer in [AudioIOBuffer.short, .medium, .long] {
            #expect(buffer.ringFrames(sampleRate: 48_000) == (55 + buffer.rawValue) * 48)
            #expect(buffer.ringFrames(sampleRate: 48_000, held: 140) == (140 + buffer.rawValue) * 48)
            #expect(buffer.ringFrames(sampleRate: 48_000, held: 40) == buffer.ringFrames(sampleRate: 48_000), "never less than a PC's")
        }
    }
}
