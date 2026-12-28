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
/// palette (``init(_:shades:)``). The classic tunnel takes ``ground`` to ``accent``, each multiplied by its gain (light adds up in a tunnel),
/// the other scenes and the dust take the ``shades``. The calm scene of reduced motion takes the same colours.
struct TunnelColours: Equatable, Sendable {
    /// The five colours of the scenes: [deep] the dark of the walls, [main], [accent] and [third] of what shines, and nearly [white].
    struct Shades: Equatable, Sendable {
        let deep, main, accent, third, white: RGBA
    }

    /// Behind everything, and what the clouds and the throat sink into.
    let ground: RGBA
    /// The walls' one tint, the glow of the throat, the clouds' lit rims.
    let deep: RGBA
    /// The walls' other tint, the ribs and the streaks.
    let body: RGBA
    /// The travelling bands' lit edge and the rarest streaks.
    let accent: RGBA
    let shades: Shades
    /// The dimmest text that stands over the tunnel (the second text of the side's dark theme): the tunnel steps back for it.
    let ink: RGBA
    var deepGain = LaunchLook.accent3Gain
    var bodyGain = LaunchLook.accent2Gain
    var accentGain = LaunchLook.accentGain
    /// The one soft light of the calm scene (reduced motion).
    var calm: RGBA { deep }

    init(ground: RGBA, deep: RGBA, body: RGBA, accent: RGBA, shades: Shades, ink: RGBA) {
        self.ground = ground
        self.deep = deep
        self.body = body
        self.accent = accent
        self.shades = shades
        self.ink = ink
    }

    /// The theme's: the main and the second accent lead, the third stays a hint. From the hues of the player's palette; with DELOS's own they
    /// are the prototype's colours.
    init(_ colors: DelosColors, shades: Shades? = nil) {
        self.init(ground: colors.bg, deep: colors.accent3, body: colors.accent2, accent: colors.accent, shades: shades ?? Shades(
            deep: hsl(colors.baseHue, 62, 24), main: hsl(colors.accent2Hue, 85, 58), accent: hsl(colors.accentHue, 95, 60),
            third: hsl(colors.accent3Hue, 80, 62), white: RGBA(red: 0.93, green: 0.97, blue: 1)), ink: colors.text2)
    }

    /// `PsShell.kt:39 · PLAYSTATION_TUNNEL`.
    static let playStation = TunnelColours(.playStation(dark: true), shades: Shades(
        deep: hsl(220, 90, 24), main: hsl(212, 100, 59), accent: hsl(200, 100, 70), third: hsl(238, 90, 68),
        white: RGBA(red: 0.90, green: 0.96, blue: 1)))

    #if DELOS_XBOX
    /// The greens of the XBOX side's wave with its white (`XboxColors.kt:10 · XBOX_TUNNEL`). Android's
    /// `line` (the wave's white, for its renderer before Android 13) has no use in the tunnels.
    static let xbox: TunnelColours = {
        func hex(_ value: Int) -> RGBA {
            RGBA(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        var colours = TunnelColours(ground: hex(0x050805), deep: hex(0x4F9A12), body: hex(0x1C9A1C), accent: hex(0x8CC00A), shades: Shades(
            deep: hex(0x0A4F0A), main: hex(0x1A9A1A), accent: hex(0xA6DC12), third: hex(0x5DB015), white: RGBA(red: 0.95, green: 1, blue: 0.88)),
                                    ink: hex(0xC6CDC4))
        colours.deepGain = 0.9
        return colours
    }()
    #endif
}

/// The dust of a tunnel (`TunnelRenderer.android.kt:117 · Dust`): how many particles, in how many [streams] (0: everywhere) of which [spread] and
/// [helix] per depth, how far from the middle they fly ([from] to [to] of the wall), the shares of motes, glints, slivers and squares (the
/// rest: fine points), and the mapping of `Dust::place()` they go through ([mode], [bend]).
struct TunnelDust: Equatable, Sendable {
    let count: Int
    let streams, spread, helix, from, to, mote, glint, sliver, square, mode: Float
    var bend: Float = 0

    init(_ tunnel: LaunchTunnel) {
        self = switch tunnel {
        case .classic: Self(4250, 0, 0.55, 0, 0.40, 0.99, 0.30, 0.05, 0.03, 0, 5)
        case .gates: Self(3750, 3, 0.9, 0.10, 0.45, 1.35, 0.34, 0.07, 0.04, 0, 1)
        case .honeycomb: Self(3750, 0, 1, 0, 0.45, 1, 0.34, 0.05, 0.06, 0, 0, bend: 0.15)
        case .coaster: Self(4250, 0, 0.6, 0, 0.20, 0.85, 0.28, 0.05, 0, 0, 4)
        case .equalizer: Self(3250, 0, 1, 0, 0.30, 1.15, 0.22, 0.04, 0, 0.34, 3)
        case .spiral: Self(4250, 0, 1, 0, 0.55, 1, 0.34, 0.07, 0.03, 0, 7, bend: 0.17)
        }
    }

    private init(_ count: Int, _ streams: Float, _ spread: Float, _ helix: Float, _ from: Float, _ to: Float, _ mote: Float, _ glint: Float,
                 _ sliver: Float, _ square: Float, _ mode: Float, bend: Float = 0) {
        self.count = count
        self.streams = streams
        self.spread = spread
        self.helix = helix
        self.from = from
        self.to = to
        self.mote = mote
        self.glint = glint
        self.sliver = sliver
        self.square = square
        self.mode = mode
        self.bend = bend
    }
}
