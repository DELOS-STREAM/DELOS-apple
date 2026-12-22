import Foundation
import Synchronization

/// The per-frame records of a stream test's phase (``StreamTestRecorder``): a ring of the last three seconds, allocated
/// once, with the times each frame reached every stage, and the stutters found in it. The renderer and ``VideoOutput`` hold
/// one only while a test runs; every other stream has none, and one that is over only reads a flag.
///
/// Each video thread takes one short lock per frame (the core's receive thread, the decoder's, the display's) and never
/// allocates; the lines are made by the statistics sampler, which copies a stutter's records out half a second after it.
/// All times are seconds on the host clock. A frame is found again by its host time stamp, which the decoder hands through.
public final class StreamTestProbe: Sendable {
    struct Frame: Sendable, Equatable {
        /// The host's frame number.
        var number: Int
        /// The host's time stamp, microseconds.
        var hostUs: UInt64
        /// The last packet arrived; nil when the core did not stamp it.
        var complete: Double?
        /// Handed to the decoder (to the system's renderer in the system phase).
        var handed: Double
        /// The picture came back; nil while it has not, and where the system decodes.
        var decoded: Double?
        /// Handed to the display; nil for a picture that was replaced before.
        var displayed: Double?
        var bytes: Int
        var keyFrame: Bool
    }

    /// Why a stutter was written down.
    enum Reason: Sendable, Equatable {
        /// This many seconds passed between two pictures handed to the display.
        case gap(Double)
        /// A decode took this many seconds.
        case decode(Double)
    }

    struct Dump: Sendable, Equatable {
        var reason: Reason
        var at: Double
        var frames: [Frame]
        /// The frame that triggered it, in `frames`.
        var trigger: Int
    }

    struct Count: Sendable, Equatable {
        var average: Double
        var maximum: Int
    }

    /// What happened since the last ``drain()``.
    struct Window: Sendable, Equatable {
        /// Pictures handed to the display.
        var displayed = 0
        /// Intervals between them longer than ``stutterFrames`` frame times.
        var stutters = 0
        /// The longest of those intervals, and of the ones between complete frames, seconds; nil without two.
        var longestGap: Double?
        var longestArrival: Double?
        /// Frames waiting for the decoder's thread, at each hand-over; nil where DELOS does not decode.
        var waiting: Count?
        /// Frames handed to the decoder whose pictures have not come back, the new one included; nil where nothing comes back.
        var decoding: Count?
        /// Frames the decoder refused or dropped, each followed by a request for a key frame.
        var failures = 0
        /// The GPU's average time per drawing, seconds; nil when it drew none.
        var gpuSeconds: Double?
    }

    static let ringSeconds = 3
    /// An interval of more frame times than this is a stutter.
    static let stutterFrames = 2.5
    /// A decode longer than this is written down, seconds.
    static let slowDecode = 0.050
    static let maximumDumps = 3
    /// Seconds between two dumps.
    static let coolDown = 5.0
    /// A dump's frames: those handed over from this long before the trigger until this long after it, seconds, and at most
    /// this many on either side (a 120 fps stream has twice the frames, not twice the log).
    static let before = 1.0, after = 0.5
    static let framesBefore = 60, framesAfter = 30

    private struct State {
        var ring: [Frame]
        /// Frames received so far; frame i is at `i % ring.count`.
        var head = 0
        /// The newest frame whose picture came back, -1 before the first.
        var newestDecoded = -1
        var lastComplete: Double?
        var lastDisplayed: Double?
        var window = Window()
        var decodingSum = 0, decodingCount = 0, decodingMaximum = 0
        var gpu = (seconds: 0.0, count: 0)
        /// Stutters are written down from then on; nil: not yet.
        var dumpsFrom: Double?
        var dumps = 0
        var lastDump = -Double.infinity
        var pending: (reason: Reason, at: Double, index: Int)?

        mutating func index(of sourceTime: Double?) -> Int? {
            guard let sourceTime, sourceTime >= 0 else { return nil }
            let hostUs = UInt64((sourceTime * 1_000_000).rounded())
            var index = head - 1
            let oldest = max(0, head - ring.count)
            while index >= oldest {
                if ring[index % ring.count].hostUs == hostUs { return index }
                index -= 1
            }
            return nil
        }

        mutating func trigger(_ reason: Reason, at now: Double, index: Int?) {
            guard let dumpsFrom, now >= dumpsFrom, pending == nil, dumps < StreamTestProbe.maximumDumps,
                  now - lastDump >= StreamTestProbe.coolDown, head > 0 else { return }
            dumps += 1
            lastDump = now
            pending = (reason, now, index ?? head - 1)
        }
    }

    private let state: Mutex<State>
    private let recording = Atomic<Bool>(true)
    /// The longest interval between two pictures that is no stutter, seconds.
    private let stutter: Double
    private let waitingSum = Atomic<Int>(0), waitingCount = Atomic<Int>(0), waitingMaximum = Atomic<Int>(0)

    init(fps: Int) {
        let fps = max(fps, 1)
        stutter = Self.stutterFrames / Double(fps)
        let empty = Frame(number: 0, hostUs: 0, complete: nil, handed: 0, decoded: nil, displayed: nil, bytes: 0, keyFrame: false)
        state = Mutex(State(ring: [Frame](repeating: empty, count: max(64, Self.ringSeconds * fps))))
    }

    /// The phase is over: nothing is recorded any more.
    func stop() { recording.store(false, ordering: .relaxed) }

    // MARK: The video threads

    /// A complete frame goes to the decoder now.
    func received(number: Int, hostUs: UInt64, complete: Double?, handed: Double, bytes: Int, keyFrame: Bool) {
        guard recording.load(ordering: .relaxed) else { return }
        state.withLock { s in
            s.ring[s.head % s.ring.count] = Frame(
                number: number, hostUs: hostUs, complete: complete, handed: handed, decoded: nil, displayed: nil, bytes: bytes,
                keyFrame: keyFrame)
            let waiting = s.head - s.newestDecoded
            s.head += 1
            s.decodingSum += waiting
            s.decodingCount += 1
            s.decodingMaximum = max(s.decodingMaximum, waiting)
            let arrived = complete ?? handed
            if let last = s.lastComplete { s.window.longestArrival = max(s.window.longestArrival ?? 0, arrived - last) }
            s.lastComplete = arrived
        }
    }

    /// `count` frames wait for the decoder's thread, the one just handed over included.
    func waiting(_ count: Int) {
        guard recording.load(ordering: .relaxed) else { return }
        waitingSum.wrappingAdd(count, ordering: .relaxed)
        waitingCount.wrappingAdd(1, ordering: .relaxed)
        waitingMaximum.max(count, ordering: .relaxed)
    }

    /// The picture of the frame stamped `sourceTime` came back, `seconds` after it was handed over.
    func decoded(sourceTime: Double?, seconds: Double?, at now: Double) {
        guard recording.load(ordering: .relaxed) else { return }
        state.withLock { s in
            let index = s.index(of: sourceTime)
            if let index {
                s.ring[index % s.ring.count].decoded = now
                s.newestDecoded = max(s.newestDecoded, index)
            }
            if let seconds, seconds > Self.slowDecode { s.trigger(.decode(seconds), at: now, index: index) }
        }
    }

    func decodeFailed() {
        guard recording.load(ordering: .relaxed) else { return }
        state.withLock { $0.window.failures += 1 }
    }

    /// The picture of the frame stamped `sourceTime` was handed to the display.
    func displayed(sourceTime: Double?, at now: Double) {
        guard recording.load(ordering: .relaxed) else { return }
        state.withLock { s in
            let index = s.index(of: sourceTime)
            if let index { s.ring[index % s.ring.count].displayed = now }
            s.window.displayed += 1
            defer { s.lastDisplayed = now }
            guard let last = s.lastDisplayed else { return }
            let gap = now - last
            s.window.longestGap = max(s.window.longestGap ?? 0, gap)
            guard gap > stutter else { return }
            s.window.stutters += 1
            s.trigger(.gap(gap), at: now, index: index)
        }
    }

    /// The GPU finished a drawing.
    func drawn(gpuSeconds: Double) {
        guard recording.load(ordering: .relaxed) else { return }
        state.withLock { $0.gpu = ($0.gpu.seconds + gpuSeconds, $0.gpu.count + 1) }
    }

    // MARK: The statistics sampler

    /// Stutters are written down from `time` on.
    func dump(from time: Double) { state.withLock { $0.dumpsFrom = time } }

    func drain() -> Window {
        let count = waitingCount.exchange(0, ordering: .relaxed), sum = waitingSum.exchange(0, ordering: .relaxed)
        let maximum = waitingMaximum.exchange(0, ordering: .relaxed)
        return state.withLock { s in
            var window = s.window
            if count > 0 { window.waiting = Count(average: Double(sum) / Double(count), maximum: maximum) }
            if s.newestDecoded >= 0, s.decodingCount > 0 {
                window.decoding = Count(average: Double(s.decodingSum) / Double(s.decodingCount), maximum: s.decodingMaximum)
            }
            if s.gpu.count > 0 { window.gpuSeconds = s.gpu.seconds / Double(s.gpu.count) }
            s.window = Window()
            (s.decodingSum, s.decodingCount, s.decodingMaximum) = (0, 0, 0)
            s.gpu = (0, 0)
            return window
        }
    }

    /// The records around the last stutter once ``after`` has passed since it (at once when the phase `ends`); nil without one.
    func takeDump(now: Double, ends: Bool = false) -> Dump? {
        // Made before the lock, so nothing is allocated while the video threads may wait for it
        var frames: [Frame] = []
        frames.reserveCapacity(Self.framesBefore + 1 + Self.framesAfter)
        return state.withLock { s in
            guard let pending = s.pending, ends || now >= pending.at + Self.after else { return nil }
            s.pending = nil
            let oldest = max(0, s.head - s.ring.count, pending.index - Self.framesBefore)
            var trigger = 0
            for index in oldest..<min(s.head, pending.index + Self.framesAfter + 1) {
                let frame = s.ring[index % s.ring.count]
                guard index == pending.index || frame.handed >= pending.at - Self.before && frame.handed <= pending.at + Self.after
                else { continue }
                if index == pending.index { trigger = frames.count }
                frames.append(frame)
            }
            return Dump(reason: pending.reason, at: pending.at, frames: frames, trigger: trigger)
        }
    }
}
