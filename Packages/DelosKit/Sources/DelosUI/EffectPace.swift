import QuartzCore
import SwiftUI

/// The rate effects draw at (owner, 2026-12-25; `ui/EffectPace.kt` of DELOS for Android): what the player moves, and every transition that
/// belongs to it (the light that crosses the focused cover, the game background's change), runs at the display's own rate; what loops for
/// decoration (the game background's tilt, animated backgrounds, pulses, bobbing glyphs, the highlight round Play) at most about ``AmbientSchedule/rate`` times a second, in whole steps of the display's frames
/// (``AmbientSchedule/period(fps:refresh:)``). Each driver is told in its own way: a display link and a Core Animation animation by this range,
/// a `TimelineView` by ``AmbientSchedule`` or ``AmbientSchedule/interval``, a SwiftUI animation by ``SwiftUI/Animation/atEffectPace()``.
extension CAFrameRateRange {
    @MainActor static func effect(fps: Double = AmbientSchedule.rate) -> CAFrameRateRange {
        let rate = Float(1 / AmbientSchedule.period(fps: fps, refresh: AmbientSchedule.displayRefresh))
        return CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }
}

extension Animation {
    /// This animation as an effect draws it (`EffectPace.kt:56 · atEffectPace`): the same values, a new one every ``AmbientSchedule/interval``.
    /// Unchanged on a display of 60 Hz.
    @MainActor func atEffectPace() -> Animation {
        let refresh = AmbientSchedule.displayRefresh
        guard let interval = AmbientSchedule.interval(refresh: refresh) else { return self }
        return Animation(PacedAnimation(base: self, interval: interval, slack: 0.25 / Double(refresh)))
    }
}

/// [base] asked only for the times that are whole steps of [interval] seconds: between them SwiftUI gets the same value and draws nothing.
struct PacedAnimation: CustomAnimation {
    let base: Animation
    let interval: Double
    /// A frame that comes this much too soon still counts as its step's.
    let slack: Double

    func time(_ time: TimeInterval) -> TimeInterval { ((time + slack) / interval).rounded(.down) * interval }

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        base.animate(value: value, time: self.time(time), context: &context)
    }
}
