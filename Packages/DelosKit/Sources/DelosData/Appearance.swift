import Foundation

/// The animated backgrounds (Settings → Appearance), as in DELOS for Android (`BackgroundKind`).
public enum BackgroundKind: String, CaseIterable, Codable, Sendable {
    case aurora, tide, silk, contour, nebula, plasma, lava, caustics, bokeh, orbit, still
}

/// The color palettes, by name; their hues live with the color tokens in DelosUI.
public enum PaletteName: String, CaseIterable, Codable, Sendable {
    case delos, ember, rose, orchid, dusk, iris, graphite, mint
}

/// How the status bar shows the time.
public enum ClockFormat: String, CaseIterable, Codable, Sendable {
    case system, h12, h24
}

/// Settings → Appearance → Edge blur (owner, 2026-12-15; `EdgeBlur`, AppearanceStore.kt:57-68 of DELOS for Android): how
/// strongly a scrolling edge's content blurs as it fades out (`EdgeDissolve` in DelosUI). [sigma] is the blur at the fade's
/// outer end in stage pixels (Gaussian σ); ``off`` draws the plain fade. The row shows the words only, never the numbers (owner).
public enum EdgeBlur: String, CaseIterable, Codable, Sendable {
    // Android's stored names (`ui_edge_blur`: OFF, SOFT, STRONG), lower-cased as the other appearance values
    case off, soft, strong

    /// Stage pixels of blur where the fade is clear: 0, 8, 16 (AppearanceStore.kt:63-65).
    public var sigma: Double {
        switch self {
        case .off: 0
        case .soft: 8
        case .strong: 16
        }
    }
}

/// Settings → Appearance → Theme, in the row's order (owner, 2026-12-27; `ThemeChoice`, AppearanceStore.kt). ``auto`` follows the system's
/// dark / light mode (`SystemTheme` in DelosUI).
public enum ThemeChoice: String, CaseIterable, Sendable {
    case auto, light, dark
}

/// Settings → Appearance. The defaults are the first-run look of DELOS for Android (owner, 2026-11-16): DELOS palette,
/// Auto theme (owner, 2026-12-28), Contour background, game colors and game backgrounds on (blur 5, opacity 80 %), interface scale Automatic.
public struct Appearance: Codable, Equatable, Sendable {
    /// The dark theme rather than the light one. Under Auto it keeps the last of the two: that is what a version without Auto shows. Which
    /// theme shows is `showsDark` in DelosUI.
    public var dark = true
    /// The theme is Auto (Android's `ui_theme`), the default. A saved profile that holds only ``dark`` keeps that theme.
    public var followSystem = true
    /// The interface takes its colors from the system instead of the palette (`ui_material_you`): on the Mac the accent
    /// color of System Settings → Appearance. iPhone, iPad and Apple TV have no system color to follow.
    public var materialYou = false
    public var palette = PaletteName.delos
    public var clock = ClockFormat.system
    /// The animated background takes on the main color of the focused game's background image.
    public var matchGameColors = true
    public var background = BackgroundKind.contour
    public var heroBackground = true
    /// Game background blur in stage pixels, 0...40.
    public var heroBlur = 5 { didSet { heroBlur = min(max(heroBlur, 0), 40) } }
    /// Game background opacity in percent, 0...100.
    public var heroOpacity = 80 { didSet { heroOpacity = min(max(heroOpacity, 0), 100) } }
    /// Interface scale in percent (``InterfaceSize``): 100 is Automatic, 80–120 a smaller or larger interface. The
    /// text-only scale it replaced (`uiScale`, 100–130 %) is never read; the next save drops it.
    public var interfaceSize = InterfaceSize.automatic { didSet { interfaceSize = InterfaceSize.read(interfaceSize) } }
    public var reducedMotion = false
    /// Settings → Appearance → Edge blur; Soft by default (AppearanceStore.kt:99).
    public var edgeBlur = EdgeBlur.soft
    public var sounds = true
    public var haptics = true
    /// Discord's Rich Presence (`ui_discord_presence`, DiscordPresenceSetting.kt): while on, DELOS on the Mac shows the library
    /// or the game streamed on the player's Discord profile. On by default (owner, 2026-12-20); the row is the Mac's only.
    public var discordPresence = true

    public init() {}

    /// The chosen theme.
    public var theme: ThemeChoice {
        get { followSystem ? .auto : dark ? .dark : .light }
        set {
            followSystem = newValue == .auto
            if !followSystem { dark = newValue == .dark }
        }
    }

    /// The stage's size factor of ``interfaceSize`` (`StageSizing.size` in DelosUI).
    public var stageSize: Double { InterfaceSize.factor(interfaceSize) }

    /// Reads stored settings leniently: a missing or unknown value (an option removed in a later version) falls back to
    /// its default instead of discarding all settings, and numbers are clamped to their ranges.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Appearance()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        dark = value(.dark, d.dark)
        followSystem = value(.followSystem, !c.contains(.dark))
        materialYou = value(.materialYou, d.materialYou)
        palette = value(.palette, d.palette)
        clock = value(.clock, d.clock)
        matchGameColors = value(.matchGameColors, d.matchGameColors)
        background = value(.background, d.background)
        heroBackground = value(.heroBackground, d.heroBackground)
        heroBlur = min(max(value(.heroBlur, d.heroBlur), 0), 40)
        heroOpacity = min(max(value(.heroOpacity, d.heroOpacity), 0), 100)
        interfaceSize = InterfaceSize.read(try? c.decodeIfPresent(Int.self, forKey: .interfaceSize))
        reducedMotion = value(.reducedMotion, d.reducedMotion)
        edgeBlur = value(.edgeBlur, d.edgeBlur)
        sounds = value(.sounds, d.sounds)
        haptics = value(.haptics, d.haptics)
        discordPresence = value(.discordPresence, d.discordPresence)
    }
}

/// Stores the ``Appearance`` of each profile in `UserDefaults` (small, and kept on tvOS, which may purge files).
public struct AppearanceStore: Sendable {
    private let suiteName: String?

    /// - Parameter suiteName: a `UserDefaults` suite; nil is the app's standard defaults.
    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    private func key(_ profile: String) -> String { "appearance.\(profile)" }

    public func load(profile: String) -> Appearance {
        guard let data = defaults.data(forKey: key(profile)),
              let appearance = try? JSONDecoder().decode(Appearance.self, from: data) else { return Appearance() }
        return appearance
    }

    public func save(_ appearance: Appearance, profile: String) {
        guard let data = try? JSONEncoder().encode(appearance) else { return }
        defaults.set(data, forKey: key(profile))
    }

    /// Forgets a removed profile's appearance.
    public func remove(profile: String) {
        defaults.removeObject(forKey: key(profile))
    }
}
