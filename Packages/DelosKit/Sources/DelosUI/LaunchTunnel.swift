import Foundation

/// The tunnels a stream can start through (owner, 2026-12-28; prototype `build/loader-proto` of DELOS for Android; `LaunchTunnel.kt:7`), in the
/// order Tunnels.metal counts them. The names are kept on the device.
enum LaunchTunnel: String, CaseIterable, Sendable {
    case classic, gates, honeycomb, coaster, equalizer, spiral

    /// The function constant of Tunnels.metal.
    var index: Int32 { Int32(Self.allCases.firstIndex(of: self) ?? 0) }
}

/// Which tunnel comes next: drawn at random for each start of a stream, on every side alike, never the same twice in a row, also not after a
/// restart of the app (`LaunchTunnel.kt:13`). The next one is known ahead (``next(random:)``), so that it can be made ready before the player
/// starts something.
struct LaunchTunnels {
    static let lastKey = "launch_tunnel.last", nextKey = "launch_tunnel.next"
    var defaults = UserDefaults.standard

    static func pick(last: LaunchTunnel?, random: inout some RandomNumberGenerator) -> LaunchTunnel {
        LaunchTunnel.allCases.filter { $0 != last }.randomElement(using: &random) ?? .classic
    }

    private func named(_ key: String) -> LaunchTunnel? { defaults.string(forKey: key).flatMap(LaunchTunnel.init(rawValue:)) }

    /// The tunnel of the next start; the same until ``take(random:)``.
    func next(random: inout some RandomNumberGenerator) -> LaunchTunnel {
        let last = named(Self.lastKey)
        if let next = named(Self.nextKey), next != last { return next }
        let next = Self.pick(last: last, random: &random)
        defaults.set(next.rawValue, forKey: Self.nextKey)
        return next
    }

    /// The tunnel of the start that begins now.
    func take(random: inout some RandomNumberGenerator) -> LaunchTunnel {
        let tunnel = next(random: &random)
        defaults.set(tunnel.rawValue, forKey: Self.lastKey)
        defaults.removeObject(forKey: Self.nextKey)
        return tunnel
    }

    func next() -> LaunchTunnel {
        var random = SystemRandomNumberGenerator()
        return next(random: &random)
    }

    func take() -> LaunchTunnel {
        var random = SystemRandomNumberGenerator()
        return take(random: &random)
    }
}

/// What the launch tunnel is painted with, by role (`TunnelColours.kt:13`); a console's side gives its own, the PCs' comes from the player's
/// palette (``init(_:)``). The scenes and their particles take the ``shades``; the calm scene of reduced motion takes ``ground`` and ``calm``.
struct TunnelColours: Equatable, Sendable {
    /// The colours of the scenes: [deep] the dark of the walls, [main], [accent] and [third] of what shines, and nearly [white]. [glint]: a role
    /// of its own for a rare flash or one thin line; it covers what lies under it, so gold over blue never turns green.
    struct Shades: Equatable, Sendable {
        let deep, main, accent, third, white, glint: RGBA

        init(deep: RGBA, main: RGBA, accent: RGBA, third: RGBA, white: RGBA, glint: RGBA? = nil) {
            (self.deep, self.main, self.accent, self.third, self.white, self.glint) = (deep, main, accent, third, white, glint ?? accent)
        }
    }

    /// Behind everything.
    let ground: RGBA
    /// The one soft light of the calm scene (reduced motion).
    let calm: RGBA
    let shades: Shades
    /// The dimmest text that stands over the tunnel (the second text of the side's dark theme): the tunnel steps back for it.
    let ink: RGBA
    /// What the scenes' light is multiplied by: a darker blue or green needs a little more of it to be as bright.
    var gain = 1.0
    /// The share of the finest particles that are glints.
    var glints = 0.24

    init(ground: RGBA, calm: RGBA, shades: Shades, ink: RGBA, gain: Double = 1, glints: Double = 0.24) {
        (self.ground, self.calm, self.shades, self.ink, self.gain, self.glints) = (ground, calm, shades, ink, gain, glints)
    }

    /// From the hues of the player's palette; with DELOS's own they are the prototype's colours.
    init(_ colors: DelosColors) {
        self.init(ground: colors.bg, calm: colors.accent3, shades: Shades(
            deep: hsl(colors.baseHue, 62, 24), main: hsl(colors.accent2Hue, 85, 58), accent: hsl(colors.accentHue, 95, 60),
            third: hsl(colors.accent3Hue, 80, 62), white: RGBA(red: 0.93, green: 0.97, blue: 1)), ink: colors.text2)
    }

    /// `PsShell.kt:48 · PLAYSTATION_TUNNEL`.
    static let playStation = TunnelColours(ground: DelosColors.playStation(dark: true).bg, calm: .playStationGold, shades: Shades(
        deep: hsl(220, 90, 24), main: hsl(212, 100, 59), accent: hsl(200, 100, 70), third: hsl(238, 90, 68),
        white: RGBA(red: 0.90, green: 0.96, blue: 1), glint: .playStationGold), ink: DelosColors.playStation(dark: true).text2,
        gain: 1.28, glints: 0.46)

    #if DELOS_XBOX
    /// The greens of the XBOX side's wave with its white (`XboxColors.kt:10 · XBOX_TUNNEL`). Android's
    /// `line` (the wave's white, for its renderer before Android 13) has no use in the tunnels.
    static let xbox: TunnelColours = {
        func hex(_ value: Int) -> RGBA {
            RGBA(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        return TunnelColours(ground: hex(0x050805), calm: hex(0x4F9A12), shades: Shades(
            deep: hex(0x0A4F0A), main: hex(0x1A9A1A), accent: hex(0xA6DC12), third: hex(0x5DB015), white: RGBA(red: 0.95, green: 1, blue: 0.88)),
                             ink: hex(0xC6CDC4), gain: 1.12)
    }()
    #endif
}

/// What differs between the tunnels beside their scenes (`TunnelScenes.android.kt:10 · TunnelRecipe`). [pace]: the travel's share, so that a point
/// of the wall passes at the same speed in all of them; [gain]: the scene's light before the one curve. The particles: in how many [streams] (0:
/// everywhere), of which [spread] and [helix] per depth, how far from the middle they fly ([from] to [to] of the wall), and the mapping of
/// `Dust::place()` they go through ([mode], [bend]).
struct TunnelRecipe: Equatable, Sendable {
    /// How many particles a tunnel has, and the shares of motes, glints and slivers; the rest are fine points.
    static let dust = 11000
    static let motes: Float = 0.1, glints: Float = 0.025, slivers: Float = 0.02

    let pace, gain: Double
    let streams, spread, helix, from, to, mode, bend: Float

    init(_ tunnel: LaunchTunnel) {
        self = switch tunnel {
        case .classic: Self(0.61, 0.72, 0, 0.55, 0, 0.4, 0.99, 5)
        case .gates: Self(1.53, 1.06, 3, 0.9, 0.1, 0.45, 1.35, 1)
        case .honeycomb: Self(1.05, 1.14, 0, 1, 0, 0.45, 1, 0, bend: 0.15)
        case .coaster: Self(0.7, 1.22, 0, 0.6, 0, 0.2, 0.85, 4)
        case .equalizer: Self(1.22, 0.62, 0, 1, 0, 0.3, 1.15, 3)
        case .spiral: Self(0.92, 0.8, 0, 1, 0, 0.55, 1, 7, bend: 0.17)
        }
    }

    private init(_ pace: Double, _ gain: Double, _ streams: Float, _ spread: Float, _ helix: Float, _ from: Float, _ to: Float, _ mode: Float,
                 bend: Float = 0) {
        (self.pace, self.gain, self.streams, self.spread, self.helix, self.from, self.to, self.mode, self.bend)
            = (pace, gain, streams, spread, helix, from, to, mode, bend)
    }
}

/// The random numbers of Tunnels.metal (`random`), in whole numbers of 32 bits, which every GPU works out alike (`TunnelHash`), for tests.
enum TunnelHash {
    static let perParticle: UInt32 = 6

    /// 0 up to, never 1, for the whole number [n].
    static func of(_ n: UInt32) -> Float {
        var x = n ^ (n >> 16)
        x &*= 0x7FEB_352D
        x ^= x >> 15
        x &*= 0x846C_A68B
        x ^= x >> 16
        return Float(x >> 8) / 16_777_216
    }

    /// Number [which] (0 to 5) of the particle [instance].
    static func particle(_ instance: Int, _ which: UInt32) -> Float { of(UInt32(instance) * perParticle + which + 1) }
}
