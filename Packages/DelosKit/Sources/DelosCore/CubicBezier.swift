import Foundation

/// A CSS `cubic-bezier` timing curve (`CubicBezierEasing` of Compose): the time is solved for x, the progress is y. The
/// interface's motion (`Motion` of DelosUI) and the renderer's own movements (``LetterboxTrim`` of DelosMedia) share it.
public struct CubicBezier: Sendable {
    public let x1: Double, y1: Double, x2: Double, y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// CSS `ease`: colors, opacities and the stream picture's letterbox trim.
    public static let ease = CubicBezier(0.25, 0.1, 0.25, 1)

    /// The eased progress at the linear [fraction] (0…1).
    public func callAsFunction(_ fraction: Double) -> Double {
        if fraction <= 0 { return 0 }
        if fraction >= 1 { return 1 }
        // Bisection on x(t): monotonic for x1, x2 in 0…1, exact to well below a pixel in 24 steps
        var low = 0.0, high = 1.0, t = fraction
        for _ in 0..<24 {
            t = (low + high) / 2
            if Self.curve(t, x1, x2) < fraction { low = t } else { high = t }
        }
        return Self.curve(t, y1, y2)
    }

    private static func curve(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
    }
}
