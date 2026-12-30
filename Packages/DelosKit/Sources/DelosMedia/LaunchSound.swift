import Dispatch
import Foundation
import Synchronization

/// The game is heard only when its picture is seen (owner, 2026-12-29; `LaunchSound.kt:12`): while a start's launch scene covers the stream its
/// sound is silent, and it rises with the opening. The one owner of that gain: a launch scene takes a ``Hold``, the stream's sound output
/// follows it (``LaunchFade``). Only the volume; decoding, buffers and the clock run as ever.
public enum LaunchSound {
    /// A scene that is stopped from drawing (the app in the background) cannot open: after this long the sound is there whatever it does.
    static let longest: UInt64 = 25_000_000_000
    /// What a stream that ends still plays stays behind its scene; nothing of it is left after this.
    static let ends: UInt64 = 2_000_000_000

    private static let current = Mutex<Hold?>(nil)

    /// A start begins: silent from now on. A scene that was there before has no say any more.
    public static func hold() -> Hold {
        let hold = Hold()
        current.withLock { $0 = hold }
        return hold
    }

    /// The gain now, 0 to 1; 1 without a scene.
    static func gain(at now: UInt64) -> Float { current.withLock { $0 }?.gain(at: now) ?? 1 }

    /// The gain at [opening], when the picture is seen from [from] on: silent until then, full at the end, and as much louder with every step.
    /// Loudness goes with the amplitude to the power of .6 (Stevens), so half way it is half as loud: 10 dB below.
    static func rise(opening: Double, from: Double) -> Float {
        guard opening < 1 else { return 1 }
        return Float(pow(min(max((opening - from) / (1 - from), 0), 1), 1 / 0.6))
    }

    public final class Hold: Sendable {
        private struct State {
            var gain: Float = 0
            var until: UInt64?
        }
        private let state = Mutex(State())

        /// The connection stands: from here on it cannot stay silent for ever.
        public func connected(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
            state.withLock { if $0.until == nil { $0.until = now + LaunchSound.longest } }
        }

        /// A stream that waited in the background is back: what it waited does not count (Android's return is a new start with a hold of its own).
        public func takenBack(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
            state.withLock { if $0.until != nil { $0.until = now + LaunchSound.longest } }
        }

        public func opening(_ opening: Double, from: Double) {
            state.withLock { $0.gain = max($0.gain, LaunchSound.rise(opening: opening, from: from)) }
        }

        /// The scene is gone, however it went.
        public func full() { state.withLock { $0.gain = 1 } }

        /// The stream ends behind its scene.
        public func ends(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
            state.withLock { $0.until = min($0.until ?? .max, now + LaunchSound.ends) }
        }

        func gain(at now: UInt64) -> Float {
            state.withLock { state in state.until.map { now >= $0 } == true ? 1 : state.gain }
        }
    }
}

/// Puts ``LaunchSound``'s gain on a stream's samples, without a step that would click. One output's; its decoding thread only.
struct LaunchFade {
    /// From silent to full at the least: what has no opening comes softly too.
    static let shortest: Float = 0.05
    private var applied: Float?

    /// [samples]: interleaved, changed in place.
    mutating func apply(_ samples: UnsafeMutableBufferPointer<Float>, channels: Int, rate: Int, now: UInt64) {
        let wanted = LaunchSound.gain(at: now), from = applied ?? wanted
        applied = from
        let frames = samples.count / channels
        guard frames > 0, from != 1 || wanted != 1 else { return }
        if from == 0, wanted == 0 { return samples.update(repeating: 0) }
        let most = Float(frames) / (Float(rate) * Self.shortest), to = from + min(max(wanted - from, -most), most)
        for frame in 0..<frames {
            let gain = from + (to - from) * Float(frame + 1) / Float(frames)
            for i in frame * channels..<(frame + 1) * channels { samples[i] *= gain }
        }
        applied = to
    }
}
