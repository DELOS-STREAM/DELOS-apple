#if DELOS_XBOX
import Foundation

/// Plays the console's rumbles (9.6; XboxRumblePlayer.kt) through `play`, which holds a level until the next one: an effect ends by itself after
/// its duration, a repeated one starts again after its pause, and a new effect of the same controller takes its place. All motors at 0 are a
/// stop, whatever times come with it. Games send 2550 ms with 235 repeats, the controllers' way to say "until I say otherwise" (ten minutes): it
/// is held in long pieces, so the motors do not start anew every 2.5 s.
final class XboxRumblePlayer: @unchecked Sendable {
    /// The four motors of a controller, 16 bits each.
    typealias Play = @Sendable (_ pad: Int, _ left: UInt16, _ right: UInt16, _ leftTrigger: UInt16, _ rightTrigger: UInt16) -> Void

    private let clock: any XboxClock
    private let play: Play
    private let lock = NSRecursiveLock()
    private var pending: [(any XboxCloseable)?] = Array(repeating: nil, count: XboxChannels.maxControllers)
    /// Counts the plans of a controller: only the newest one's end acts.
    private var plan = [Int](repeating: 0, count: XboxChannels.maxControllers)
    private var playing = [Bool](repeating: false, count: XboxChannels.maxControllers)
    private var closed = false

    init(_ clock: any XboxClock, _ play: @escaping Play) { (self.clock, self.play) = (clock, play) }

    func rumble(_ rumble: XboxRumble) {
        lock.withLock {
            guard !closed, pending.indices.contains(rumble.pad) else { return }
            forget(rumble.pad)
            if rumble.left == 0 && rumble.right == 0 && rumble.leftTrigger == 0 && rumble.rightTrigger == 0 || rumble.durationMs == 0 { still(rumble.pad) }
            else { cycle(rumble, rumble.repeats) }
        }
    }

    private func forget(_ pad: Int) {
        pending[pad]?.close()
        pending[pad] = nil
        plan[pad] += 1
    }

    private func later(_ pad: Int, _ ms: Int, _ action: @escaping @Sendable () -> Void) {
        plan[pad] += 1
        let own = plan[pad]
        pending[pad] = clock.later(Int64(ms)) { [self] in lock.withLock { if !closed && plan[pad] == own { action() } } }
    }

    private func cycle(_ rumble: XboxRumble, _ repeats: Int) {
        playing[rumble.pad] = true
        play(rumble.pad, Self.level(rumble.left), Self.level(rumble.right), Self.level(rumble.leftTrigger), Self.level(rumble.rightTrigger))
        let joined = rumble.delayMs == 0 ? min(repeats, Self.heldMs / rumble.durationMs) : 0
        later(rumble.pad, rumble.durationMs * (1 + joined)) { [self] in
            let left = repeats - joined
            if left > 0, rumble.delayMs == 0 { cycle(rumble, left - 1); return }
            still(rumble.pad)
            forget(rumble.pad)
            if left > 0 { later(rumble.pad, rumble.delayMs) { [self] in cycle(rumble, left - 1) } }
        }
    }

    private func still(_ pad: Int) {
        guard playing[pad] else { return }
        playing[pad] = false
        play(pad, 0, 0, 0, 0)
    }

    /// Percent to the 16 bits of the app's motors.
    private static func level(_ percent: Int) -> UInt16 { UInt16(min(max(percent, 0), 100) * 65535 / 100) }

    func close() {
        lock.withLock {
            closed = true
            for pad in pending.indices {
                forget(pad)
                still(pad)
            }
        }
    }

    /// A longer effect is played again before the app's motors would stop by themselves.
    private static let heldMs = 25_000
}
#endif
