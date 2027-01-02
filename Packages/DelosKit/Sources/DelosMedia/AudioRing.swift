import Darwin
import Synchronization

/// The queue between the core's audio thread (which decodes and writes) and the audio engine's render thread (which
/// reads): interleaved float samples in a fixed ring with one writer and one reader and no lock, so the render thread
/// never waits for the decoder. Each side moves only its own position (the samples written, or read, so far) and
/// publishes it after the samples it covers; the other side's position tells how far it may go.
///
/// Latency stays bounded: before it reads, the reader skips the oldest samples beyond ``maxFrames`` (the network
/// delivered a burst, or the device fell behind). When the ring is full because nothing reads (the engine stopped), a
/// write keeps the frames that fit and drops the rest of its block. When the ring runs dry, the render thread gets
/// silence. An output that starts again leaves out what waited meanwhile (``dropQueued()``).
public final class AudioRing: @unchecked Sendable {
    public let channels: Int
    /// The most frames kept; more are skipped from the oldest end. The block the output is about to take counts too, so a longer
    /// I/O buffer raises it by as much (``keep(frames:)``) and the room for the network's jitter stays the same.
    public var maxFrames: Int { limit.load(ordering: .relaxed) }
    private let limit: Atomic<Int>

    /// Written only by the writer in front of `written`, read only by the reader between `read` and `written`.
    private let storage: UnsafeMutableBufferPointer<Float>
    /// Samples written so far; stored only by the writer.
    private let written = Atomic<Int>(0)
    /// Samples read or skipped so far; stored only by the reader: whoever holds ``reading``.
    private let read = Atomic<Int>(0)
    /// Held while the reader's side moves `read`: by the render callback, and by ``dropQueued()`` for an output that stands still.
    private let reading = Atomic<Bool>(false)
    /// The sample from which the output plays, zero or where ``dropQueued()`` left off: silence before the first sound is no gap. Belongs to
    /// whoever holds ``reading``.
    private var begin = 0
    private let submitted = Atomic<Int>(0)
    private let callbacks = Atomic<Int>(0)
    private let asked = Atomic<Int>(0)
    private let units = Atomic<Int>(0)
    private let underruns = Atomic<Int>(0)
    private let silence = Atomic<Int>(0)
    private let staleFrames = Atomic<Int>(0)
    private let overflowFrames = Atomic<Int>(0)
    /// The least frames a read left waiting since ``takeLowestFrames()``; `Int.max` when nothing was read.
    private let lowest = Atomic<Int>(.max)

    func receiveUnit() { units.wrappingAdd(1, ordering: .relaxed) }
    func renderCallback(frames: Int = 0) {
        callbacks.wrappingAdd(1, ordering: .relaxed)
        asked.wrappingAdd(frames, ordering: .relaxed)
    }

    /// Frames the output has asked for so far (``AudioIOBuffer``).
    var askedFrames: Int { asked.load(ordering: .relaxed) }

    var activity: (units: Int, submitted: Int, written: Int, callbacks: Int) {
        (units.load(ordering: .relaxed), submitted.load(ordering: .relaxed),
         written.load(ordering: .acquiring), callbacks.load(ordering: .relaxed))
    }

    /// Since the ring was made: reads that ran short once sound had begun (an underrun, heard as a gap), frames skipped as
    /// too old (a burst past ``maxFrames``) and frames a full ring could not take.
    public var health: (underruns: Int, staleFrames: Int, overflowFrames: Int) {
        (underruns.load(ordering: .relaxed), staleFrames.load(ordering: .relaxed), overflowFrames.load(ordering: .relaxed))
    }

    public init(channels: Int, capacityFrames: Int, maxFrames: Int) {
        precondition(channels > 0 && capacityFrames >= maxFrames && maxFrames > 0)
        self.channels = channels
        limit = Atomic(maxFrames)
        storage = .allocate(capacity: capacityFrames * channels)
        storage.initialize(repeating: 0)
    }

    /// Keeps up to [frames] from now on, at most what the ring holds.
    func keep(frames: Int) { limit.store(max(1, min(frames, storage.count / channels)), ordering: .relaxed) }

    deinit {
        storage.deallocate()
    }

    /// Frames waiting to be played.
    public var queuedFrames: Int {
        let read = self.read.load(ordering: .acquiring)
        let written = self.written.load(ordering: .acquiring)
        return min(written - read, maxFrames * channels) / channels
    }

    /// Frames of silence the underruns played since the last call: how much of a gap they were.
    func takeSilentFrames() -> Int { silence.exchange(0, ordering: .relaxed) }

    /// The least sound that waited behind the output since the last call, in frames (0: it ran dry); nil when nothing was read.
    /// Called by the writer.
    func takeLowestFrames() -> Int? {
        let frames = lowest.exchange(.max, ordering: .relaxed)
        return frames == .max ? nil : frames
    }

    /// Gives up what waits, on the reader's side, for an output that is about to start again: sound from before it stopped is not played
    /// after it, and the writer has the whole ring again. Returns the frames given up.
    ///
    /// Called with the output stopped, but a callback of the stopped engine may still be on its way out. `read` has one owner at a time all
    /// the same: the callback plays silence instead of waiting for this, and this waits for the callback, which only copies one block.
    @discardableResult
    func dropQueued() -> Int {
        while reading.exchange(true, ordering: .acquiring) { sched_yield() }
        defer { reading.store(false, ordering: .releasing) }
        let written = self.written.load(ordering: .acquiring)
        let waiting = written - read.load(ordering: .relaxed)
        begin = written
        read.store(written, ordering: .releasing)
        lowest.store(.max, ordering: .relaxed)
        return waiting / channels
    }

    /// Appends interleaved samples (a multiple of `channels` values). Only one thread writes.
    public func write(_ samples: UnsafeBufferPointer<Float>) {
        submitted.wrappingAdd(samples.count, ordering: .relaxed)
        guard let source = samples.baseAddress else { return }
        let capacity = storage.count
        let written = self.written.load(ordering: .relaxed)
        let free = capacity - (written - self.read.load(ordering: .acquiring))
        let count = min(samples.count, free - free % channels)
        if count < samples.count { overflowFrames.wrappingAdd((samples.count - count) / channels, ordering: .relaxed) }
        guard count > 0 else { return }
        let start = written % capacity
        let first = min(count, capacity - start)
        (storage.baseAddress! + start).update(from: source, count: first)
        storage.baseAddress!.update(from: source + first, count: count - first)
        self.written.store(written + count, ordering: .releasing)
    }

    /// Fills `output` (interleaved) with the oldest samples, in whole frames, and returns how many values were real;
    /// the rest is silence. Only one thread reads; it neither waits nor allocates.
    @discardableResult
    public func read(into output: UnsafeMutableBufferPointer<Float>) -> Int {
        guard let destination = output.baseAddress else { return 0 }
        guard !reading.exchange(true, ordering: .acquiring) else {
            output.update(repeating: 0)
            return 0
        }
        defer { reading.store(false, ordering: .releasing) }
        let capacity = storage.count
        let written = self.written.load(ordering: .acquiring)
        var read = self.read.load(ordering: .relaxed)
        let stale = written - maxFrames * channels - read
        if stale > 0 {
            staleFrames.wrappingAdd(stale / channels, ordering: .relaxed)
            read += stale
        }
        let count = min(output.count - output.count % channels, written - read)
        let missing = output.count - output.count % channels - count
        if written > begin && missing > 0 {
            underruns.wrappingAdd(1, ordering: .relaxed)
            silence.wrappingAdd(missing / channels, ordering: .relaxed)
        }
        let start = read % capacity
        let first = min(count, capacity - start)
        destination.update(from: storage.baseAddress! + start, count: first)
        (destination + first).update(from: storage.baseAddress!, count: count - first)
        (destination + count).update(repeating: 0, count: output.count - count)
        self.read.store(read + count, ordering: .releasing)
        if written > begin { lowest.min((written - read - count) / channels, ordering: .relaxed) }
        return count
    }
}
