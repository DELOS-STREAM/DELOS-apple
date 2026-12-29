import DelosCore
import Foundation
import SwiftUI

/// The motion language of DELOS for Android (`Motion` in `shell/ui/Motion.kt`), as far as the ported screens use it:
/// durations in milliseconds, the easings and the arithmetic of a staggered entrance.
enum Motion {
    /// The prototype's `--ease-out`: entrances.
    static let easeOut = CubicBezier(0.16, 1, 0.3, 1)
    /// The prototype's `--ease-spring`: a little overshoot (focus, pops).
    static let easeSpring = CubicBezier(0.34, 1.56, 0.64, 1)
    /// `--ease-in`: everything that leaves.
    static let easeIn = CubicBezier(0.5, 0, 0.75, 0)
    /// CSS `ease`: colors and opacities.
    static let ease = CubicBezier.ease
    /// CSS `ease-in-out` (Android `Motion.EaseInOut`, ui/Motion.kt:41): a breathing gap closing.
    static let easeInOut = CubicBezier(0.42, 0, 0.58, 1)

    /// The online pulse (`.online-ring`, Android's `pulse` and `focusPulse`): one wave every 2.4 s, eased out; 0 as a wave
    /// starts, 1 as it ends. The ring grows with it and fades as `1 - wave`.
    static func onlinePulse(at date: Date) -> Double {
        easeOut(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4)
    }

    static let exit = 240.0
    /// Every color token when the theme changes (``ThemeFade``; Colors.kt `animateDelosColors`).
    static let theme = 600.0
    /// A scrim fading in (`Motion.SCRIM`).
    static let scrim = 420.0
    /// Focus: the spring of a scale, a ring, a lifted element (`Motion.FOCUS`).
    static let focus = 420.0
    /// The focus ring's alpha arriving and leaving.
    /// The focus ring gliding to the next element (`Motion.RING`).
    static let ring = 560.0
    static let ringIn = 140.0
    static let ringOut = 110.0
    /// Regular and Fill glyphs of an icon cross-fade this long.
    static let iconFill = 350.0
    /// A choice value slides out of the way of the next one, and the chevron on that side nudges.
    static let valueSlide = 300.0
    static let chevronBump = 320.0
    static let valueSlideDistance = 22.0
    static let chevronBumpDistance = 7.0
    /// The press of an activation (A, Return, a tap, a click; ``View/pressLook(_:)``, the same for every interactive
    /// element): the element squeezes to ``pressScale`` of its size at rest in ``press`` ms on the spring, stays
    /// ``pressHold`` ms, and springs back in the focus's ``focus`` ms; meanwhile its glow pulses to ``pressGlow`` times its
    /// blur (owner's #16: 0.96 and a glow pulse, the DELOS press rather than a system highlight). A tap or a click runs its
    /// action once the squeeze has landed, so the press is seen before the screen changes.
    static let press = 120.0
    static let pressHold = 130.0
    static let pressGlow = 1.6
    /// The light hover (tier 2, ``View/hoverLook()``) of an element without a focus ring: it brightens by ``hoverTint`` and
    /// lifts to ``hoverScale``, in ``ringIn`` ms and out in ``ringOut``.
    static let hoverTint = 0.08
    static let hoverScale = 1.03
    static let fade = 280.0
    /// Home's info row changing to another game (owner, 2026-12-15; prototype `build/home-info-proto`; Motion.kt `INFO_OUT`,
    /// `INFO_IN_DELAY`): a fade-through on ``ease``, the old streaming time and badges leave in ``infoOut``, the new ones fade in over
    /// ``fade`` from ``infoInDelay`` (two texts at half strength would read as one garbled line). What moves (the badges' x, the title
    /// box's width) follows the geometry spring (``geometrySpring``).
    static let infoOut = 120.0
    static let infoInDelay = 80.0
    /// A grid that takes another number of tiles a row scales by this share of the real change of size while it fades through (``ZoomThrough``; owner,
    /// 2026-12-29).
    static let zoomShare = 1.0 / 3

    /// How far a leaving sheet scales when its tiles become [ratio] times as large; the arriving one starts at the inverse (Android `zoomScale`).
    static func zoomScale(_ ratio: Double) -> Double { ratio >= 1 ? 1 + (ratio - 1) * zoomShare : 1 / (1 + (1 / ratio - 1) * zoomShare) }
    /// Single focus steps closer than this (ms) are a run: Home's info block holds its game through the run and fades through to the
    /// focused one once no step came for ``infoHoldSettle`` ms (owner, 2026-12-21; DELOS-apple#102). A held direction waits for its
    /// release instead (``HomeFollow``).
    static let infoHoldStep = 200.0
    static let infoHoldSettle = 120
    /// Along with that fade-through the info row and the title slide ``infoSlide`` stage pixels in the direction of the move
    /// (owner, 2026-12-15; Motion.kt `INFO_SLIDE`, `TITLE_IN`, `TitleEase`): to the next cover the old row leaves sliding left and
    /// the new one (and the title) arrive from the right, to the previous one mirrored (``infoTravel(from:to:slides:)``); on
    /// ``titleEase``, the title's own entrance curve (it settles over ``titleIn``). Reduced motion keeps the fade only; Apple TV
    /// slides as the iPad does (Android's TV keeps the fade for its slow boxes; owner, 2026-12-16).
    static let infoSlide = 32.0
    static let titleIn = 800.0
    /// The title's and the info row's slide: ease-out without overshoot, a long soft landing.
    static let titleEase = CubicBezier(0.3, 0, 0.2, 1)

    /// Which way Home's title and info row slide when the focus goes from cover [from] to cover [to] (their places in the row; -1:
    /// unknown): 1 the new one comes in from the right (a cover further on), -1 from the left, 0 no slide (the same cover, an
    /// unknown one, or no [slides]: reduced motion) (Motion.kt `infoTravel`).
    static func infoTravel(from: Int, to: Int, slides: Bool) -> Int {
        !slides || from < 0 || to < 0 ? 0 : (to > from ? 1 : to < from ? -1 : 0)
    }
    static let rowFocus = 520.0
    static let popIn = 560.0
    /// A tip bubble (``View/bubble(_:tip:leaving:)``, Motion "Bubble"; owner, 2026-12-19, variant 6 "tap onto the cover"; Motion.kt
    /// `BUBBLE_*`, `RIPPLE_*`, `SHIMMER_MS`): it taps into place out of its pointer's tip from ``bubbleFrom`` on ``bubbleSpring``, opaque
    /// after ``bubbleAlphaIn``; a ripple runs out from the tip (``rippleMs`` to ``rippleReach``, a second ``rippleDelay`` later) and a
    /// soap-film shimmer once round the rim (``shimmerMs``); it shrinks to ``bubbleOutTo`` and fades over ``bubbleOut``.
    static let bubbleFrom = 0.82
    /// Slower and softer than a pop, so it is seen (owner, 2026-12-19: "too fast to notice").
    static let bubbleSpring = Animation.spring(Spring(mass: 1, stiffness: 200, damping: 2 * 0.45 * (200.0).squareRoot()))
    static let bubbleAlphaIn = 160.0
    static let bubbleOut = 200.0
    static let bubbleOutTo = 0.88
    static let rippleMs = 1000.0
    static let rippleDelay = 120.0
    static let rippleReach = 320.0
    static let shimmerMs = 1000.0
    /// A first-use hint shows this long after its screen is ready, its entrance settled (`Motion.kt · HINT_DELAY`; owner, 2026-12-19).
    static let hintDelay = 500.0
    static let cardFadeIn = popIn * 0.6
    /// The rows of a page or a menu rise one after the other: the first after ``rowDelay``, then ``staggerRow`` apart.
    static let rowDelay = 120.0
    static let staggerRow = 46.0
    static let rowIn = 420.0
    /// A menu's rows start sooner than a page's.
    static let menuDelay = 60.0
    static let pillPop = 460.0
    static let staggerCap = 8
    /// What comes and goes with another setting (Android `Motion.INSET_ROW_DELAY`, `INSET_ROW_IN`, `INSET_ROW_OUT`; an impact
    /// chips line, ``ImpactChips``): it fades in over ``insetRowIn`` on the ease-out ``insetRowDelay`` after its room starts opening
    /// on ``geometrySpring``, and out over ``insetRowOut`` on the ease-in.
    static let insetRowDelay = 110.0
    static let insetRowIn = 340.0
    static let insetRowOut = 140.0
    /// An inset group (``InsetGroup``; Android `Motion.INSET_CLOSE_DELAY`, `INSET_RISE`): closing, it starts ``insetCloseDelay`` after
    /// its rows start fading; opening, its rows rise ``insetRise`` stage pixels as they fade in.
    static let insetCloseDelay = 90.0
    static let insetRise = 12.0

    /// How far an entering element rises (stage pixels).
    static let rise = 18.0
    static let pressScale = 0.96
    static let popFromScale = 0.86
    static let popFromPill = 0.6
    static let dialogFromScale = 0.96

    /// A box that rolls up to its header and unrolls again (the Full statistics under the stream menu, #162; Android
    /// `Motion.ROLL_STEP`, ui/Motion.kt:152-163): its second part (the box after the readings sank, or the readings after the
    /// box grew) starts this long after the first. The box takes ``popIn``, the readings ``rowIn`` ``staggerRow`` apart, all
    /// on ``easeSpring``.
    static let rollStep = 260.0
    /// Stage pixels a rolling box springs past its end height: taller when it unrolls, shorter when it rolls up.
    static let rollBounce = 8.0
    /// The most ``easeSpring`` overshoots, as a share of its distance (about .098); a rolling box is ``rollBounce`` past its
    /// end there.
    static let springPeak: Double = (1..<200).map { easeSpring(Double($0) / 200) }.max()! - 1

    /// A progress that moves on step by step (the device benchmark's ring, owner 2026-12-14; Android `Motion.STEP_STIFFNESS`,
    /// `STEP_DAMPING`, ui/Motion.kt:152-155): a physical spring of this stiffness (mass 1) and damping ratio, slow, overshooting
    /// and settling back, so each step reads as a bounce (``StepSpring``).
    static let stepStiffness = 25.0
    static let stepDamping = 0.65

    /// The Mac's mouse wheel (owner, 2026-12-14; the DELOS website's `SCROLL_STIFFNESS`, `SCROLL_DAMPING` and a line of
    /// `deltaMode` 1, DELOS-web `app.js`): each notch moves the scroll target ``wheelLine`` points and the content follows on
    /// a spring of this stiffness and damping (mass 1; a little below critical damping, a soft overshoot) (``WheelSpring``).
    static let wheelStiffness = 56.0
    static let wheelDamping = 12.0
    static let wheelLine = 64.0
    /// The wheel's acceleration (``WheelBoost``) follows its smoothed speed (owner, 2026-12-14: a slow roll was slow and a little
    /// faster jumped; Motion.kt WHEEL_BOOST_*): up to ``wheelBoostFrom`` lines a second a plain notch, every ``wheelBoostPer``
    /// lines a second more one notch's worth more, up to ``wheelBoostMax`` times; a pause of ``wheelBoostReset`` s starts again.
    static let wheelBoostFrom = 10.0
    static let wheelBoostPer = 12.0
    static let wheelBoostMax = 3.5
    static let wheelBoostReset = 0.25

    /// The eased progress of an animation of [duration] ms that starts [delay] ms after 0, at [time] ms.
    static func progress(_ time: Double, delay: Double, duration: Double, _ easing: CubicBezier) -> Double {
        easing(min(max((time - delay) / duration, 0), 1))
    }

    /// The prototype's `--ease-spring` over [ms] milliseconds, as a SwiftUI animation (overshoots a little).
    static func spring(_ ms: Double) -> Animation { .timingCurve(0.34, 1.56, 0.64, 1, duration: ms / 1000) }
    /// Compose's default `tween(ms)` easing, FastOutSlowIn (`CubicBezierEasing(.4, 0, .2, 1)`), over [ms] milliseconds.
    static func fastOutSlowIn(_ ms: Double) -> Animation { .timingCurve(0.4, 0, 0.2, 1, duration: ms / 1000) }
    /// The prototype's `--ease-out` over [ms] milliseconds.
    static func out(_ ms: Double) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: ms / 1000) }

    static func lerp(_ from: Double, _ to: Double, _ fraction: Double) -> Double { from + (to - from) * fraction }
}

/// The lighter look of Home's cover row on the Mac and Apple TV (owner, 2026-12-21, DELOS-apple#102: the full look stuttered when the
/// focus stepped fast on a 4K 144 Hz TV): the Game info chip is a dark pill without Liquid Glass, the focused cover's glow is a plain
/// shadow instead of the blurred, masked spread glow and the light sweep is off. The row's faded ends keep the dissolve (owner,
/// 2026-12-21: no visible cost). The focus scale, ring and pulse stay. iPad and iPhone keep the full look.
/// Not the light look of weak Apple TVs (``LightLook``), which adds to this one.
enum PlainCovers {
    #if os(macOS) || os(tvOS)
    static let on = true
    #else
    static let on = false
    #endif
}
