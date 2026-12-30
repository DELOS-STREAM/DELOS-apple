import Foundation
import simd

/// The part of the classic tunnel that is the same for every pixel of a frame: where its streaks and clouds are and how they are lit. Android's
/// `CLASSIC` (`TunnelScenes.android.kt`) works this out at every pixel, number for number the same; Tunnels.metal draws from it (`today`).
enum ClassicTunnel {
    typealias Four = SIMD4<Float>
    private static let streaks = 24, puffs = 12
    static let streakLength: Float = 0.78, aberration: Float = 0.0016

    /// `ClassicUniforms` of Tunnels.metal: three vectors for each streak, then four for each puff.
    static func uniforms(_ shades: TunnelColours.Shades, time: Float, travel: Float, progress: Float, opening: Float) -> [Four] {
        func colour(_ c: RGBA, _ strength: Float) -> SIMD3<Float> { SIMD3(Float(c.red), Float(c.green), Float(c.blue)) * strength }
        let ground = colour(shades.deep, 0.45), gold = colour(shades.accent, 1.5), cyan = colour(shades.main, 1.3), indigo = colour(shades.third, 1)
        func hash(_ n: Int) -> Float { TunnelHash.of(UInt32(n)) }
        func fract(_ x: Float) -> Float { x - x.rounded(.down) }
        func ramp(_ a: Float, _ b: Float, _ x: Float) -> Float { simd_smoothstep(a, b, x) }
        var all: [Four] = []
        all.reserveCapacity(streaks * 3 + puffs * 4)

        for i in 0..<streaks {
            let angle = hash(i + 1) * 6.2831853
            let z = fract(hash(i + 19) + travel * (0.12 + hash(i + 53) * 0.10))
            let radius = 0.045 + pow(z, 2.8) * 2.1
            let tail = radius * (0.06 + progress * progress * streakLength + opening * 1.1)
            let gain = 1.7 * ramp(0.04, 0.16, radius) * (1 - ramp(1.8, 4, radius)) * (0.45 + 0.8 * progress)
            let light = i % 6 == 0 ? gold : i % 6 == 5 ? indigo : cyan
            all.append(Four(abs(cos(angle)), sin(angle), radius, tail))
            all.append(Four(light * gain, 1 / (0.0005 + radius * 0.0008)))
            all.append(Four(SIMD3(0.08, 0.015, 0.16) * gain, aberration * radius))
        }

        for j in 0..<puffs {
            // Independent seeds, one jittered angular stratum per puff
            let n = j * 2, f = Float(n), seed = hash(n + 231), layer = Float(n % 3)
            let z = fract(hash(n + 87) + travel * 0.04 * (0.6 + layer * 0.22))
            let angle = (f + hash(n + 141)) * 6.2831853 / 24
            let radius = 0.13 + pow(z, 1.6) * (1.05 + layer * 0.10)
            let size = (0.025 + pow(z, 1.8) * 0.19) * (0.70 + layer * 0.45)
            let pulse = pow(max(0, sin(time * (1.35 + seed * 0.55) + seed * 31)), 5), envelope = pow(max(0, sin(z * 3.14159265)), 1.5)
            all.append(Four(cos(angle) * radius, sin(angle) * radius, 1 / (size * (1.5 + seed * 0.8)), 1 / (size * (0.7 + seed * 0.35))))
            all.append(Four(seed * 11, seed * 7, seed * 13, seed * 9))
            all.append(Four(simd_mix(ground * 0.075, indigo * 0.012, SIMD3(repeating: seed)), envelope * 0.20 * (1.35 + pulse * 0.11)))
            all.append(Four(simd_mix(indigo, cyan, SIMD3(repeating: seed)) * (envelope * 0.028 * (0.5 + 0.5 * pulse)), seed * 17))
        }
        return all
    }
}
