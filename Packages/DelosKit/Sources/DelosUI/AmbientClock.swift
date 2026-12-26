#if !os(macOS)
import DelosMedia
#endif
import SwiftUI

/// The one clock of the shell's ambient motion (the animated background, the game background's tilt and loop, the focus
/// and online pulses, spinners, the charging battery): at most ``rate`` frames a second, every view on the SAME instants.
///
/// Each of these used its own `.animation` timeline, some at the display's full rate. On a 120 or 144 Hz screen the window
/// then committed a frame at almost every refresh, at instants that did not line up (60, 30 and 144 Hz), and every tick of
/// a pulse inside the cover row re-ran the row's edge dissolve. A Mac mini on a 4K TV at 144 Hz missed ~50 frames a second
/// at rest (DELOS-apple#102, owner 2026-12-20: lock the ambient motion to 60 fps at most). Aligned ticks of one period let
/// SwiftUI draw all of them in one frame; scrolling, focus moves and transitions keep the display's full rate.
struct AmbientSchedule: TimelineSchedule {
    /// The most frames a second ambient motion draws.
    static let rate = 60.0

    /// Frames a second: ``rate``, or fewer for motion that needs less (a faint background under a game's art).
    var fps: Double = AmbientSchedule.rate
    var paused = false
    /// The display's refresh rate (Hz): the ticks land on whole refreshes, see ``period(fps:refresh:)``.
    var refresh = 60

    /// Seconds between ticks for [fps] on a [refresh] Hz display: a whole number of refreshes, the fewest that keep it at or
    /// under [fps] and ``rate``. 60 fps on a 144 Hz screen would alternate 2 and 3 refreshes (a visible judder that counts as a
    /// hitch every frame); 3 refreshes (48 fps) are even. 60 and 120 Hz keep 60 fps.
    static func period(fps: Double, refresh: Int) -> Double {
        let hz = Double(max(refresh, 1))
        let target = min(fps, rate)
        return (hz / target).rounded(.up) / hz
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        if paused { return AnyIterator([startDate].makeIterator()) }
        // Low-frequency mode (an inactive or occluded window): a few frames a second are plenty
        let period = Self.period(fps: mode == .lowFrequency ? min(fps, 4) : fps, refresh: refresh)
        // Every view's ticks are multiples of the period from one epoch, so they fall on the same instants
        var next = (startDate.timeIntervalSinceReferenceDate / period).rounded(.up) * period
        return AnyIterator {
            defer { next += period }
            return Date(timeIntervalSinceReferenceDate: next)
        }
    }
}

extension TimelineSchedule where Self == AmbientSchedule {
    /// ``AmbientSchedule`` at [fps] (at most ``AmbientSchedule/rate``) on the app's display, stopped while [paused].
    @MainActor static func ambient(fps: Double = AmbientSchedule.rate, paused: Bool = false) -> AmbientSchedule {
        AmbientSchedule(fps: fps, paused: paused, refresh: AmbientSchedule.displayRefresh)
    }
}

extension AmbientSchedule {
    /// The shortest time between two frames of a decorative loop with a clock of its own, for `TimelineView(.animation(minimumInterval:))` and
    /// ``SwiftUI/Animation/atEffectPace()``: ``period(fps:refresh:)`` at ``rate``. Nil on a display that shows no more than that anyway.
    static func interval(refresh: Int) -> Double? { refresh > Int(rate) ? period(fps: rate, refresh: refresh) : nil }

    @MainActor static var interval: Double? { interval(refresh: displayRefresh) }

    /// The refresh rate of the display the app is on (60 where it cannot be read).
    @MainActor static var displayRefresh: Int {
        #if os(macOS)
        NSScreen.main?.maximumFramesPerSecond ?? 60
        #else
        AppScene.screen?.maximumFramesPerSecond ?? 60
        #endif
    }
}
