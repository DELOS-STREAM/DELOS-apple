import Foundation

/// DualSense haptics as Razer Sensa HD frames (DELOS-android#284): turns a console's haptics waveform into the keyframes of a
/// Kishi V3 Pro XL's frames, two bands per channel that play together: the detail and a deep body under it
/// (``SensaFrame/twoBandReport``). Built for DELOS for Apple first, by the owner's decision, as pure logic with no platform
/// types so it ports 1:1 to Android.
///
/// Input: units of signed 16-bit little-endian stereo PCM at 6 kHz (a PS5 sends 90 frames every 15 ms; left = left
/// actuator). Each call to ``nextFrame()`` takes the next 30 ms (180 frames) and, per channel:
/// 1. Splits it into the frame's four 7.5 ms keyframes (45 samples each): the RMS of each is the envelope.
/// 2. Finds the dominant frequency on the last 60 ms brought to 1.5 kHz (a 450 Hz low-pass, every 4th sample): 32 Goertzel
///    filters from 35 to 400 Hz on a Hann window, refined between neighbours. A new frequency replaces the current one only
///    when it is ``switchRatio`` times as strong (no chatter); a frame whose energy lies mostly above 400 Hz (clicks,
///    texture the actuators cannot play) plays at the channel's strongest high point instead.
/// 3. A keyframe ``onsetRatio`` times louder than the last 120 ms and than the keyframe before is an onset: it plays twice
///    as strong at the channel's strongest low point (a 7.5 ms kick).
/// 4. Level × the user's controller rumble strength; below ``floor`` it is silence. Then the response correction
///    (``SensaResponse``), a soft curve (level^0.6, so faint effects are felt) and the pad's amplitude curve
///    (``RazerHaptics/amplitudeCode(level:)``).
/// 5. The deep body, the second band: from the content below ``deepHz``, at least ``bodyShare`` of the detail, with a slower
///    release, at that content's pitch or the channel's strongest low point (the owner missed deep vibrations in v1).
///
/// Units that come late leave keyframes without samples: they hold the last level, fading, for at most 60 ms; after that
/// the frame is silent and ``RazerHapticsStream`` stops the frames. Up to 45 ms of units waits; more is dropped, oldest first.
///
/// Not thread-safe: the owner serialises the calls (``RazerHapticsStream`` does, under its lock).
public final class SensaAnalyser {
    /// The input's sample rate.
    public static let inputRate = 6000.0
    /// Samples of one keyframe: 7.5 ms.
    static let stepSamples = 45
    /// Samples of one 30 ms frame.
    static let frameSamples = stepSamples * RazerHaptics.pairsPerChannel
    /// Every 4th low-passed sample is kept for the frequency: 1.5 kHz.
    static let decimation = 4
    /// The frequency window: 60 ms at 1.5 kHz.
    static let windowSamples = 90
    /// Samples waiting beyond this are dropped, oldest first, down to one frame.
    static let maxQueued = frameSamples * 3 / 2
    /// The RMS that counts as full level. PSHaptics' full rumble (255) is a mean level of about 8 160, a sine's RMS of 9 060.
    static let fullScale = 9000.0
    /// Levels (0...1, after the strength) below this are silence.
    static let floor = 0.01
    /// The soft curve's exponent.
    static let curve = 0.6
    /// Keyframes without samples hold the last level for at most this many, fading by ``holdDecay`` each.
    static let holdSteps = 8
    static let holdDecay = 0.7
    /// The Goertzel bank.
    static let bankLowHz = 35.0
    static let bankHighHz = 400.0
    static let bankSize = 32
    /// How much stronger a new frequency must be than the current one to replace it.
    static let switchRatio = 1.5
    /// An onset: a keyframe this many times the mean of the last ``onsetHistory`` keyframes (120 ms), and at least ``onsetFloor``.
    static let onsetRatio = 3.0
    static let onsetHistory = 16
    static let onsetFloor = 0.03
    static let onsetBoost = 2.0
    /// A frame whose low-passed energy is below this share of its whole energy is texture above 400 Hz.
    static let lowShare = 0.25
    /// The deep body under the detail: a level from the signal's own content below ``deepHz`` (4th-order low-pass,
    /// × ``deepGain``), at least ``bodyShare`` of the detail's level, falling by ``bodyRelease`` per keyframe at most (a
    /// heavier tail), played at the low content's own frequency (35-95 Hz) or, when there is little, at the channel's
    /// strongest point within 40-90 Hz.
    static let deepHz = 90.0
    static let deepGain = 1.4
    static let bodyShare = 0.5
    static let bodyRelease = 0.8
    /// A frame whose content below ``deepHz`` has at least this share of its energy plays the body at that content's pitch.
    static let deepShare = 0.1
    static let bodyBankLowHz = 35.0
    static let bodyBankHighHz = 95.0
    static let bodyBankSize = 7

    /// The actuators' response; a feel calibration may replace it.
    public var response: SensaResponse {
        didSet { landmarks = Self.landmarks(response) }
    }
    /// The user's controller rumble strength, 0...100 %.
    public var strength = 100

    private var queue = Queue(capacity: 1024)
    private var channels = [Channel(), Channel()]
    private var decimationPhase = 0
    private var landmarks: [(kick: Double, texture: Double, body: Double)]

    private static let bank: [(hertz: Double, coefficient: Double)] = (0..<bankSize).map {
        let hertz = bankLowHz + (bankHighHz - bankLowHz) * Double($0) / Double(bankSize - 1)
        return (hertz, coefficient(hertz))
    }
    private static let bankSpacing = (bankHighHz - bankLowHz) / Double(bankSize - 1)
    private static let bodyBank: [(hertz: Double, coefficient: Double)] = (0..<bodyBankSize).map {
        let hertz = bodyBankLowHz + (bodyBankHighHz - bodyBankLowHz) * Double($0) / Double(bodyBankSize - 1)
        return (hertz, coefficient(hertz))
    }
    private static let bodyBankSpacing = (bodyBankHighHz - bodyBankLowHz) / Double(bodyBankSize - 1)
    private static let hann: [Double] = (0..<windowSamples).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(windowSamples - 1)) }
    private static let lowPass = Biquad.lowPass(hertz: 450, rate: inputRate)
    private static let deepPass = Biquad.lowPass(hertz: deepHz, rate: inputRate)
    /// Before a faster input (a PC's 48 kHz) is brought to ``inputRate``: two low-passes at 2.4 kHz, below its 3 kHz Nyquist.
    private static let antiAliasHz = 2400.0

    public init(response: SensaResponse = .microphone) {
        self.response = response
        landmarks = Self.landmarks(response)
    }

    /// Adds one unit of PCM at [sampleRate]: ``inputRate`` (a PS5's units) or a whole multiple of it (Vibepollo's 48 kHz
    /// units from a PC), which is low-passed and brought down to ``inputRate`` first. Returns whether it holds anything above
    /// the silence floor at the current strength, so a stopped stream knows to start.
    @discardableResult
    public func feed(_ pcm: [UInt8], sampleRate: Int = Int(inputRate)) -> Bool {
        let factor = max(1, sampleRate / Int(Self.inputRate))
        if factor > 1, antiAliasFactor != factor {
            let pass = Biquad.lowPass(hertz: Self.antiAliasHz, rate: Double(sampleRate))
            antiAlias = [pass, pass, pass, pass]
            antiAliasFactor = factor
            antiAliasPhase = 0
        }
        var squares = (0.0, 0.0)
        var frames = 0
        var i = 0
        while i + 4 <= pcm.count {
            var left = Double(Int16(bitPattern: UInt16(pcm[i]) | UInt16(pcm[i + 1]) << 8))
            var right = Double(Int16(bitPattern: UInt16(pcm[i + 2]) | UInt16(pcm[i + 3]) << 8))
            i += 4
            if factor > 1 {
                left = antiAlias[1].next(antiAlias[0].next(left))
                right = antiAlias[3].next(antiAlias[2].next(right))
                let keep = antiAliasPhase == 0
                antiAliasPhase = (antiAliasPhase + 1) % factor
                if !keep { continue }
            }
            queue.append(left, right, channels[0].filter.next(left), channels[1].filter.next(right))
            squares.0 += left * left
            squares.1 += right * right
            frames += 1
        }
        guard frames > 0 else { return false }
        let loudest = sqrt(max(squares.0, squares.1) / Double(frames)) / Self.fullScale
        return loudest * Double(strength) / 100 >= Self.floor
    }

    /// The anti-alias filters (left, left, right, right) and decimation phase of a faster input (``feed(_:sampleRate:)``).
    private var antiAlias: [Biquad] = []
    private var antiAliasFactor = 1
    private var antiAliasPhase = 0

    /// Whether nothing waits and no level is held: the next frame is silent.
    public var isIdle: Bool {
        queue.count == 0 && channels.allSatisfy {
            ($0.holds >= Self.holdSteps || $0.lastLevel * Double(strength) / 100 < Self.floor)
                && $0.body * Self.bodyRelease * Double(strength) / 100 < Self.floor
        }
    }

    /// Drops the samples still waiting (stale when the frames were stopped).
    public func discardQueued() {
        queue.removeAll()
    }

    /// The keyframes of the next 30 ms. Silent (``SensaFrame/audible`` false) when nothing waits and no level is held.
    public func nextFrame() -> SensaFrame {
        if queue.count > Self.maxQueued { queue.removeFirst(queue.count - Self.frameSamples) }
        let steps = RazerHaptics.pairsPerChannel
        var stepSquares = [[Double]](repeating: [Double](repeating: 0, count: steps), count: 2)
        var deepSquares = [[Double]](repeating: [Double](repeating: 0, count: steps), count: 2)
        var stepCounts = [Int](repeating: 0, count: steps)
        var lowSquares = (0.0, 0.0)
        var rawSquares = (0.0, 0.0)
        for step in 0..<steps {
            let count = min(Self.stepSamples, queue.count)
            stepCounts[step] = count
            for _ in 0..<count {
                let sample = queue.removeFirst()
                stepSquares[0][step] += sample.left * sample.left
                stepSquares[1][step] += sample.right * sample.right
                rawSquares.0 += sample.left * sample.left
                rawSquares.1 += sample.right * sample.right
                lowSquares.0 += sample.lowLeft * sample.lowLeft
                lowSquares.1 += sample.lowRight * sample.lowRight
                let deepLeft = channels[0].deepen(sample.lowLeft), deepRight = channels[1].deepen(sample.lowRight)
                deepSquares[0][step] += deepLeft * deepLeft
                deepSquares[1][step] += deepRight * deepRight
                if decimationPhase == 0 {
                    channels[0].push(sample.lowLeft)
                    channels[1].push(sample.lowRight)
                }
                decimationPhase = (decimationPhase + 1) % Self.decimation
            }
        }
        var pairs = [[RazerPair]](repeating: [], count: 2)
        var bodies = [[RazerPair]](repeating: [], count: 2)
        for c in 0..<2 {
            let raw = c == 0 ? rawSquares.0 : rawSquares.1
            let low = c == 0 ? lowSquares.0 : lowSquares.1
            if raw > 0 { track(c) }
            let texture = raw > 0 && low < Self.lowShare * raw
            let hertz = texture ? landmarks[c].texture : (channels[c].hertz ?? landmarks[c].kick)
            let deep = deepSquares[c].reduce(0, +)
            let bodyHertz = raw > 0 && deep >= Self.deepShare * raw ? lowPeak(c) : landmarks[c].body
            for step in 0..<steps {
                let (pair, level) = keyframe(c, squares: stepSquares[c][step], count: stepCounts[step], hertz: hertz)
                pairs[c].append(pair)
                let deepLevel = stepCounts[step] > 0 ? sqrt(deepSquares[c][step] / Double(stepCounts[step])) / Self.fullScale : 0
                bodies[c].append(body(c, target: max(deepLevel * Self.deepGain, level * Self.bodyShare), samples: stepCounts[step] > 0,
                                      hertz: bodyHertz))
            }
        }
        return SensaFrame(left: pairs[0], right: pairs[1], leftBody: bodies[0], rightBody: bodies[1])
    }

    /// One keyframe of channel [c]'s deep body heading for [target] (0...1, before the strength): it rises at once and falls
    /// by ``bodyRelease`` per keyframe at most. Without [samples] (units late or ended) it fades as the held detail does and
    /// ends with it.
    private func body(_ c: Int, target: Double, samples: Bool, hertz: Double) -> RazerPair {
        let level = samples ? max(target, channels[c].body * Self.bodyRelease)
            : channels[c].holds < Self.holdSteps ? channels[c].body * Self.holdDecay : 0
        channels[c].body = level
        return pair(c, level: level * Double(strength) / 100, hertz: hertz)
    }

    /// The pair for [level] (0...1, after the strength) at [hertz]: silent below ``floor``, else corrected, curved and coded.
    private func pair(_ c: Int, level: Double, hertz: Double) -> RazerPair {
        guard level >= Self.floor else { return RazerPair(amplitude: 0, frequency: RazerHaptics.frequencyIndex(hertz: hertz)) }
        let corrected = min(1, level * response.gain(channel: c, hertz: hertz))
        return RazerPair(amplitude: RazerHaptics.amplitudeCode(level: pow(corrected, Self.curve)),
                         frequency: RazerHaptics.frequencyIndex(hertz: hertz))
    }

    /// The strongest frequency of channel [c]'s window between 35 and 95 Hz.
    private func lowPeak(_ c: Int) -> Double {
        let powers = Self.bodyBank.map { goertzel(c, coefficient: $0.coefficient) }
        let best = powers.indices.max { powers[$0] < powers[$1] }!
        var peak = Self.bodyBank[best].hertz
        if best > 0, best < powers.count - 1, powers[best] > 0 {
            let a = log(max(powers[best - 1], .leastNormalMagnitude)), b = log(powers[best])
            let g = log(max(powers[best + 1], .leastNormalMagnitude))
            let denominator = a - 2 * b + g
            if denominator < 0 { peak += 0.5 * (a - g) / denominator * Self.bodyBankSpacing }
        }
        return min(Self.bodyBankHighHz, max(Self.bodyBankLowHz, peak))
    }

    /// One keyframe of channel [c] from its samples' [squares] over [count] samples, and its level (0...1, before the strength).
    private func keyframe(_ c: Int, squares: Double, count: Int, hertz: Double) -> (RazerPair, Double) {
        var level: Double
        var onset = false
        if count > 0 {
            level = sqrt(squares / Double(count)) / Self.fullScale
            channels[c].holds = 0
            let mean = channels[c].history.reduce(0, +) / Double(Self.onsetHistory)
            // Against the keyframe before too, so only the first keyframe of a rise kicks
            onset = level > Self.onsetRatio * max(mean, channels[c].lastLevel) && level >= Self.onsetFloor
        } else if channels[c].holds < Self.holdSteps {
            level = channels[c].lastLevel * Self.holdDecay
            channels[c].holds += 1
        } else {
            level = 0
        }
        channels[c].remember(level)
        var hertz = hertz
        var scaled = level * Double(strength) / 100
        if onset, scaled >= Self.floor {
            scaled = min(1, scaled * Self.onsetBoost)
            hertz = landmarks[c].kick
        }
        return (pair(c, level: scaled, hertz: hertz), level)
    }

    /// Updates channel [c]'s dominant frequency from its window.
    private func track(_ c: Int) {
        var best = 0
        var powers = [Double](repeating: 0, count: Self.bankSize)
        for (i, filter) in Self.bank.enumerated() {
            powers[i] = goertzel(c, coefficient: filter.coefficient)
            if powers[i] > powers[best] { best = i }
        }
        guard powers[best] > 0 else { return }
        var peak = Self.bank[best].hertz
        if best > 0, best < Self.bankSize - 1 {
            let a = log(max(powers[best - 1], .leastNormalMagnitude))
            let b = log(powers[best])
            let g = log(max(powers[best + 1], .leastNormalMagnitude))
            let denominator = a - 2 * b + g
            if denominator < 0 { peak += 0.5 * (a - g) / denominator * Self.bankSpacing }
        }
        peak = min(Self.bankHighHz, max(Self.bankLowHz, peak))
        guard let current = channels[c].hertz else {
            channels[c].hertz = peak
            return
        }
        // The same component drifting is followed; another one takes over only when clearly stronger
        if abs(peak - current) <= Self.bankSpacing
            || powers[best] > Self.switchRatio * goertzel(c, coefficient: Self.coefficient(current)) {
            channels[c].hertz = peak
        }
    }

    private func goertzel(_ c: Int, coefficient: Double) -> Double {
        var s1 = 0.0, s2 = 0.0
        let window = channels[c].window
        var index = channels[c].windowNext
        for i in 0..<Self.windowSamples {
            let s0 = window[index] * Self.hann[i] + coefficient * s1 - s2
            s2 = s1
            s1 = s0
            index = index + 1 == Self.windowSamples ? 0 : index + 1
        }
        return s1 * s1 + s2 * s2 - coefficient * s1 * s2
    }

    private static func coefficient(_ hertz: Double) -> Double {
        2 * cos(2 * Double.pi * hertz / (inputRate / Double(decimation)))
    }

    private static func landmarks(_ response: SensaResponse) -> [(kick: Double, texture: Double, body: Double)] {
        (0..<2).map {
            (response.strongest(channel: $0, from: 40, to: 160), response.strongest(channel: $0, from: 250, to: 400),
             response.strongest(channel: $0, from: 40, to: 90))
        }
    }

    /// One channel's state.
    private struct Channel {
        var filter = SensaAnalyser.lowPass
        var deep = (SensaAnalyser.deepPass, SensaAnalyser.deepPass)

        /// The next sample below ``deepHz``: two low-passes in a row.
        mutating func deepen(_ sample: Double) -> Double { deep.1.next(deep.0.next(sample)) }
        /// The deep body's level (0...1, before the strength).
        var body = 0.0
        /// The last 60 ms at 1.5 kHz, a ring; ``windowNext`` is the oldest.
        var window = [Double](repeating: 0, count: SensaAnalyser.windowSamples)
        var windowNext = 0
        var hertz: Double?
        var lastLevel = 0.0
        var holds = SensaAnalyser.holdSteps
        var history = [Double](repeating: 0, count: SensaAnalyser.onsetHistory)
        var historyNext = 0

        mutating func push(_ sample: Double) {
            window[windowNext] = sample
            windowNext = windowNext + 1 == window.count ? 0 : windowNext + 1
        }

        mutating func remember(_ level: Double) {
            lastLevel = level
            history[historyNext] = level
            historyNext = historyNext + 1 == history.count ? 0 : historyNext + 1
        }
    }

    /// A second-order filter (RBJ cookbook), direct form I.
    struct Biquad {
        let b0, b1, b2, a1, a2: Double
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        static func lowPass(hertz: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * hertz / rate
            let alpha = sin(w) / (2 * 0.7071)
            let a0 = 1 + alpha
            return Biquad(b0: (1 - cos(w)) / 2 / a0, b1: (1 - cos(w)) / a0, b2: (1 - cos(w)) / 2 / a0,
                          a1: -2 * cos(w) / a0, a2: (1 - alpha) / a0)
        }

        mutating func next(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            return y
        }
    }

    /// Waiting stereo samples, raw and low-passed, in a fixed ring.
    struct Queue {
        private var left, right, lowLeft, lowRight: [Double]
        private var head = 0
        private(set) var count = 0

        init(capacity: Int) {
            left = [Double](repeating: 0, count: capacity)
            right = left; lowLeft = left; lowRight = left
        }

        mutating func append(_ l: Double, _ r: Double, _ lowL: Double, _ lowR: Double) {
            if count == left.count { removeFirst(1) }
            let at = (head + count) % left.count
            left[at] = l; right[at] = r; lowLeft[at] = lowL; lowRight[at] = lowR
            count += 1
        }

        mutating func removeFirst() -> (left: Double, right: Double, lowLeft: Double, lowRight: Double) {
            let sample = (left[head], right[head], lowLeft[head], lowRight[head])
            removeFirst(1)
            return sample
        }

        mutating func removeFirst(_ n: Int) {
            let n = min(n, count)
            head = (head + n) % left.count
            count -= n
        }

        mutating func removeAll() { head = 0; count = 0 }
    }
}

/// One frame's keyframes per channel: four (amplitude, frequency index) pairs of detail and four of the deep body under it.
public struct SensaFrame: Equatable, Sendable {
    public let left: [RazerPair]
    public let right: [RazerPair]
    public let leftBody: [RazerPair]
    public let rightBody: [RazerPair]

    public init(left: [RazerPair], right: [RazerPair], leftBody: [RazerPair] = [], rightBody: [RazerPair] = []) {
        self.left = left
        self.right = right
        self.leftBody = leftBody
        self.rightBody = rightBody
    }

    /// Whether any keyframe vibrates.
    public var audible: Bool { [left, right, leftBody, rightBody].contains { $0.contains { $0.amplitude > 0 } } }

    /// The frame as two bands per channel: the detail and the deep body play together.
    public var twoBandReport: [UInt8] {
        RazerHaptics.report(leftBands: [left, leftBody], rightBands: [right, rightBody])
    }

    /// The frame as one band per channel: each keyframe plays the detail, or the deep body where that is stronger.
    public var mergedReport: [UInt8] {
        func merge(_ detail: [RazerPair], _ body: [RazerPair]) -> [RazerPair] {
            detail.indices.map { body.indices.contains($0) && body[$0].amplitude > detail[$0].amplitude ? body[$0] : detail[$0] }
        }
        return RazerHaptics.report(left: merge(left, leftBody), right: merge(right, rightBody))
    }
}

/// How strongly a Kishi V3 Pro XL's actuators answer per frequency, per channel: anchor frequencies with the relative level
/// there (dB, 0 = the channel's strongest point), interpolated linearly in dB over log frequency and held beyond the ends.
/// ``SensaAnalyser`` divides by it (weighted, at most ``maxGain``) so a frequency between the peaks is not lost.
///
/// The shipped table (``microphone``) is a smoothed first guess from a microphone sweep (Mac, 2026-12-13): sound overstates
/// the high end and the room adds resonances, so only half of each difference is corrected (``weight`` 0.5) and at most ×2.
/// A table measured by feel replaces it whole, with ``weight`` 1.
public struct SensaResponse: Equatable, Sendable {
    public struct Anchor: Equatable, Sendable {
        public var hertz: Double
        public var decibels: Double

        public init(_ hertz: Double, _ decibels: Double) {
            self.hertz = hertz
            self.decibels = decibels
        }
    }

    /// Anchors per channel (0 = left, 1 = right), rising in frequency.
    public var channels: [[Anchor]]
    /// The share of each difference that is corrected.
    public var weight: Double
    /// The largest gain a correction applies.
    public var maxGain: Double

    public init(channels: [[Anchor]], weight: Double, maxGain: Double) {
        self.channels = channels
        self.weight = weight
        self.maxGain = maxGain
    }

    /// Microphone sweep M1 at amplitude 40, smoothed per band (`.gradle-agent/tasks/sensa-lab-result.md`, section 2); 35 Hz
    /// was at the room's noise and is a guess.
    public static let microphone = SensaResponse(channels: [
        [Anchor(35, -10), Anchor(50, -1.5), Anchor(65, -4.5), Anchor(80, -2), Anchor(100, -5), Anchor(130, -3.5),
         Anchor(170, -14), Anchor(220, -21), Anchor(300, -9.5), Anchor(400, -20)],
        [Anchor(35, -10), Anchor(50, -5), Anchor(65, -3), Anchor(80, -4), Anchor(100, -1), Anchor(130, -4),
         Anchor(170, -16), Anchor(220, -12), Anchor(300, -1.5), Anchor(400, -16.5)],
    ], weight: 0.5, maxGain: 2)

    /// The relative level of [channel] at [hertz].
    public func decibels(channel: Int, hertz: Double) -> Double {
        let anchors = channels[channel]
        guard let first = anchors.first, let last = anchors.last else { return 0 }
        if hertz <= first.hertz { return first.decibels }
        if hertz >= last.hertz { return last.decibels }
        let upper = anchors.firstIndex { $0.hertz >= hertz }!
        let a = anchors[upper - 1], b = anchors[upper]
        let t = log(hertz / a.hertz) / log(b.hertz / a.hertz)
        return a.decibels + (b.decibels - a.decibels) * t
    }

    /// The gain that evens out [channel]'s response at [hertz].
    public func gain(channel: Int, hertz: Double) -> Double {
        min(maxGain, max(1, pow(10, -decibels(channel: channel, hertz: hertz) * weight / 20)))
    }

    /// The anchor frequency where [channel] is strongest between [from] and [to] Hz.
    func strongest(channel: Int, from: Double, to: Double) -> Double {
        channels[channel].filter { $0.hertz >= from && $0.hertz <= to }.max { $0.decibels < $1.decibels }?.hertz ?? from
    }
}
