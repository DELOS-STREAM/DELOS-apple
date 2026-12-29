import CoreGraphics
import Foundation
import simd

/// Where the launch tunnel steps back behind the information: the block's middle and half its size, in heights of the screen from the screen's
/// middle (`TunnelText.kt:27`). The tunnel makes room, never the text: it is darkened there as a whole, so its lines and colours stay, down to
/// the light at which even its white leaves the dimmest line ``contrast`` : 1 (``ceiling(_:)``); a particle keeps `.008` of its light.
///
/// The place has no shape to see (``behind(_:_:)``): whole under the lines, nothing at its bounds, eased in and out between them without a bend.
struct TunnelText: Equatable, Sendable {
    var x, y, halfWidth, halfHeight: Double

    /// Until the block is measured: a title, the lines, the bar and the percentage on a 1920 × 1080 stage.
    static let usual = TunnelText(x: 0, y: 0.312, halfWidth: 0.3, halfHeight: 0.11)
    static let contrast = 4.5
    /// What the scene leaves for particles that lie over each other, a share of white as the screen's values count it.
    private static let dustRoom = 0.026
    private static let padding = 0.015
    /// No narrower than this to each side, whatever the lines say.
    private static let leastHalfWidth = 0.2
    /// The time in which the place follows a block that grows or shrinks, in seconds.
    private static let follows = 0.15

    /// The place of the information at [block] in a scene of [size].
    init(block: CGRect, in size: CGSize) {
        guard size.height > 0, block.height > 0 else { self = .usual; return }
        self.init(x: (block.midX - size.width / 2) / size.height, y: block.midY / size.height - 0.5,
                  halfWidth: max(Self.leastHalfWidth, block.width / size.height / 2 + Self.padding),
                  halfHeight: block.height / size.height / 2 + Self.padding)
    }

    init(x: Double, y: Double, halfWidth: Double, halfHeight: Double) {
        (self.x, self.y, self.halfWidth, self.halfHeight) = (x, y, halfWidth, halfHeight)
    }

    /// [share] of the way to [target].
    func towards(_ target: TunnelText, _ share: Double) -> TunnelText {
        TunnelText(x: x + (target.x - x) * share, y: y + (target.y - y) * share, halfWidth: halfWidth + (target.halfWidth - halfWidth) * share,
                   halfHeight: halfHeight + (target.halfHeight - halfHeight) * share)
    }

    /// How much of the way to a new place one frame of [dt] seconds goes.
    static func follow(_ dt: Double) -> Double { 1 - exp(-min(max(dt, 0), LaunchTravel.maxStep) / follows) }

    /// How far the tunnel steps back at ([px], [py]), 1 under the lines and exactly 0 from its bounds on: `textShade` of Tunnels.metal, for tests.
    func behind(_ px: Double, _ py: Double) -> Double {
        let hole = 0.08, aside = abs(px - x), up = y - py
        let t = LaunchLook.unit((aside - hole) / (halfWidth - hole)), ends = t * t * (3 - 2 * t)
        let from = halfHeight * 0.68 * (1 - ends * 0.65)
        let fall = up > 0 ? (up - from) / (halfHeight + 0.085 + ends * 0.075 - from) : (-up - halfHeight) / 0.26
        return (1 - LaunchLook.smootherstep(fall)) * (1 - LaunchLook.smootherstep((aside - halfWidth) / 0.30))
    }

    /// The brightest (luminance) the scene may be behind the information whose dimmest line is [ink].
    static func ceiling(_ ink: RGBA) -> Double {
        let whole = max((Legibility.luminance(ink) + 0.05) / contrast - 0.05, 0)
        return pow(max(pow(whole, 1 / 2.2) - dustRoom, 0.05), 2.2)
    }

    var vector: SIMD4<Float> { SIMD4(Float(x), Float(y), Float(halfWidth), Float(halfHeight)) }
}
