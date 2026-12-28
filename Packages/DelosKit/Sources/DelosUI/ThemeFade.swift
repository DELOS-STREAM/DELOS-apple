import DelosData
import SwiftUI

extension View {
    /// Gives the view the colors of [appearance], or the PlayStation side's while [playStation], and cross-fades every token when the theme
    /// changes: by hand, with the profile or with the system's mode (`Colors.kt · animateDelosColors`, the prototype's 0.6 s). At once
    /// between the PC and the PlayStation side, in the light look, and for what changed while the interface was out of sight (``Returning``).
    /// [playStationDark]: the PlayStation side's theme, which a console's stream keeps dark (``DelosRoot``).
    func themeColors(_ appearance: Appearance, playStation: Bool, playStationDark: Bool) -> some View {
        // The scoped animation reaches the tokens alone, never what else changes in the interface at the same moment
        animation(ThemeFade.animation) {
            $0.modifier(ThemeFade(target: DelosColors(appearance), console: .playStation(dark: playStationDark), playStation: playStation))
        }
    }
}

/// The colors on their way to [target] and, for the PlayStation side, to [console], each side's on its own, so changing the side fades nothing:
/// what is no color token (the hues, light or dark) is the target's from the start, as on Android.
struct ThemeFade: ViewModifier, Animatable {
    /// Whether a theme that changes now cross-fades.
    @MainActor static var runs: Bool { !LightLook.on && !Returning.shared.now }
    /// The cross-fade of the colors and of a side's own background; nil: at once.
    @MainActor static var animation: Animation? { runs ? Motion.fastOutSlowIn(Motion.theme) : nil }

    let target: DelosColors
    let console: DelosColors
    let playStation: Bool
    private var tokens: AnimatablePair<ColorTokens, ColorTokens>

    init(target: DelosColors, console: DelosColors, playStation: Bool) {
        self.target = target
        self.console = console
        self.playStation = playStation
        tokens = AnimatablePair(target.tokens, console.tokens)
    }

    nonisolated var animatableData: AnimatablePair<ColorTokens, ColorTokens> {
        get { tokens }
        set { tokens = newValue }
    }

    /// The colors of the side that is shown, and the PlayStation side's.
    var shown: DelosColors { playStation ? shownConsole : Self.on(target, tokens.first) }
    var shownConsole: DelosColors { Self.on(console, tokens.second) }

    private static func on(_ target: DelosColors, _ tokens: ColorTokens) -> DelosColors {
        var colors = target
        colors.tokens = tokens
        return colors
    }

    func body(content: Content) -> some View {
        content.environment(\.delosColors, shown).environment(\.delosPlayStationColors, shownConsole)
    }
}

/// Every color token of a ``DelosColors`` as one value an animation can lie between.
struct ColorTokens: VectorArithmetic, Sendable {
    /// Red, green, blue and alpha of each token, then ``DelosColors/backdropStrength``; empty is zero.
    var values: [Double] = []

    static let zero = ColorTokens()

    static func + (a: ColorTokens, b: ColorTokens) -> ColorTokens { combined(a, b, +) }
    static func - (a: ColorTokens, b: ColorTokens) -> ColorTokens { combined(a, b, -) }
    mutating func scale(by factor: Double) { for index in values.indices { values[index] *= factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func combined(_ a: ColorTokens, _ b: ColorTokens, _ operation: (Double, Double) -> Double) -> ColorTokens {
        if b.values.isEmpty { return a }
        return ColorTokens(values: b.values.indices.map { operation(a.values.isEmpty ? 0 : a.values[$0], b.values[$0]) })
    }
}

extension DelosColors {
    private static let faded: [WritableKeyPath<DelosColors, RGBA> & Sendable] = [
        \.bg, \.bg2, \.surface, \.surface2, \.surface3, \.line, \.text, \.text2, \.text3, \.accent, \.accent2, \.accent3, \.onAccent, \.glow,
        \.scrim, \.accentText, \.accent2Text, \.accent3Text, \.onAccent2, \.onAccent3,
        \.status.online, \.status.ok, \.status.warn, \.status.bad, \.status.high, \.status.over,
        \.offEdge, \.track, \.restShadow, \.backdropShadow, \.backdropText3,
    ]

    var tokens: ColorTokens {
        get {
            ColorTokens(values: Self.faded.flatMap { path in
                let color = self[keyPath: path]
                return [color.red, color.green, color.blue, color.alpha]
            } + [backdropStrength])
        }
        set {
            for (index, path) in Self.faded.enumerated() {
                let at = index * 4, values = newValue.values
                self[keyPath: path] = RGBA(red: values[at], green: values[at + 1], blue: values[at + 2], alpha: values[at + 3])
            }
            backdropStrength = newValue.values[Self.faded.count * 4]
        }
    }
}
