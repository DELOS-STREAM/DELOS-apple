import Foundation
import Testing
@testable import DelosInput

/// DualSense haptics as Kishi V3 Pro XL Sensa HD frames: synthetic 6 kHz units through ``SensaAnalyser`` and
/// ``RazerHapticsStream``.
struct SensaAnalyserTests {
    /// Builds stereo units from a per-sample function: by default 6 kHz units of 90 frames (15 ms, as a PS5 sends them).
    private struct Signal {
        var rate = SensaAnalyser.inputRate
        var framesPerUnit = 90
        var sample = 0
        mutating func units(_ count: Int, _ value: (Double) -> (Double, Double)) -> [[UInt8]] {
            (0..<count).map { _ in
                var pcm = [UInt8]()
                pcm.reserveCapacity(framesPerUnit * 4)
                for _ in 0..<framesPerUnit {
                    let (left, right) = value(Double(sample) / rate)
                    for v in [left, right] {
                        let s = UInt16(bitPattern: Int16(max(-32768, min(32767, v.rounded()))))
                        pcm.append(UInt8(s & 0xFF))
                        pcm.append(UInt8(s >> 8))
                    }
                    sample += 1
                }
                return pcm
            }
        }
    }

    private static func sine(_ hertz: Double, _ amplitude: Double) -> (Double) -> Double {
        { t in amplitude * sin(2 * Double.pi * hertz * t) }
    }

    /// Plays [units] two per frame, as a 30 ms tick takes them; returns every frame.
    private static func play(_ analyser: SensaAnalyser, _ units: [[UInt8]]) -> [SensaFrame] {
        stride(from: 0, to: units.count, by: 2).map { i in
            units[i..<min(units.count, i + 2)].forEach { analyser.feed($0) }
            return analyser.nextFrame()
        }
    }

    @Test(arguments: [50.0, 80, 105, 130, 180, 250, 300, 380])
    func aSineFindsItsFrequencyIndex(hertz: Double) {
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frames = Self.play(analyser, signal.units(12) { t in (Self.sine(hertz, 8000)(t), Self.sine(hertz, 6000)(t)) })
        let expected = RazerHaptics.frequencyIndex(hertz: hertz)
        for frame in frames.suffix(2) {
            for pair in frame.left + frame.right {
                #expect(abs(pair.frequency - expected) <= 1, "\(hertz) Hz gave index \(pair.frequency), expected \(expected)")
                #expect(pair.amplitude > 0)
            }
        }
    }

    @Test func theIndexFormulaIsTheMeasuredOne() {
        #expect(RazerHaptics.frequencyIndex(hertz: 29.49) == 0)
        #expect(RazerHaptics.frequencyIndex(hertz: 59) == 10)
        #expect(RazerHaptics.frequencyIndex(hertz: 303) == 94)
        #expect(RazerHaptics.frequencyIndex(hertz: 399.3) == 127)
        #expect(RazerHaptics.frequencyIndex(hertz: 1000) == 127)
        #expect(RazerHaptics.frequencyIndex(hertz: 10) == 0)
        #expect(abs(RazerHaptics.hertz(index: 64) - 215.9) < 0.1)
    }

    @Test func theAmplitudeCurveUsesFourToFortyAndCompressesTheTop() {
        #expect(RazerHaptics.amplitudeCode(level: 0) == 0)
        #expect(RazerHaptics.amplitudeCode(level: 0.001) == 4)
        #expect(RazerHaptics.amplitudeCode(level: 0.85) == 40)
        #expect(RazerHaptics.amplitudeCode(level: 1) == 63)
        #expect(RazerHaptics.amplitudeCode(level: 2) == 63)
        let codes = stride(from: 0.05, through: 1, by: 0.05).map { RazerHaptics.amplitudeCode(level: $0) }
        #expect(codes == codes.sorted())
    }

    @Test func theEnvelopeFollowsEachKeyframe() {
        // 7.5 ms steps of a 100 Hz tone rising 2000, 4000, 6000, 8000 in every 30 ms
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frames = Self.play(analyser, signal.units(16) { t in
            let step = Int((t * 1000 / 7.5).rounded(.down)) % 4
            let level = Self.sine(100, Double(step + 1) * 2000)(t)
            return (level, level)
        })
        for frame in frames.suffix(4) {
            let amplitudes = frame.left.map(\.amplitude)
            #expect(amplitudes == amplitudes.sorted() && Set(amplitudes).count == 4, "\(amplitudes)")
        }
    }

    @Test func pulsesInsideAFrameStayPulses() {
        // On for 7.5 ms, off for 7.5 ms: keyframes 1 and 3 vibrate, 2 and 4 are silent
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frames = Self.play(analyser, signal.units(16) { t in
            let on = Int((t * 1000 / 7.5).rounded(.down)) % 2 == 0
            let level = on ? Self.sine(130, 8000)(t) : 0
            return (level, 0)
        })
        for frame in frames.suffix(4) {
            #expect(frame.left[0].amplitude > 0 && frame.left[2].amplitude > 0)
            #expect(frame.left[1].amplitude == 0 && frame.left[3].amplitude == 0)
            #expect(frame.right.allSatisfy { $0.amplitude == 0 })
        }
    }

    @Test func anOnsetKicksAtTheStrongestLowPoint() {
        let analyser = SensaAnalyser()
        var signal = Signal()
        _ = Self.play(analyser, signal.units(8) { _ in (0, 0) })
        let frame = Self.play(analyser, signal.units(2) { t in (Self.sine(300, 4000)(t), 0) })[0]
        let kick = RazerHaptics.frequencyIndex(hertz: SensaResponse.microphone.strongest(channel: 0, from: 40, to: 160))
        #expect(frame.left[0].frequency == kick)
        #expect(frame.left[0].amplitude > frame.left[3].amplitude)
    }

    @Test func silenceAndFaintNoiseAreGated() {
        let analyser = SensaAnalyser()
        var signal = Signal()
        for unit in signal.units(4, { _ in (0, 0) }) { #expect(!analyser.feed(unit)) }
        #expect(!analyser.nextFrame().audible)
        // Under 1 % of full level
        for unit in signal.units(4, { t in (Self.sine(100, 60)(t), 0) }) { #expect(!analyser.feed(unit)) }
        #expect(!analyser.nextFrame().audible)
        #expect(!analyser.nextFrame().audible)
        #expect(analyser.isIdle)
    }

    @Test func unitsThatStopFadeOutWithinTwoFrames() {
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frames = Self.play(analyser, signal.units(6) { t in (Self.sine(60, 8000)(t), 0) })
        #expect(frames.allSatisfy { $0.audible })
        // No more units: two frames hold the last level, fading, then silence
        let held = analyser.nextFrame()
        #expect(held.audible)
        #expect(held.left[3].amplitude < held.left[0].amplitude)
        _ = analyser.nextFrame()
        #expect(!analyser.nextFrame().audible)
        #expect(analyser.isIdle)
    }

    @Test func theStrengthScalesAndZeroSilences() {
        func amplitudes(_ strength: Int) -> [Int] {
            let analyser = SensaAnalyser()
            analyser.strength = strength
            var signal = Signal()
            return Self.play(analyser, signal.units(8) { t in (Self.sine(80, 4000)(t), 0) }).last!.left.map(\.amplitude)
        }
        let full = amplitudes(100), half = amplitudes(50)
        #expect(zip(full, half).allSatisfy { $0 > $1 && $1 > 0 })
        #expect(amplitudes(0).allSatisfy { $0 == 0 })
    }

    @Test func everyFramePassesTheIpadDriversValidator() {
        let analyser = SensaAnalyser()
        var signal = Signal()
        var random = SystemRandomNumberGenerator()
        let units = signal.units(60) { t in
            (Self.sine(70 + 300 * t, 9000)(t) + Double(Int.random(in: -3000...3000, using: &random)),
             Self.sine(250, 20000 * sin(t * 7))(t))
        }
        for frame in Self.play(analyser, units) {
            #expect(Self.isStreamFrame(RazerHaptics.report(left: frame.left, right: frame.right)))
            #expect(Self.decode(frame.twoBandReport)?.allSatisfy { $0.count == 2 } == true)
        }
        // Out-of-range keyframes are clamped, missing ones silent
        #expect(Self.isStreamFrame(RazerHaptics.report(left: [RazerPair(amplitude: 99, frequency: 300)],
                                                       right: [RazerPair(amplitude: -1, frequency: -5)])))
        #expect(Self.isStreamFrame(RazerHaptics.silentReport()))
    }

    @Test func keyframesAreWrittenInOrder() {
        let pairs = [RazerPair(amplitude: 63, frequency: 10), RazerPair(amplitude: 0, frequency: 35),
                     RazerPair(amplitude: 32, frequency: 94), RazerPair(amplitude: 1, frequency: 127)]
        let report = RazerHaptics.report(left: pairs, right: pairs.reversed())
        var reader = BitReader(bytes: Array(report[5..<20]))
        #expect(reader.read(7) == 30)
        for channel in [pairs, pairs.reversed()] {
            #expect(reader.read(1) == 1)
            for pair in channel {
                #expect(reader.read(6) == pair.amplitude)
                #expect(reader.read(7) == pair.frequency)
            }
            #expect(reader.read(2) == 0)
        }
    }

    @Test func theDeepBodyPlaysUnderTheDetailAsASecondBand() {
        // A 300 Hz tone has no low content: the detail keeps 300 Hz, the body plays at the channel's strongest low point
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frame = Self.play(analyser, signal.units(8) { t in (Self.sine(300, 8000)(t), Self.sine(300, 8000)(t)) }).last!
        let bands = Self.decode(frame.twoBandReport)!
        let detail = RazerHaptics.frequencyIndex(hertz: 300)
        let low = RazerHaptics.frequencyIndex(hertz: 95)
        for channel in bands {
            #expect(channel[0].allSatisfy { abs($0.frequency - detail) <= 1 && $0.amplitude > 0 })
            #expect(channel[1].allSatisfy { $0.frequency <= low && $0.amplitude > 0 })
            // Under the detail, not over it
            #expect(zip(channel[0], channel[1]).allSatisfy { $0.amplitude >= $1.amplitude })
        }
    }

    @Test func lowContentGivesTheBodyItsOwnPitch() {
        let analyser = SensaAnalyser()
        var signal = Signal()
        let frame = Self.play(analyser, signal.units(8) { t in
            (6000 * sin(2 * Double.pi * 300 * t) + 5000 * sin(2 * Double.pi * 70 * t), 0)
        }).last!
        #expect(frame.leftBody.allSatisfy { abs($0.frequency - RazerHaptics.frequencyIndex(hertz: 70)) <= 2 && $0.amplitude > 0 })
        #expect(frame.left.allSatisfy { abs($0.frequency - RazerHaptics.frequencyIndex(hertz: 300)) <= 1 })
        #expect(frame.rightBody.allSatisfy { $0.amplitude == 0 })
    }

    @Test func theDriverTakesOneOrTwoBandsAndNothingElse() {
        let pairs = [RazerPair](repeating: RazerPair(amplitude: 20, frequency: 40), count: 4)
        #expect(Self.isStreamFrame(RazerHaptics.report(leftBands: [pairs, pairs], rightBands: [pairs])))
        #expect(Self.isStreamFrame(RazerHaptics.report(leftBands: [pairs, pairs], rightBands: [pairs, pairs])))
        #expect(!Self.isStreamFrame(RazerHaptics.report(leftBands: [pairs, pairs, pairs], rightBands: [pairs])))
        var wrongLength = RazerHaptics.report(leftBands: [pairs, pairs], rightBands: [pairs, pairs])
        wrongLength[1] = 0x13
        #expect(!Self.isStreamFrame(wrongLength))
        var transient = RazerHaptics.report(left: pairs, right: pairs)
        transient[19] |= 0x08 // the right channel's transients bit: bit 116 of the frame (7 + 2 × 55 - 1)
        #expect(!Self.isStreamFrame(transient))
    }

    /// A PC's Vibepollo units (48 kHz, 240 frames every 5 ms) play as the same keyframes as a console's 6 kHz units.
    @Test(arguments: [60.0, 130, 300])
    func aPcsFortyEightKilohertzUnitsPlayAsAConsolesDo(hertz: Double) {
        func lastFrame(_ signal: Signal, unitsPerFrame: Int) -> SensaFrame {
            let analyser = SensaAnalyser()
            var signal = signal
            let rate = Int(signal.rate)
            var frame = analyser.nextFrame()
            for _ in 0..<6 {
                signal.units(unitsPerFrame) { t in (Self.sine(hertz, 8000)(t), 0) }.forEach { analyser.feed($0, sampleRate: rate) }
                frame = analyser.nextFrame()
            }
            return frame
        }
        let console = lastFrame(Signal(), unitsPerFrame: 2)
        let pc = lastFrame(Signal(rate: 48000, framesPerUnit: 240), unitsPerFrame: 6)
        let expected = RazerHaptics.frequencyIndex(hertz: hertz)
        #expect(pc.left.allSatisfy { abs($0.frequency - expected) <= 1 && $0.amplitude > 0 })
        #expect(zip(pc.left, console.left).allSatisfy { abs($0.amplitude - $1.amplitude) <= 2 })
        #expect(pc.right.allSatisfy { $0.amplitude == 0 })
    }

    // MARK: The stream

    private final class FakeTransport: RazerHapticsTransport, @unchecked Sendable {
        var sent: [[UInt8]] = []
        var ticking = false
        func send(_ report: [UInt8]) -> Bool { sent.append(report); return true }
        func startTicks() { ticking = true }
        func stopTicks() { ticking = false }
        func silent() {}
        func answering(after unanswered: Int) {}
        func dead() {}
    }

    @Test func aWaveformStreamsFramesAndStopsWithOneSilentFrame() {
        let transport = FakeTransport()
        let stream = RazerHapticsStream(transport: transport)
        var signal = Signal()
        // Silent units send nothing
        for unit in signal.units(4, { _ in (0, 0) }) { stream.playWaveform(unit, sampleRate: 6000, strength: 100) }
        #expect(transport.sent.isEmpty && !transport.ticking)
        let units = signal.units(8) { t in (Self.sine(60, 8000)(t), Self.sine(300, 8000)(t)) }
        for pair in stride(from: 0, to: units.count, by: 2) {
            stream.playWaveform(units[pair], sampleRate: 6000, strength: 100)
            stream.playWaveform(units[pair + 1], sampleRate: 6000, strength: 100)
            if transport.ticking { stream.tick() }
        }
        #expect(transport.ticking)
        let playing = transport.sent.count
        #expect(playing >= 4)
        #expect(transport.sent.allSatisfy { Self.isStreamFrame($0) && $0 != RazerHaptics.silentReport() })
        // Units stop: the held level fades, then one silent frame and no more ticks
        for _ in 0..<4 where transport.ticking { stream.tick() }
        #expect(!transport.ticking)
        #expect(transport.sent.last == RazerHaptics.silentReport())
        #expect(transport.sent.count <= playing + 3)
        let count = transport.sent.count
        stream.tick()
        for unit in signal.units(2, { _ in (0, 0) }) { stream.playWaveform(unit, sampleRate: 6000, strength: 100) }
        #expect(transport.sent.count == count)
    }

    @Test func levelsZeroDoNotCutAPlayingWaveform() {
        let transport = FakeTransport()
        let stream = RazerHapticsStream(transport: transport)
        var signal = Signal()
        for unit in signal.units(2, { t in (Self.sine(100, 8000)(t), 0) }) { stream.playWaveform(unit, sampleRate: 6000, strength: 100) }
        stream.setLevels(left: 0, right: 0)
        #expect(transport.ticking)
        #expect(transport.sent.last != RazerHaptics.silentReport())
    }

    @Test func bothKishisHaveSensa() {
        #expect(RazerHaptics.hasSensa(productCategory: "Razer Kishi V3 Pro XL", vendorName: nil))
        #expect(RazerHaptics.hasSensa(productCategory: "Razer Kishi V3 Pro", vendorName: "Razer Kishi V3 Pro"))
        #expect(!RazerHaptics.hasSensa(productCategory: "Razer Kishi V3", vendorName: "Razer Kishi V3"))
        #expect(!RazerHaptics.hasSensa(productCategory: "DualSense Wireless Controller", vendorName: "DualSense"))
    }

    @Test func theResponseTableInterpolatesAndCapsItsGain() {
        let response = SensaResponse(channels: [[.init(50, 0), .init(200, -12)], [.init(50, -6)]], weight: 1, maxGain: 2)
        #expect(response.decibels(channel: 0, hertz: 100) == -6)
        #expect(response.decibels(channel: 0, hertz: 20) == 0)
        #expect(response.decibels(channel: 0, hertz: 400) == -12)
        #expect(abs(response.gain(channel: 1, hertz: 80) - pow(10, 6.0 / 20)) < 1e-9)
        #expect(response.gain(channel: 0, hertz: 400) == 2)
        #expect(response.gain(channel: 0, hertz: 50) == 1)
    }

    // MARK: The driver's rules

    private struct BitReader {
        let bytes: [UInt8]
        var bit = 0
        mutating func read(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count {
                value = value << 1 | Int(bytes[bit / 8] >> (7 - bit % 8) & 1)
                bit += 1
            }
            return value
        }
    }

    /// `isStreamFrame` of the iPad's driver (Driver/KishiDriver.cpp): 64 bytes, the stream header with a length byte that
    /// counts the frame's bytes, duration 30, per channel one or two bands of four pairs, no transients, zeros after.
    private static func isStreamFrame(_ report: [UInt8]) -> Bool { decode(report) != nil }

    /// The bands of each channel of a frame the driver accepts, nil when it refuses it.
    static func decode(_ report: [UInt8]) -> [[[RazerPair]]]? {
        guard report.count == 64, report[0] == 0x02, Array(report[2..<5]) == [0x00, 0x01, 0x0E] else { return nil }
        var reader = BitReader(bytes: Array(report[5...]))
        guard reader.read(7) == 30 else { return nil }
        var channels: [[[RazerPair]]] = []
        for _ in 0..<2 {
            guard reader.read(1) == 1 else { return nil }
            var bands: [[RazerPair]] = []
            repeat {
                guard bands.count < 2 else { return nil }
                bands.append((0..<4).map { _ in RazerPair(amplitude: reader.read(6), frequency: reader.read(7)) })
            } while reader.read(1) == 1
            guard reader.read(1) == 0 else { return nil }
            channels.append(bands)
        }
        let bytes = (reader.bit + 7) / 8
        guard Int(report[1]) == 4 + bytes, reader.read(bytes * 8 - reader.bit) == 0,
              report[(5 + bytes)...].allSatisfy({ $0 == 0 }) else { return nil }
        return channels
    }
}
