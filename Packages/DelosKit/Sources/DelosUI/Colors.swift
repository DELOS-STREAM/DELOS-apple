import DelosData
import SwiftUI

/// A color as linear components in the sRGB space, 0...1, with straight (not premultiplied) alpha.
public struct RGBA: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    public func opacity(_ alpha: Double) -> RGBA { RGBA(red: red, green: green, blue: blue, alpha: alpha) }

    public static let white = RGBA(red: 1, green: 1, blue: 1)
    public static let black = RGBA(red: 0, green: 0, blue: 0)

    /// This color [k] of the way to [other]; itself at 0.
    func mixed(_ other: RGBA, _ k: Double) -> RGBA {
        guard k != 0 else { return self }
        return RGBA(red: red + (other.red - red) * k, green: green + (other.green - green) * k, blue: blue + (other.blue - blue) * k,
                    alpha: alpha + (other.alpha - alpha) * k)
    }

    /// This color drawn over the opaque [under].
    func over(_ under: RGBA) -> RGBA {
        RGBA(red: red * alpha + under.red * (1 - alpha), green: green * alpha + under.green * (1 - alpha), blue: blue * alpha + under.blue * (1 - alpha))
    }

    /// The hue in degrees and the saturation and lightness in percent of this color: what ``hsl(_:_:_:_:)`` makes it from
    /// (`Colors.kt · Color.hsl`).
    var hslParts: (hue: Double, saturation: Double, lightness: Double) {
        let high = max(red, green, blue), low = min(red, green, blue)
        let spread = high - low, light = (high + low) / 2
        guard spread > 0 else { return (0, 0, light * 100) }
        let hue = 60 * (high == red ? (green - blue) / spread : high == green ? 2 + (blue - red) / spread : 4 + (red - green) / spread)
        return (hue, spread / (1 - abs(2 * light - 1)) * 100, light * 100)
    }

    /// The dot of an online PC and the "PIN accepted" line (`OnlineGreen` of DELOS for Android), in every palette.
    public static let onlineGreen = RGBA(red: 0x3D / 255, green: 0xDC / 255, blue: 0x84 / 255)
}

/// CSS-style `hsl()`: hue in degrees (any value), saturation and lightness in percent; out-of-range values are clamped.
/// The same function as `hsl()` in DELOS for Android (`shell/ui/Colors.kt`).
public func hsl(_ h: Double, _ s: Double, _ l: Double, _ a: Double = 1) -> RGBA {
    let hue = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
    let sat = min(max(s / 100, 0), 1)
    let light = min(max(l / 100, 0), 1)
    let chroma = (1 - abs(2 * light - 1)) * sat
    let sector = hue / 60
    let x = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
    let (r, g, b): (Double, Double, Double) = switch sector {
    case ..<1: (chroma, x, 0)
    case ..<2: (x, chroma, 0)
    case ..<3: (0, chroma, x)
    case ..<4: (0, x, chroma)
    case ..<5: (x, 0, chroma)
    default: (chroma, 0, x)
    }
    let m = light - chroma / 2
    return RGBA(red: r + m, green: g + m, blue: b + m, alpha: min(max(a, 0), 1))
}

/// Shortest-path hue interpolation.
public func lerpHue(_ a: Double, _ b: Double, _ k: Double) -> Double {
    let d = ((b - a + 540).truncatingRemainder(dividingBy: 360)) - 180
    return (a + d * k + 360).truncatingRemainder(dividingBy: 360)
}

/// The color palettes: the background's hue and saturation and the three colors, main (buttons, focus, selection),
/// secondary (rings, pulses, gradients) and accent (small highlights). Soft palettes use pastel accents.
/// The values match `Palette` in DELOS for Android (`shell/settings/AppearanceStore.kt`).
public enum Palette: String, CaseIterable, Sendable {
    case delos, ember, rose, orchid, dusk, iris, graphite, mint

    public var base: Double { values.0 }
    public var baseSat: Double { values.1 }
    public var accent: Double { values.2 }
    public var accent2: Double { values.3 }
    public var accent3: Double { values.4 }
    public var soft: Bool { values.5 }

    private var values: (Double, Double, Double, Double, Double, Bool) {
        switch self {
        case .delos: (222, 38, 40, 190, 335, false)
        case .ember: (195, 28, 12, 40, 330, false)
        case .rose: (285, 30, 345, 15, 205, false)
        case .orchid: (258, 36, 305, 270, 48, false)
        case .dusk: (232, 12, 268, 205, 330, true)
        case .iris: (25, 22, 232, 190, 40, false)
        case .graphite: (220, 7, 205, 175, 45, true)
        case .mint: (190, 22, 150, 190, 330, true)
        }
    }
}

extension Palette {
    /// The palette a stored ``PaletteName`` stands for.
    public init(_ name: PaletteName) {
        // Both enums list the same names (ColorsTests checks it)
        self = Palette(rawValue: name.rawValue) ?? .delos
    }
}

/// The color tokens of the interface, derived from a palette by the formulas of the prototype (`applyTheme()`) and
/// of `delosColors()` in DELOS for Android, or from the system's color (Material You, ``SystemAccent``).
public struct DelosColors: Equatable, Sendable {
    public let dark: Bool
    /// The colors follow the system's color, not a palette.
    public let materialYou: Bool
    public let baseHue: Double
    public let accentHue: Double
    public let accent2Hue: Double
    public let accent3Hue: Double
    public internal(set) var bg: RGBA
    public internal(set) var bg2: RGBA
    public internal(set) var surface: RGBA
    public internal(set) var surface2: RGBA
    public internal(set) var surface3: RGBA
    public internal(set) var line: RGBA
    public internal(set) var text: RGBA
    public internal(set) var text2: RGBA
    /// Variable: text over a game background takes a more legible one (``Legibility``).
    public var text3: RGBA
    public internal(set) var accent: RGBA
    public internal(set) var accent2: RGBA
    public internal(set) var accent3: RGBA
    /// ``accent``, ``accent2`` and ``accent3`` as the color of a text or an icon on the theme's surfaces; the tokens themselves are
    /// fills and lines (``makeLegible()``).
    public internal(set) var accentText: RGBA
    public internal(set) var accent2Text: RGBA
    public internal(set) var accent3Text: RGBA
    /// What sits on an ``accent`` fill and on an ``accent3`` fill (``Legibility/inkOn(_:ink:hue:)``).
    public internal(set) var onAccent: RGBA
    /// A mark (a tick, a switch's knob) on a ``gradientEnd`` fill or on the gradient from ``fill`` to it (``Legibility/markOn(_:ink:hue:)``).
    public internal(set) var onAccent2: RGBA
    public internal(set) var onAccent3: RGBA
    /// The solid fill of what is selected, on or the main action (the selected tab, a primary button, a switch): ``accent``, except where the theme
    /// rings and fills in two colours; what sits on it, and the far end of a slider's fill, which begins in it (``gradientEnd``).
    public internal(set) var fill = RGBA.black
    public internal(set) var onFill = RGBA.white
    public internal(set) var progress = RGBA.black
    /// The hue of the full keyboard's Hide key, a tint of its own (`Colors.kt · tintHue`); PlayStation has no violet, so there a blue.
    var tintHue: Double { playStationTint ?? accent3Hue + 30 }
    private var playStationTint: Double?
    /// The far end of a gradient that begins in the main colour (``accent`` or ``fill``): ``accent2``, except where the two would mix to grey
    /// (PlayStation; `Colors.kt · gradientEnd`).
    public internal(set) var gradientEnd = RGBA.black
    public internal(set) var glow: RGBA
    public internal(set) var scrim: RGBA
    /// The colours of states (online, fine, a warning, a problem) on this theme's own surfaces.
    var status = StatusInks()
    /// The edge of a control that is off, where its track is as light as the row under it; clear: none.
    var offEdge = RGBA.black.opacity(0)
    /// The rest of a slider's track.
    var track = RGBA.black.opacity(0)
    /// The soft shadow under a small glass element at rest (``RestShadow``), where the ground is as light as the glass; clear: none.
    var restShadow = Self.restShade.opacity(0)
    /// Texts on the side's background itself, without a card or a pill behind them (``onBackdrop``): the fine shadow of their letters
    /// (clear: none), their third text, and how far they have that look: 0 or 1, between them only while the theme changes.
    var backdropShadow = Self.backdropLight.opacity(0)
    var backdropText3 = RGBA.black
    var backdropStrength = 0.0
    /// The saturation of the backgrounds (the palette's), percent: what ``inPalette(_:)`` scales by.
    public let baseSat: Double

    /// The blue DELOS theme of the PlayStation side, whatever the user's palette, in the player's [dark] or light theme (`PsShell.kt:24 ·
    /// playStationColors`). Dark: deep navy backgrounds, PlayStation blue as the main color, gold as the second and white with a trace of blue as the third (owner, 2026-12-29). Light (owner,
    /// 2026-12-27): the same hues on a pale blue ground with a dark blue as the third, deep enough to carry white and to read as text.
    public static func playStation(dark: Bool) -> DelosColors { dark ? playStationDark : playStationLight }
    private static let playStationDark = DelosColors(playStation: ())
    private static let playStationLight = DelosColors(playStationLight: ())
    /// The statistics overlays' colours in a PlayStation stream (`PsShell.kt:61 · playStationStatsColors`): the same deep background with a
    /// quarter of the navy's saturation (owner, 2026-12-06: the navy plate read too blue). Over the video, so always dark.
    static let playStationStats = DelosColors(playStation: (), bg: hsl(220, 25, 7)).overVideo

    private init(playStation: Void, bg: RGBA = hsl(220, 85, 7)) {
        dark = true; materialYou = false; playStationTint = 220
        baseHue = 220; accentHue = 212; accent2Hue = 41; accent3Hue = 212; baseSat = Palette.delos.baseSat
        self.bg = bg; bg2 = hsl(218, 80, 12)
        surface = hsl(216, 60, 16, 0.72); surface2 = hsl(214, 62, 21, 0.84); surface3 = hsl(214, 58, 25, 0.94)
        line = hsl(210, 80, 75, 0.16)
        text = hsl(210, 40, 97); text2 = hsl(212, 45, 80); text3 = hsl(214, 30, 62)
        accent = hsl(212, 100, 59); accent2 = .playStationGold; accent3 = hsl(212, 60, 94)
        accentText = accent; accent2Text = accent2; accent3Text = accent3
        onAccent = .white; onAccent2 = .white; onAccent3 = .white
        glow = hsl(212, 100, 58, 0.5); scrim = hsl(222, 80, 3, 0.62)
        // From the blue to the gold a gradient would turn grey half way
        makeLegible(gradientEnd: hsl(205, 100, 72))
        // Orange: a yellow warning would read as the gold
        status = StatusInks(warn: RGBA(red: 1, green: 0x9F / 255, blue: 0x5A / 255))
    }

    #if DELOS_XBOX
    /// The XBOX theme (owner, 2026-12-27; `XboxColors.kt:22`), in the player's [dark] or light theme: XBOX green #107C10 fills with white ink; the
    /// ring, the glow and progress are its highlight #9BF00B in the dark theme and the fill's own green in the light one. The surfaces are as clear as
    /// the other sides', for the glass.
    public static func xbox(dark: Bool) -> DelosColors { dark ? xboxDark : xboxLight }
    private static let xboxDark = DelosColors(xbox: true)
    private static let xboxLight = DelosColors(xbox: false)

    private init(xbox dark: Bool) {
        func hex(_ value: Int, _ alpha: Double = 1) -> RGBA {
            RGBA(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255, alpha: alpha)
        }
        let green = hex(0x107C10)
        self.dark = dark; materialYou = false
        if dark {
            baseHue = 115; accentHue = 82; accent2Hue = 97; accent3Hue = 82; baseSat = 9
            bg = hex(0x050805); bg2 = hex(0x0B0F0B)
            surface = hex(0x1D221C, 0.72); surface2 = hex(0x262B25, 0.84); surface3 = hsl(115, 8, 20, 0.94)
            line = hsl(110, 16, 78, 0.16); text = hex(0xF5F8F4); text2 = hex(0xC6CDC4); text3 = hex(0x9AA398)
            accent = hex(0x9BF00B); accent2 = hex(0x5DC21E); accent3 = hex(0x9BF00B); onAccent = hex(0x0A1604)
            glow = hex(0x5DC21E, 0.42); scrim = hex(0x020402, 0.68)
        } else {
            baseHue = 110; accentHue = 120; accent2Hue = 120; accent3Hue = 120; baseSat = 14
            bg = hex(0xF3F6F1); bg2 = hex(0xE7ECE4)
            surface = hex(0xFAFCF9, 0.74); surface2 = hex(0xFDFEFC, 0.9); surface3 = hsl(110, 24, 99, 0.97)
            line = hsl(110, 14, 26, 0.16); text = hex(0x0D140C); text2 = hex(0x374135); text3 = hex(0x525C50)
            accent = green; accent2 = hex(0x0E700E); accent3 = hex(0x0A4F0A); onAccent = .white
            glow = hex(0x107C10, 0.28); scrim = hsl(110, 14, 18, 0.4)
        }
        accentText = accent; accent2Text = accent2; accent3Text = accent3
        onAccent2 = onAccent; onAccent3 = onAccent
        makeLegible(fill: green, onFill: .white, progress: accent)
    }
    #endif

    /// `PsShell.kt:37 · LIGHT`.
    private init(playStationLight: Void) {
        dark = false; materialYou = false; playStationTint = 222
        baseHue = 212; accentHue = 212; accent2Hue = 41; accent3Hue = 216; baseSat = Palette.delos.baseSat
        bg = hsl(212, 78, 96); bg2 = hsl(213, 70, 91)
        surface = hsl(212, 80, 99, 0.76); surface2 = hsl(212, 80, 99.5, 0.92); surface3 = hsl(212, 70, 99, 0.97)
        line = hsl(214, 60, 30, 0.15)
        text = hsl(218, 62, 12); text2 = hsl(216, 36, 29); text3 = hsl(214, 24, 40)
        accent = hsl(212, 100, 40); accent2 = RGBA(red: 0xB5 / 255, green: 0x85 / 255, blue: 0x1A / 255); accent3 = hsl(216, 90, 26)
        accentText = hsl(212, 100, 38); accent2Text = RGBA(red: 0x5D / 255, green: 0x44 / 255, blue: 0x0E / 255); accent3Text = accent3
        onAccent = .white; onAccent2 = .white; onAccent3 = .white
        glow = hsl(212, 100, 50, 0.34); scrim = hsl(213, 58, 34, 0.3)
        makeLegible(gradientEnd: hsl(203, 100, 34))
        let warning = RGBA(red: 0x9A / 255, green: 0x43 / 255, blue: 0), high = RGBA(red: 0x8A / 255, green: 0x52 / 255, blue: 0), problem = hsl(3, 80, 34), fine = hsl(150, 78, 29)
        status = StatusInks(online: fine, ok: fine, warn: warning, bad: problem, high: high, over: problem)
        offEdge = hsl(214, 24, 40)
        track = hsl(214, 24, 40, 0.38).over(hsl(212, 70, 99))
        restShadow = Self.restShade
        // The moving veil under dark letters: a light edge, and the second text in place of the third
        backdropShadow = Self.backdropLight
        backdropText3 = text2
        backdropStrength = 1
    }

    private static let restShade = RGBA(red: 0x0A / 255, green: 0x2A / 255, blue: 0x55 / 255)
    private static let backdropLight = RGBA(red: 0xEE / 255, green: 0xF5 / 255, blue: 0xFD / 255, alpha: 0.69)

    /// Material You without a system color (Android 11 and older there, a gray accent here): Mint's main hue.
    static let fallbackSystemHue = 150.0

    /// The colors of [palette]; with [materialYou] those of the system's hue [systemHue] instead (nil: none, the fallback
    /// hue), by the formulas of `delosColors()` in DELOS for Android. The system has no tertiary hue here, so the third
    /// color is 150° from the main one, as Android does without one.
    public init(palette: Palette, dark: Bool, materialYou: Bool = false, systemHue: Double? = nil) {
        let my = materialYou
        var base = palette.base, acc = palette.accent, acc2 = palette.accent2, acc3 = palette.accent3
        if my {
            let h = systemHue ?? Self.fallbackSystemHue
            base = h
            acc = h
            acc2 = (h + 52).truncatingRemainder(dividingBy: 360)
            acc3 = (h + 150).truncatingRemainder(dividingBy: 360)
        }
        let soft = !my && palette.soft
        self.dark = dark
        self.materialYou = my
        baseHue = base
        accentHue = acc
        accent2Hue = acc2
        accent3Hue = acc3
        baseSat = my ? 30 : palette.baseSat
        if dark {
            let sat = my ? 30 : palette.baseSat
            // Surfaces and text keep a floor and a ceiling, so the muted palettes stay almost neutral
            let surf = { (drop: Double) in my ? sat - drop : max(2, sat - drop) }
            let txt = { (cap: Double) in my ? cap : min(cap, sat) }
            bg = hsl(base, sat, 7)
            bg2 = hsl(base, sat - 4, 11)
            surface = hsl(base, surf(10), 14, 0.72)
            surface2 = hsl(base, surf(12), 19, 0.84)
            surface3 = hsl(base, surf(14), 23, 0.94)
            line = hsl(base, 35, 70, 0.14)
            text = hsl(base, txt(30), 96)
            text2 = hsl(base, txt(16), 76)
            text3 = hsl(base, txt(12), 58)
            accent = my ? hsl(acc, 78, 72) : soft ? hsl(acc, 70, 70) : hsl(acc, 95, 62)
            accent2 = my ? hsl(acc2, 70, 66) : soft ? hsl(acc2, 62, 68) : hsl(acc2, 85, 62)
            accent3 = my ? hsl(acc3, 70, 70) : soft ? hsl(acc3, 60, 72) : hsl(acc3, 85, 68)
            onAccent = hsl(acc, 55, 12)
            onAccent2 = onAccent; onAccent3 = onAccent
            glow = my ? hsl(acc, 80, 60, 0.42) : hsl(acc, soft ? 70 : 95, 58, 0.45)
            scrim = hsl(base, 50, 3, 0.62)
        } else {
            let sat = my ? 45 : palette.baseSat + 2
            bg = hsl(base, sat, 95)
            bg2 = hsl(base, my ? sat - 6 : palette.baseSat - 4, 90)
            surface = hsl(base, 60, 99, 0.74)
            surface2 = hsl(base, 50, 99, 0.9)
            surface3 = hsl(base, 40, 98, 0.97)
            line = hsl(base, 30, 30, 0.13)
            text = hsl(base, 40, 12)
            text2 = hsl(base, 18, 32)
            text3 = hsl(base, 12, 46)
            accent = my ? hsl(acc, 58, 40) : soft ? hsl(acc - 6, 65, 46) : hsl(acc - 6, 92, 52)
            accent2 = my || soft ? hsl(acc2, 55, 40) : hsl(acc2, 80, 40)
            accent3 = my ? hsl(acc3, 55, 42) : soft ? hsl(acc3, 50, 44) : hsl(acc3, 75, 44)
            onAccent = my ? .white : hsl(acc, 60, 12)
            onAccent2 = onAccent; onAccent3 = .white
            glow = hsl(acc, 85, 50, 0.34)
            scrim = hsl(base, 30, 20, 0.35)
        }
        accentText = accent; accent2Text = accent2; accent3Text = accent3
        makeLegible()
    }

    /// Every text token readable (``Legibility/minContrast``) on every surface of the theme (``surface`` to ``surface3`` over ``bg``,
    /// ``bg`` and ``bg2``): ``text2``, ``text3`` and the accents as text are lifted, lighter in a dark theme and darker in a light one,
    /// just as far as they need, and what sits on the accent fills is the ink that reads there. A token that already passes keeps its
    /// color (`Colors.kt · legible`).
    private mutating func makeLegible(fill own: RGBA? = nil, onFill ink: RGBA? = nil, progress far: RGBA? = nil, gradientEnd end: RGBA? = nil) {
        fill = own ?? accent
        gradientEnd = end ?? accent2
        progress = far ?? gradientEnd
        onFill = Legibility.inkOn(fill, ink: ink ?? onAccent, hue: accentHue)
        onAccent = Legibility.inkOn(accent, ink: onAccent, hue: accentHue)
        onAccent2 = Legibility.markOn([fill, gradientEnd], ink: onAccent2, hue: accentHue)
        onAccent3 = Legibility.inkOn(accent3, ink: onAccent3, hue: accentHue)
        self = readable(on: [bg, bg2, surface.over(bg), surface2.over(bg), surface3.over(bg)])
        track = surface3
        backdropText3 = text3
    }

    /// The disc behind a page's face or warning and its edge: a tint of the accent, or on a side with its own fill colour that fill's.
    var faceFill: RGBA { fill == accent ? accent.opacity(0.16) : fill.opacity(0.34) }
    var faceLine: RGBA { fill == accent ? accent.opacity(0.42) : accent2.opacity(0.5) }

    /// These colors for texts that stand on the side's background itself, without a card or a pill behind them (`OnBackdrop.kt · onBackdrop`):
    /// where that background is a bright moving picture, a stronger third text; elsewhere the theme's own.
    var onBackdrop: DelosColors {
        guard backdropStrength > 0 else { return self }
        var colors = self
        colors.text3 = backdropText3
        return colors
    }

    /// The edge of a glass pill at rest: ``line``, and in the light look, which draws no ``restShadow``, a stronger one in the shadow's place
    /// (`OnBackdrop.kt · pillLine`).
    var pillLine: RGBA { pillLine(light: LightLook.on) }
    func pillLine(light: Bool) -> RGBA { light && restShadow.alpha > 0 ? text.opacity(0.26) : line }

    /// These colors for text that stands on nothing but the ``scrim`` over the app's background (the stream result), readable there
    /// too (`Colors.kt · onScrim`).
    var onScrim: DelosColors { readable(on: [scrim.over(bg), scrim.over(bg2)]) }

    /// These dark colors with text that also reads on ``overVideoPlate`` of the background over a white picture (`Colors.kt · overVideo`).
    var overVideo: DelosColors { readable(on: [bg.opacity(Self.overVideoPlate).over(.white)]) }

    /// How much of the picture the dark behind a text over the video covers at least: the statistics' plates, and the stream menu's
    /// gradient under the tiles' labels. Over a white picture less left the smaller text without contrast (`Colors.kt · OVER_VIDEO_PLATE`).
    static let overVideoPlate = 0.72

    /// These colors with [text2], [text3] and the accent as text changed by [change].
    func mappingText(_ change: (RGBA) -> RGBA) -> DelosColors {
        var colors = self
        colors.text2 = change(text2)
        colors.text3 = change(text3)
        colors.accentText = change(accentText)
        return colors
    }

    /// The text tokens lifted until they read on each of [surfaces]; the one nearest to the text decides: a dark theme's lightest, a
    /// light theme's darkest.
    private func readable(on surfaces: [RGBA]) -> DelosColors {
        let luminances = surfaces.map(Legibility.luminance)
        guard let hardest = dark ? luminances.max() : luminances.min() else { return self }
        func lifted(_ color: RGBA) -> RGBA { Legibility.lifted(color, background: hardest, lighter: dark) }
        var colors = self
        colors.text2 = lifted(text2)
        colors.text3 = lifted(text3)
        colors.accentText = lifted(accentText)
        colors.accent2Text = lifted(accent2Text)
        colors.accent3Text = lifted(accent3Text)
        return colors
    }

    /// The colors [appearance] chooses, with the system's color and the system's dark / light mode where it follows them.
    @MainActor public init(_ appearance: Appearance) {
        self.init(
            palette: Palette(appearance.palette), dark: appearance.showsDark,
            materialYou: appearance.materialYou && SystemAccent.supported, systemHue: SystemAccent.hue)
    }

    /// A fixed [navy] of the prototypes (a card, a glass tint: drawn in the DELOS palette) in this palette: turned by as much as the
    /// palette's background is turned from DELOS's and as saturated, as light as before; the DELOS palette keeps the navy itself. Every
    /// dark surface with a colour of its own takes it (owner, 2026-12-24; `Colors.kt:51 · DelosColors.inPalette`).
    public func inPalette(_ navy: RGBA) -> RGBA {
        if baseHue == Palette.delos.base, baseSat == Palette.delos.baseSat { return navy }
        let (hue, sat, light) = navy.hslParts
        guard sat > 0 else { return navy }
        return hsl(hue + baseHue - Palette.delos.base, sat * baseSat / Palette.delos.baseSat, light, navy.alpha)
    }
}

/// The state colours a theme draws on its own surfaces (`Colors.kt · StatusInks`): a device that is [online], a check's result ([ok], [warn],
/// [bad]) and the ranges of a slider past the safe one ([high], [over]). The defaults are every theme's but the PlayStation side's light one,
/// whose ground is too pale for them. What lies over the video takes ``StatusColors``.
struct StatusInks: Equatable, Sendable {
    var online = RGBA.onlineGreen
    var ok = StatusColors.ok
    var warn = StatusColors.warn
    var bad = StatusColors.bad
    var high = RGBA(red: 1, green: 157.0 / 255, blue: 72.0 / 255)
    var over = RGBA(red: 1, green: 69.0 / 255, blue: 58.0 / 255)
}

extension EnvironmentValues {
    /// The color tokens of the current theme.
    @Entry public var delosColors = DelosColors(palette: .delos, dark: true)
    /// The PlayStation side's, for a console's screen wherever it is shown (``SwiftUI/View/playStationColors()``).
    @Entry var delosPlayStationColors = DelosColors.playStation(dark: true)
    /// The colors of everything drawn over the stream's video (``SwiftUI/View/overVideoColors()``): the root gives the dark variant of the
    /// player's palette, or the PlayStation theme's.
    @Entry var delosOverVideoColors = DelosColors(palette: .delos, dark: true).overVideo
    /// The colours of the launch tunnel and of what stands over it: the same dark ones, as the shell has them (`PlatformSide.kt · passageColors`).
    @Entry var delosPassageColors = DelosColors(palette: .delos, dark: true)
}

extension RGBA {
    /// The second colour of the PlayStation side's palette in the dark theme, and its tunnel's glint and calm light (`PsShell.kt:27 · GOLD`).
    static let playStationGold = RGBA(red: 0xF7 / 255, green: 0xCF / 255, blue: 0x78 / 255)
}

extension View {
    /// Draws the view in the PlayStation side's colors, in the theme they have now.
    func playStationColors(_ on: Bool = true) -> some View { modifier(PlayStationColors(on: on)) }

    /// The view's texts stand on the side's background itself (``DelosColors/onBackdrop``).
    func onBackdrop() -> some View { modifier(OnBackdrop()) }

    /// The fine shadow of the letters of a text there, 1 px down and 5 px soft (sharp in the light look); none where the side has none
    /// (`OnBackdrop.kt · backdropInk`). On the text itself: it comes and goes with the theme.
    func backdropInk(_ on: Bool = true) -> some View { modifier(BackdropInk(on: on)) }

    /// Draws the view in the colors of what lies over the stream's video (the stream menu, the statistics, toasts, hints, the volume
    /// dial, the full keyboard): always the dark variant of the player's palette, whatever the theme. The video is a picture, not a
    /// surface of the app, so what lies on it cannot follow the app's light theme: dark text on it was lost over any picture (a player,
    /// 2026-12-24; `Colors.kt · overVideoColors`). The one place that decides it. [on] false: the app's own colors.
    func overVideoColors(_ on: Bool = true) -> some View { modifier(OverVideoColors(on: on)) }
}

private struct PlayStationColors: ViewModifier {
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.delosPlayStationColors) private var playStation

    func body(content: Content) -> some View { content.environment(\.delosColors, on ? playStation : colors) }
}

private struct OnBackdrop: ViewModifier {
    @Environment(\.delosColors) private var colors

    func body(content: Content) -> some View { content.environment(\.delosColors, colors.onBackdrop) }
}

private struct BackdropInk: ViewModifier {
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        if on, colors.backdropShadow.alpha > 0 {
            content.textShadow(color: colors.backdropShadow.color, radius: stage.px(2.5), y: stage.px(1))
        } else {
            content
        }
    }
}

private struct OverVideoColors: ViewModifier {
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.delosOverVideoColors) private var overVideo
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        // The system's glass and materials are the dark ones too
        content.environment(\.delosColors, on ? overVideo : colors).environment(\.colorScheme, on ? .dark : scheme)
    }
}
