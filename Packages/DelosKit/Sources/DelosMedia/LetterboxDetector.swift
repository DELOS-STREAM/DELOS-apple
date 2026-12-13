import DelosCore
import Foundation

/// How much of a picture Ambient mode's letterbox trim cuts off (DELOS-android #289): `vertical` from its top and from its
/// bottom alike, `horizontal` from its left and from its right alike, as parts of its height and width.
public struct LetterboxInset: Equatable, Sendable {
    public var vertical: Double
    public var horizontal: Double

    public init(vertical: Double, horizontal: Double) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    public static let none = LetterboxInset(vertical: 0, horizontal: 0)
}

/// Ambient mode's letterbox detector (DELOS-android #289, DELOS for Apple first; Android `LetterboxDetector.kt` and DELOS
/// for Linux port it 1:1): black bars a game draws inside its own picture (a film-like cutscene's letterbox, a 4:3 game's
/// pillarbox) are found in the picture's luma, sampled on the GPU. A profile holds, for each row (or column) of the
/// picture, the brightest of ``samplesAcross`` samples spread across it (0 black, 1 white).
///
/// - A bar is the rows at the picture's edge whose every sample is at most ``blackLuma``. The two bars of an axis must be
///   about as thick (within ``symmetry``) and each must end at a clear edge of the picture (a sample of at least
///   ``edgeLuma`` within ``edgeDepth`` past it), so a dark scene's soft edge or a night sky is no bar. A picture that is
///   black all through or has bars thicker than ``maximumBar`` tells nothing (a fade, a loading screen). Bars thinner than
///   ``minimumBar`` are none. Both bars are cut alike, by the thinner one.
/// - The cut changes only when a new measure holds for ``settleSamples`` samples in a row, or ``releaseSamples`` when the
///   picture grows back, so nothing of the game stays hidden long. Samples that tell nothing neither count nor break a run.
/// - Hysteresis: once cut, the cut part stays cut while all of it stays at most ``contentLuma`` (compression noise, a fade
///   or a dark scene do not bring the bars back); anything brighter there is picture, and the cut gives way to it.
///
/// The renderer takes a sample at most every ``sampleInterval`` seconds, from new frames only.
struct LetterboxDetector {
    /// A sample at most this bright is black: limited-range black with compression noise (16 of 255 above black).
    static let blackLuma: Float = 0.0625
    /// Once cut, the cut part is still bars while it stays at most this bright.
    static let contentLuma: Float = 0.125
    /// The picture past a bar starts with a sample at least this bright within ``edgeDepth`` (a saturated red is 0.21).
    static let edgeLuma: Float = 0.15
    /// How deep past a bar the picture's clear edge is looked for, as a part of the axis.
    static let edgeDepth = 0.02
    /// Thinner bars are none (a few dark rows of an encoder's padding).
    static let minimumBar = 0.01
    /// Thicker bars tell nothing: a black screen, a fade or a loading screen, not a letterbox.
    static let maximumBar = 0.3
    /// The two bars of an axis differ by at most this much.
    static let symmetry = 0.01
    /// Measures this close are the same cut.
    static let tolerance = 0.004
    /// Seconds between two samples.
    static let sampleInterval = 0.1
    /// Samples in a row before a new or thicker cut is made (a second).
    static let settleSamples = 10
    /// Samples in a row before the cut gives way to the picture.
    static let releaseSamples = 3
    /// Samples across each row and each column.
    static let samplesAcross = 32

    /// The cut of one axis and the run of the measure that may replace it.
    struct Axis {
        private(set) var inset = 0.0
        private var candidate: Double?
        private var count = 0

        /// One sample of this axis's `profile`; true when the cut changed.
        mutating func observe(_ profile: [Float]) -> Bool {
            let observed: Double?
            if inset > 0, !LetterboxDetector.clear(profile, inset: inset) {
                // Picture in the cut part: the cut gives way to it
                observed = LetterboxDetector.free(profile)
            } else if let measured = LetterboxDetector.measure(profile) {
                // A cut part that is still clear stays cut
                observed = inset > 0 ? max(measured, inset) : measured
            } else {
                observed = nil
            }
            guard let observed else { return false }
            if abs(observed - inset) <= LetterboxDetector.tolerance {
                candidate = nil
                count = 0
                return false
            }
            if let candidate, abs(observed - candidate) <= LetterboxDetector.tolerance {
                count += 1
            } else {
                count = 1
            }
            candidate = observed
            guard count >= (observed < inset ? LetterboxDetector.releaseSamples : LetterboxDetector.settleSamples) else {
                return false
            }
            inset = observed
            candidate = nil
            count = 0
            return true
        }
    }

    private(set) var vertical = Axis()
    private(set) var horizontal = Axis()

    /// The cut as it stands.
    var inset: LetterboxInset { LetterboxInset(vertical: vertical.inset, horizontal: horizontal.inset) }

    /// One sample: the `rows` profile (top to bottom) and the `columns` profile (left to right). True when the cut changed.
    mutating func sample(rows: [Float], columns: [Float]) -> Bool {
        let letterbox = vertical.observe(rows)
        let pillarbox = horizontal.observe(columns)
        return letterbox || pillarbox
    }

    /// The bars of `profile`, a part of its length cut from each end; nil when the profile tells nothing.
    static func measure(_ profile: [Float]) -> Double? {
        let length = profile.count
        guard length > 0 else { return nil }
        let first = profile.firstIndex { $0 > blackLuma } ?? length
        // Black all through: a fade or a black screen
        guard first < length else { return nil }
        let last = profile.lastIndex { $0 > blackLuma } ?? 0
        let n = Double(length)
        let top = Double(first) / n, bottom = Double(length - 1 - last) / n
        guard max(top, bottom) <= maximumBar, abs(top - bottom) <= symmetry else { return nil }
        let bar = min(top, bottom)
        if bar < minimumBar { return 0 }
        // The picture starts with a clear edge after each bar
        let depth = max(1, Int((edgeDepth * n).rounded(.up)))
        let start = profile[first..<min(length, first + depth)].max() ?? 0
        let end = profile[max(0, last + 1 - depth)...last].max() ?? 0
        guard start >= edgeLuma, end >= edgeLuma else { return nil }
        return bar
    }

    /// The cut part of `profile` (`inset` of its length from each end) is all at most ``contentLuma``.
    static func clear(_ profile: [Float], inset: Double) -> Bool {
        let cut = min(profile.count / 2, Int(inset * Double(profile.count)))
        return !profile[..<cut].contains { $0 > contentLuma } && !profile[(profile.count - cut)...].contains { $0 > contentLuma }
    }

    /// The thickest cut of both ends of `profile` that is all at most ``contentLuma``; 0 below ``minimumBar``.
    static func free(_ profile: [Float]) -> Double {
        let length = profile.count
        guard length > 0 else { return 0 }
        let top = profile.firstIndex { $0 > contentLuma } ?? length
        let bottom = length - 1 - (profile.lastIndex { $0 > contentLuma } ?? -1)
        let free = Double(min(top, bottom)) / Double(length)
        return free < minimumBar ? 0 : min(free, maximumBar)
    }
}

/// Ambient mode's letterbox trim as it is shown (DELOS-android #289): it eases to each new ``LetterboxDetector`` cut over
/// ``duration`` on CSS `ease` from wherever it is, so the bars shrink away as the fill grows in, and the picture grows back
/// to its full size the same way. With reduced motion it is at once where it goes.
struct LetterboxTrim {
    /// Seconds: the interface's `Motion.RING` (560 ms).
    static let duration = 0.56

    private(set) var target = LetterboxInset.none
    private var from = LetterboxInset.none
    /// When the movement to ``target`` started; nil when it is there.
    private var start: Double?

    /// Moves to `inset` from where it is shown at `now`.
    mutating func move(to inset: LetterboxInset, at now: Double, reducedMotion: Bool) {
        guard inset != target else { return }
        from = reducedMotion ? inset : shown(at: now)
        target = inset
        start = reducedMotion ? nil : now
    }

    /// The cut shown at `now`.
    func shown(at now: Double) -> LetterboxInset {
        guard let start, now - start < Self.duration else { return target }
        let eased = CubicBezier.ease(max(0, now - start) / Self.duration)
        return LetterboxInset(
            vertical: from.vertical + (target.vertical - from.vertical) * eased,
            horizontal: from.horizontal + (target.horizontal - from.horizontal) * eased)
    }

    /// Still on its way at `now`: the picture needs drawing again even without a new frame.
    func moving(at now: Double) -> Bool { start.map { now - $0 < Self.duration } ?? false }
}
