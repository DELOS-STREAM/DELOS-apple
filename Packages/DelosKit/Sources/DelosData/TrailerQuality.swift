import Foundation

/// The quality a Steam trailer plays at, on every platform (owner, 2026-12-04; Android `TrailerQuality.kt`): the best
/// variant from the start, whatever the screen's size; only when the connection cannot keep up does it step down, one
/// variant per stall and never back up. A stall is the trailer running dry after it played (re-buffering that no seek and
/// no step caused), or the part loaded ahead draining below ``resumeAheadMs`` after it once held that much.
///
/// The trailer player (`OverviewNativePlayback`) orders its variants with ``ladder(_:pixels:bitrate:)``, plays ``rung`` of
/// it and feeds its state to ``update(playing:buffering:aheadMs:loadedToEnd:)`` whenever it reads it; when that returns
/// true it switches to the new ``rung`` at the position it is at.
public final class TrailerQuality {
    /// Media3's DefaultLoadControl.DEFAULT_BUFFER_FOR_PLAYBACK_AFTER_REBUFFER_MS: what a trailer needs ahead to play on.
    public static let resumeAheadMs: Int64 = 5_000

    /// The variant playing: 0 is the best, each one after it a step down.
    public private(set) var rung = 0

    /// How many variants the trailer has; 1 (nothing to step down to) until the player knows them.
    public var rungs = 1 {
        didSet {
            rungs = max(rungs, 1)
            rung = min(rung, rungs - 1)
        }
    }

    /// The trailer has played since the start, the last seek or the last step: re-buffering now is a stall.
    private var played = false

    /// The part loaded ahead has held ``resumeAheadMs`` since then: draining below it is a stall.
    private var filled = false

    public init() {}

    /// A seek (or the start again): the re-buffering that follows is the jump's, not a stall, and the part ahead fills anew.
    public func restart() {
        played = false
        filled = false
    }

    /// The player's state now. [playing]: it plays; [buffering]: it waits for data while it should play (neither while
    /// paused); [aheadMs]: what is loaded ahead of the position; [loadedToEnd]: the rest of the trailer is loaded. True when
    /// the trailer stalled and stepped down: the player switches to ``rung`` where it is.
    public func update(playing: Bool, buffering: Bool, aheadMs: Int64, loadedToEnd: Bool) -> Bool {
        if buffering { return played && stepDown() }
        if !playing { return false }
        played = true
        if loadedToEnd { return false }
        if aheadMs >= Self.resumeAheadMs {
            filled = true
        } else if filled {
            return stepDown()
        }
        return false
    }

    private func stepDown() -> Bool {
        if rung >= rungs - 1 { return false }
        rung += 1
        restart()
        return true
    }

    /// [variants] best first: the most pixels, then the most bits per second; equal ones keep their order.
    public static func ladder<T>(_ variants: some Sequence<T>, pixels: (T) -> Int64, bitrate: (T) -> Int64) -> [T] {
        variants.enumerated()
            .map { (index: $0.offset, element: $0.element, pixels: pixels($0.element), bitrate: bitrate($0.element)) }
            .sorted { a, b in
                if a.pixels != b.pixels { return a.pixels > b.pixels }
                if a.bitrate != b.bitrate { return a.bitrate > b.bitrate }
                return a.index < b.index
            }
            .map(\.element)
    }
}
