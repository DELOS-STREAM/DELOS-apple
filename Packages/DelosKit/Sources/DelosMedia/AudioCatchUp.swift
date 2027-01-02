/// Lets the sound catch up after a stall (`AudioCatchUp.kt` of DELOS for Android, the same rules and numbers). Playback and
/// network run at the same speed, so the sound that piles up behind a Wi-Fi hiccup would stay waiting, and the sound would stay
/// late, until the clocks drift apart. While even the *lowest* backlog of the last ``firstWindowMs`` is well above ``keepMs``,
/// this shortens packets by 2 to 5 ms with a crossfade between two similar places, at most one every ``cutGapMs``, which speeds
/// the sound up by about 3 % without changing its pitch.
///
/// A stream without a backlog is never touched. If the sound runs dry after a cut, the network needs that backlog: the next
/// window is ``windowGrowth`` times as long, and after the third time this stream is left alone.
///
/// Belongs to the thread that decodes the packets.
struct AudioCatchUp {
    private static let startAboveMs: Float = 10
    private static let firstWindowMs = 2_000
    private static let windowGrowth = 8
    private static let longestWindowMs = 130_000
    private static let cutGapMs = 80
    private static let alike: Float = 0.7

    /// The backlog that stays, in milliseconds.
    var keepMs: Float
    /// Less than this waiting behind the output is too little: one block of it and a little more, so that a packet which comes just after the
    /// output asked is still there in time.
    var scarceMs: Float = 6
    private let rate: Int
    private let channels: Int
    private var windowMs = Self.firstWindowMs
    private var highSinceMs: Int?
    private var lowestMs: Float = 0
    private var toRemoveMs: Float = 0
    private var lastCutMs = 0
    private var cutSinceDry = false
    private var removedMs: Float = 0
    private var finishedMs: Float = 0
    private var lastAddedMs = Int.min / 2
    private var addedMs: Float = 0

    init(keepMs: Float, rate: Int, channels: Int) {
        self.keepMs = keepMs
        self.rate = rate
        self.channels = channels
    }

    /// For the log: the milliseconds a catch-up that has just ended took out of the sound, once; 0 otherwise.
    mutating func takeFinishedMs() -> Int {
        defer { finishedMs = 0 }
        return Int(finishedMs)
    }

    /// Shortens the packet `samples` (interleaved) in place when it is time to, and returns its frames. `backlogMs` is the least
    /// sound that waited behind the output since the last packet, nil when unknown; `ranDry` whether the output ran out of
    /// sound since then.
    mutating func play(_ samples: UnsafeMutableBufferPointer<Float>, backlogMs: Float?, ranDry: Bool, nowMs: Int) -> Int {
        let frames = samples.count / channels
        if ranDry {
            if cutSinceDry { windowMs *= Self.windowGrowth }
            cutSinceDry = false
            settle()
            return frames
        }
        guard let backlogMs, windowMs <= Self.longestWindowMs else { return frames }
        if backlogMs < (toRemoveMs > 0 ? keepMs : keepMs + Self.startAboveMs) {
            settle()
            return frames
        }
        if highSinceMs == nil { highSinceMs = nowMs; lowestMs = backlogMs }
        lowestMs = min(lowestMs, backlogMs)
        if toRemoveMs <= 0 {
            guard nowMs - (highSinceMs ?? nowMs) >= windowMs else { return frames }
            toRemoveMs = lowestMs - keepMs
            lastCutMs = nowMs - Self.cutGapMs
        }
        let sinceCut = nowMs - lastCutMs
        guard sinceCut >= Self.cutGapMs else { return frames }
        guard let cut = AudioCut.find(in: samples, rate: rate, channels: channels, mostMs: toRemoveMs) else {
            settle()
            return frames
        }
        if cut.likeness < Self.alike, sinceCut < 2 * Self.cutGapMs { return frames }
        let cutMs = Float(cut.frames) * 1000 / Float(rate)
        toRemoveMs -= cutMs
        removedMs += cutMs
        lastCutMs = nowMs
        cutSinceDry = true
        return cut.apply(to: samples, channels: channels)
    }

    /// The other way round: the sound runs dry a little again and again, because this device's clock runs faster than the PC's (an iPhone
    /// by 0.2 %, 2027-01-02: up to forty gaps a second of half a millisecond each) or the packets come a little unevenly. The packet in
    /// front of `buffer`, `frames` long, is made 2 to 5 ms longer with the same crossfade, at most one every ``cutGapMs``, until
    /// ``scarceMs`` wait again. `buffer` needs room for 5 ms more. Returns the packet's frames.
    mutating func refill(_ buffer: UnsafeMutableBufferPointer<Float>, frames: Int, backlogMs: Float?, nowMs: Int) -> Int {
        guard let backlogMs, backlogMs < scarceMs, nowMs - lastAddedMs >= Self.cutGapMs else { return frames }
        let packet = UnsafeMutableBufferPointer(rebasing: buffer.prefix(frames * channels))
        guard let place = AudioCut.find(in: packet, rate: rate, channels: channels, mostMs: 5),
              place.likeness >= Self.alike || nowMs - lastAddedMs >= 2 * Self.cutGapMs,
              (frames + place.frames) * channels <= buffer.count else { return frames }
        lastAddedMs = nowMs
        addedMs += Float(place.frames) * 1000 / Float(rate)
        return place.add(to: buffer, frames: frames, channels: channels)
    }

    /// For the log: the milliseconds ``refill(_:frames:backlogMs:nowMs:)`` added since the last call.
    mutating func takeAddedMs() -> Float {
        defer { addedMs = 0 }
        return addedMs
    }

    private mutating func settle() {
        highSinceMs = nil
        toRemoveMs = 0
        finishedMs += removedMs
        removedMs = 0
    }
}

/// Shortens a packet: `frames` are left out behind its start, `fade` frames long the start fades into what follows them.
struct AudioCut {
    let frames: Int
    let fade: Int
    let likeness: Float

    private static let shortestMs = 2
    private static let longestMs = 5
    private static let fadeMs = 2
    /// Mean square of a sample below which any cut is inaudible (about -50 dB).
    private static let quiet: Float = 1e-5

    /// The best place to leave out 2 to 5 ms, at most `mostMs`, of `samples`; nil when the packet or `mostMs` is too short.
    static func find(in samples: UnsafeMutableBufferPointer<Float>, rate: Int, channels: Int, mostMs: Float) -> AudioCut? {
        let fade = rate * fadeMs / 1000
        let shortest = rate * shortestMs / 1000
        let longest = min(rate * longestMs / 1000, samples.count / channels - fade, Int(mostMs * Float(rate) / 1000))
        guard longest >= shortest else { return nil }
        let span = fade * channels
        var start: Float = 0
        for i in 0..<span { start += samples[i] * samples[i] }
        var best = shortest
        var bestLikeness: Float = -1
        for lag in stride(from: shortest, through: longest, by: 2) {
            var both: Float = 0
            var later: Float = 0
            for i in 0..<span {
                let b = samples[lag * channels + i]
                both += samples[i] * b
                later += b * b
            }
            let floor = Float.leastNormalMagnitude
            let likeness = max(start, later) < quiet * Float(span)
                ? 1 : both / (max(floor, start).squareRoot() * max(floor, later).squareRoot())
            if likeness > bestLikeness { best = lag; bestLikeness = likeness }
        }
        return AudioCut(frames: best, fade: fade, likeness: bestLikeness)
    }

    /// Plays the packet's first `frames` twice: after them it fades back to its start, and its length grows by them. Returns its frames.
    func add(to buffer: UnsafeMutableBufferPointer<Float>, frames count: Int, channels: Int) -> Int {
        let more = frames * channels, fadeEnd = fade * channels
        // Descending: every target lies behind its source
        for i in stride(from: count * channels - 1, through: 0, by: -1) {
            let again = buffer[i]
            guard i < fadeEnd else { buffer[i + more] = again; continue }
            let into = (Float(i / channels) + 0.5) / Float(fade)
            buffer[i + more] = buffer[i + more] * (1 - into) + again * into
        }
        return count + frames
    }

    /// Moves the shortened packet to the front of `samples` and returns its frames.
    func apply(to samples: UnsafeMutableBufferPointer<Float>, channels: Int) -> Int {
        let left = frames * channels
        let fadeEnd = fade * channels
        for i in 0..<fadeEnd {
            let into = (Float(i / channels) + 0.5) / Float(fade)
            samples[i] = samples[i] * (1 - into) + samples[left + i] * into
        }
        // Ascending: every source lies behind its target
        for i in fadeEnd..<(samples.count - left) { samples[i] = samples[left + i] }
        return samples.count / channels - frames
    }
}
