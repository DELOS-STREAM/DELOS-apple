import DelosCore

/// A console's Opus units in order (ConsoleAudio of DELOS for Android; it runs on the stream's audio queue,
/// and the audio output's ring paces the playback): filled to `startFrames` once, then each unit in index order; one missing
/// unit in front of later ones is concealed (nil = Opus PLC), more than one is jumped over; the deepest units go when it holds
/// more than `maxFrames`. After a real gap it refills from scratch, including when the console's index restarted behind the
/// last played unit.
public struct ConsoleAudioJitter: Sendable {
    public let startFrames: Int
    public let maxFrames: Int
    private var queue: [Int: [UInt8]] = [:]
    private var next = -1
    private var lastAcceptedAt: ContinuousClock.Instant?
    private var counters = Counters()

    /// What the buffer did with the units since the last ``takeCounters()``, for the audio diagnostic.
    public struct Counters: Equatable, Sendable {
        public var received = 0
        /// Came after their turn to play and were thrown away.
        public var late = 0
        /// Missing single units played as Opus concealment.
        public var concealed = 0
        /// Missing units jumped over.
        public var skipped = 0
        /// Starts from scratch after a gap of more than 200 ms.
        public var resets = 0
        /// Lost units that a later packet's copy replaced in time.
        public var repaired = 0
    }

    public mutating func takeCounters() -> Counters {
        defer { counters = Counters() }
        return counters
    }

    public init(startFrames: Int, maxFrames: Int) {
        self.startFrames = max(1, startFrames)
        self.maxFrames = max(self.startFrames, maxFrames)
    }

    /// The most sound the output may hold behind this buffer of frames of `frameMs`, in milliseconds. This buffer hands everything on at once, so its
    /// own maximum is the output's to keep; the frame more is the one that comes while the burst plays.
    public func heldMs(frameMs: Int) -> Int { (maxFrames + 1) * frameMs }

    private func distance(_ index: Int) -> Int { (index - next) & 0xFFFF }

    /// A copy of an earlier unit: taken only for a unit that is missing and still to be played. Before playback starts a copy
    /// would fill the start depth with older sound and keep the stream late.
    public mutating func offerRepeat(_ packet: [UInt8], index raw: Int, now: ContinuousClock.Instant = .now) -> [[UInt8]?] {
        guard next >= 0, distance(raw & 0xFFFF) < 0x8000, queue[raw & 0xFFFF] == nil,
              let lastAcceptedAt, lastAcceptedAt.duration(to: now) <= .milliseconds(200) else { return [] }
        let received = counters.received
        defer {
            counters.received = received
            counters.repaired += 1
        }
        return offer(packet, index: raw, now: now)
    }

    /// Takes one unit and returns what can play now, in order (nil: conceal one lost unit).
    public mutating func offer(_ packet: [UInt8], index raw: Int, now: ContinuousClock.Instant = .now) -> [[UInt8]?] {
        let index = raw & 0xFFFF
        counters.received += 1
        // PsConnection.kt:945-947,1018: a 200 ms gap starts the buffer over, rather than concealing stale indices.
        // Check before rejecting late units; otherwise a backwards index discontinuity stays silent until wrap-around.
        if let lastAcceptedAt, lastAcceptedAt.duration(to: now) > .milliseconds(200) {
            let gapMs = Int(lastAcceptedAt.duration(to: now) / .milliseconds(1))
            DiagLog.i("Audio", "Console jitter reset after \(gapMs) ms gap (next=\(next), received=\(index), depth=\(queue.count))")
            queue.removeAll(keepingCapacity: true)
            next = -1
            counters.resets += 1
        }
        if next >= 0, distance(index) > 0x8000 {
            counters.late += 1
            return []
        }
        lastAcceptedAt = now
        if queue[index] == nil { queue[index] = packet }
        while queue.count > maxFrames {
            let oldest = next >= 0 ? queue.keys.min(by: { distance($0) < distance($1) })! : queue.keys.first!
            queue[oldest] = nil
            if next >= 0, oldest == next { next = (next + 1) & 0xFFFF }
        }
        if next < 0 {
            guard queue.count >= startFrames else { return [] }
            // The oldest unit: the one the others are least far ahead of the wrong way (their distances from it stay small)
            func spread(_ k: Int) -> Int { queue.keys.map { ($0 - k) & 0xFFFF }.max()! }
            next = queue.keys.min(by: { spread($0) < spread($1) })!
        }
        var out: [[UInt8]?] = []
        while !queue.isEmpty {
            if let p = queue.removeValue(forKey: next) {
                out.append(p)
                next = (next + 1) & 0xFFFF
                continue
            }
            let first = queue.keys.min(by: { distance($0) < distance($1) })!
            if distance(first) == 1 {
                out.append(nil)
                next = (next + 1) & 0xFFFF
                counters.concealed += 1
            } else {
                counters.skipped += distance(first)
                next = first
            }
        }
        return out
    }
}
