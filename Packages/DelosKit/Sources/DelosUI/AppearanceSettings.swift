import DelosData
import Foundation

/// The rows of the current profile's ``Appearance`` in Settings (the native rows of `nativeSettings` in DELOS for
/// Android): Appearance → theme, palette, matching the app's colors, clock, DELOS background, the app background
/// with its blur and opacity, interface scale (``InterfaceSize``) and animations; the interface sounds under Audio and the interface
/// haptics under Controls, where Android has them. Each change applies at once.
///
/// Material You colors (`ui_material_you`) is offered where the system has a color to follow (the Mac's accent color,
/// ``SystemAccent``); while it is on, the palette and the game's colors are unavailable, as on Android.
struct AppearanceForm: Equatable {
    var appearance: Appearance
    /// The platform has a system color (``SystemAccent/supported``): the Material You row is shown.
    var offersMaterialYou = false
    /// The system color's hue, nil when it has none (the row then says which palette's colors stand in).
    var systemHue: Double?
    /// Something can play the interface haptics: the device's own motor or a connected controller with rumble motors
    /// (``ControllerCueRumbler/vibrates(_:)``). Without either (an Apple TV with only the Siri Remote, an iPad without a
    /// rumble controller) the Interface haptics row would do nothing, so it is left out.
    var canVibrate = true
    /// DELOS can show its game on Discord (``discordPresenceAvailable``, the Mac): the Discord status row is shown.
    var offersDiscordPresence = false
    /// iPhone Duo's layout is measured for both of its displays and has one scale (``Duo``).
    var offersInterfaceSize = true

    /// Whether DELOS can show its game on Discord (`discordPresenceAvailable`, SettingsDevice.kt): only the Mac talks to the
    /// local Discord app; iPhone, iPad and Apple TV have no Rich Presence from apps.
    static var discordPresenceAvailable: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    static let theme = "ui_dark"
    static let materialYou = "ui_material_you"
    static let palette = "ui_palette"
    static let matchColors = "ui_match_game_colors"
    static let clock = "ui_clock"
    static let background = "ui_background"
    static let heroBackground = "ui_hero_background"
    static let heroBlur = "ui_hero_blur"
    static let heroOpacity = "ui_hero_opacity"
    static let interfaceSize = "ui_interface_size"
    static let motion = "ui_reduced_motion"
    /// Settings → Appearance → Edge blur, one value per profile shared with the PlayStation settings' Appearance tab
    /// (`EDGE_BLUR_KEY`, PsSettingsLayout.kt:10).
    static let edgeBlur = "ui_edge_blur"
    static let sounds = "ui_sounds"
    static let haptics = "ui_haptics"
    /// Settings → Appearance → Interface → Discord status (`DISCORD_PRESENCE_KEY`, DiscordPresenceSetting.kt; NativeSettings.kt:367-373).
    static let discordPresence = "ui_discord_presence"

    /// The ids of every row this form owns.
    static let ids: Set<String> = [
        theme, materialYou, palette, matchColors, clock, background, heroBackground, heroBlur, heroOpacity, interfaceSize, motion, edgeBlur,
        sounds, haptics, discordPresence,
    ]

    /// The app background's blur (stage pixels) and opacity (percent) sliders.
    static let blurRange = 0...40
    static let opacityRange = 0...100
    static let heroStep = 5

    /// The rows of [tab] in Android's order.
    func rows(_ tab: SettingsTab) -> [SettingRow] {
        switch tab {
        case .stream, .display, .covers, .devices, .about: []
        case .audio: [soundsRow]
        case .controls: canVibrate ? [hapticsRow] : []
        case .appearance:
            [themeRow] + (offersMaterialYou ? [materialYouRow] : [])
                + [paletteRow, matchColorsRow, clockRow, backgroundRow, heroBackgroundRow, heroBlurRow, heroOpacityRow]
                + (offersInterfaceSize ? [interfaceSizeRow] : []) + [motionRow]
                // Where the edges never blur the row would change nothing (``EdgeDissolve/sigma(_:lowPower:reducedMotion:light:)``)
                + (LightLook.on ? [] : [edgeBlurRow])
                + (offersDiscordPresence ? [discordPresenceRow] : [])
        }
    }

    // MARK: The values of each row

    /// Auto, light, dark (owner, 2026-12-27; `ThemeChoice.offered`): every Apple device has a system mode to follow, Apple TV too.
    static let themes = ThemeChoice.allCases
    /// Full, reduced (`reducedMotion` of the appearance).
    static let motions = [false, true]

    static func label(_ theme: ThemeChoice) -> String {
        switch theme {
        case .auto: L("settings_native_theme_auto")
        case .light: L("settings_native_theme_light")
        case .dark: L("settings_native_theme_dark")
        }
    }

    /// What a theme does (`NativeSettingsHelp.choice`, "ui_dark").
    static func help(_ theme: ThemeChoice) -> String {
        switch theme {
        case .auto: L("settings_native_help_theme_auto")
        case .light: L("settings_native_help_theme_light")
        case .dark: L("settings_native_help_theme_dark")
        }
    }

    /// Off, Soft, Strong: words only, never the pixels (owner; `EdgeBlur.label`, AppearanceStore.kt:67).
    static func label(_ blur: EdgeBlur) -> String {
        switch blur {
        case .off: L("settings_option_edge_blur_off")
        case .soft: L("settings_option_edge_blur_soft")
        case .strong: L("settings_option_edge_blur_strong")
        }
    }

    /// Automatic, or the percentage (NativeSettings.kt `sizeLabel`).
    static func interfaceSizeLabel(_ percent: Int) -> String {
        percent == InterfaceSize.automatic ? L("settings_native_interface_size_automatic") : L("update_card_percent", percent)
    }

    static func motionLabel(reduced: Bool) -> String {
        L(reduced ? "settings_native_animations_reduced" : "settings_native_animations_full")
    }

    // Literal names, so tools/l10n/check_usage.py sees every one of them
    static func label(_ palette: PaletteName) -> String {
        switch palette {
        case .delos: L("settings_option_palette_delos")
        case .ember: L("settings_option_palette_ember")
        case .rose: L("settings_option_palette_rose")
        case .orchid: L("settings_option_palette_orchid")
        case .dusk: L("settings_option_palette_dusk")
        case .iris: L("settings_option_palette_iris")
        case .graphite: L("settings_option_palette_graphite")
        case .mint: L("settings_option_palette_mint")
        }
    }

    static func label(_ background: BackgroundKind) -> String {
        switch background {
        case .aurora: L("settings_option_background_aurora")
        case .tide: L("settings_option_background_tide")
        case .silk: L("settings_option_background_silk")
        case .contour: L("settings_option_background_contour")
        case .nebula: L("settings_option_background_nebula")
        case .plasma: L("settings_option_background_plasma")
        case .lava: L("settings_option_background_lava")
        case .caustics: L("settings_option_background_caustics")
        case .bokeh: L("settings_option_background_bokeh")
        case .orbit: L("settings_option_background_orbit")
        case .still: L("settings_option_background_still")
        }
    }

    /// What a background looks like (`settings_native_help_background_<kind>`).
    static func help(_ background: BackgroundKind) -> String {
        switch background {
        case .aurora: L("settings_native_help_background_aurora")
        case .tide: L("settings_native_help_background_tide")
        case .silk: L("settings_native_help_background_silk")
        case .contour: L("settings_native_help_background_contour")
        case .nebula: L("settings_native_help_background_nebula")
        case .plasma: L("settings_native_help_background_plasma")
        case .lava: L("settings_native_help_background_lava")
        case .caustics: L("settings_native_help_background_caustics")
        case .bokeh: L("settings_native_help_background_bokeh")
        case .orbit: L("settings_native_help_background_orbit")
        case .still: L("settings_native_help_background_still")
        }
    }

    /// The dot beside a palette's name: its main hue (`hsl(accent, 90, 60)` of DELOS for Android), in either theme.
    static func swatch(_ palette: PaletteName) -> RGBA { hsl(Palette(palette).accent, 90, 60) }

    static func label(_ clock: ClockFormat) -> String {
        switch clock {
        case .system: L("settings_option_clock_system")
        case .h12: L("settings_option_clock_12")
        case .h24: L("settings_option_clock_24")
        }
    }

    /// What a clock format does. Android's line for System names Android's own setting: System has none here.
    static func help(_ clock: ClockFormat) -> String? {
        switch clock {
        case .system: nil
        case .h12: L("settings_native_help_clock_12")
        case .h24: L("settings_native_help_clock_24")
        }
    }

    // MARK: Rows

    private var interface: String { L("settings_native_section_interface") }

    private var themeRow: SettingRow {
        let label = Self.label(appearance.theme)
        return SettingRow(
            id: Self.theme, tab: .appearance, section: interface, icon: Symbols.darkMode, label: L("settings_native_theme_title"),
            value: .choice(label: label, options: Self.themes.map(Self.label), selected: Self.themes.firstIndex(of: appearance.theme)),
            help: Self.details(
                value: label,
                explanation: Self.help(appearance.theme),
                about: L("settings_native_theme_description")))
    }

    private var paletteRow: SettingRow {
        let label = Self.label(appearance.palette)
        // Each palette has its own text (Android `NativeSettingsHelp.kt:69 · palettes`); Material You leaves the row off with its note
        return SettingRow(
            id: Self.palette, tab: .appearance, section: interface, icon: Symbols.palette, label: L("settings_native_palette_title"),
            value: .choice(label: label, options: PaletteName.allCases.map(Self.label), selected: PaletteName.allCases.firstIndex(of: appearance.palette)),
            help: Self.details(
                value: label, explanation: materialYouOn ? nil : L("settings_native_help_palette_\(appearance.palette.rawValue)"),
                about: L(materialYouOn ? "settings_native_needs_material_you_off" : "settings_native_palette_description")),
            swatch: Self.swatch(appearance.palette), enabled: !materialYouOn)
    }

    /// Material You is on where it is offered (a profile from elsewhere keeps the palette).
    private var materialYouOn: Bool { offersMaterialYou && appearance.materialYou }

    private var materialYouRow: SettingRow {
        SettingRow(
            id: Self.materialYou, tab: .appearance, section: interface, icon: Symbols.systemColors,
            label: L("settings_native_material_you_title"), value: .toggle(appearance.materialYou),
            help: systemHue != nil ? L("settings_native_material_you_description")
                : L("settings_native_material_you_fallback_description", Self.label(.mint)))
    }

    private var backgroundRow: SettingRow {
        let label = Self.label(appearance.background)
        // Android's description of the row names its Android version; the chosen background's explanation stands alone. The light look shows
        // every kind as a still picture: its help promises no motion (NativeSettings.kt:322)
        return SettingRow(
            id: Self.background, tab: .appearance, section: interface, icon: Symbols.animation, label: L("settings_native_background_title"),
            value: .choice(label: label, options: BackgroundKind.allCases.map(Self.label), selected: BackgroundKind.allCases.firstIndex(of: appearance.background)),
            help: Self.backgroundHelp(appearance.background, still: LightLook.on))
    }

    static func backgroundHelp(_ background: BackgroundKind, still: Bool) -> String {
        details(value: label(background), explanation: still ? nil : help(background), about: still ? L("settings_native_background_description_still") : nil)
    }

    private var motionRow: SettingRow {
        let reduced = appearance.reducedMotion
        let label = Self.motionLabel(reduced: reduced)
        return SettingRow(
            id: Self.motion, tab: .appearance, section: interface, icon: Symbols.reducedMotion, label: L("settings_native_animations_title"),
            value: .choice(label: label, options: Self.motions.map(Self.motionLabel), selected: Self.motions.firstIndex(of: reduced)),
            help: Self.details(
                value: label,
                explanation: L(reduced ? "settings_native_help_motion_reduced" : "settings_native_help_motion_full"),
                about: L("settings_native_animations_description")))
    }

    /// Settings → Appearance → Interface → Edge blur (NativeSettings.kt:314-316, `edgeBlurValue` NativeSettings.kt:568-571). The
    /// help names Apple's off cases (Low Power Mode, reduced animations), not Android's.
    var edgeBlurRow: SettingRow {
        let label = Self.label(appearance.edgeBlur)
        return SettingRow(
            id: Self.edgeBlur, tab: .appearance, section: interface, icon: Symbols.blurOn, label: L("settings_native_edge_blur_title"),
            value: .choice(label: label, options: EdgeBlur.allCases.map(Self.label), selected: EdgeBlur.allCases.firstIndex(of: appearance.edgeBlur)),
            help: L("settings_native_edge_blur_description_apple"))
    }

    private var clockRow: SettingRow {
        let label = Self.label(appearance.clock)
        return SettingRow(
            id: Self.clock, tab: .appearance, section: interface, icon: Symbols.schedule, label: L("settings_native_clock_title"),
            value: .choice(label: label, options: ClockFormat.allCases.map(Self.label), selected: ClockFormat.allCases.firstIndex(of: appearance.clock)),
            help: Self.details(value: label, explanation: Self.help(appearance.clock), about: L("settings_native_clock_description")))
    }

    /// Settings → Appearance → Interface → Interface scale (NativeSettings.kt `ui_interface_size`): a choice of 80 % to 120 %
    /// with Automatic in the middle; choosing Automatic again is the reset (``InterfaceSize``).
    private var interfaceSizeRow: SettingRow {
        SettingRow(
            id: Self.interfaceSize, tab: .appearance, section: interface, icon: Symbols.formatSize,
            label: L("settings_native_interface_size_title"),
            value: .choice(label: Self.interfaceSizeLabel(appearance.interfaceSize), options: InterfaceSize.options.map(Self.interfaceSizeLabel),
                           selected: InterfaceSize.options.firstIndex(of: appearance.interfaceSize)),
            help: L("settings_native_interface_size_description"))
    }

    private var matchColorsRow: SettingRow {
        // Android's longer help names Material You, which has no counterpart here: the row's description stands alone
        SettingRow(
            id: Self.matchColors, tab: .appearance, section: interface, icon: Symbols.matchColors,
            label: L("settings_native_match_colors_title"),
            value: .toggle(appearance.matchGameColors),
            help: L(materialYouOn ? "settings_native_needs_material_you_off" : "settings_native_match_colors_description"),
            enabled: !materialYouOn)
    }

    private var heroBackgroundRow: SettingRow {
        SettingRow(
            id: Self.heroBackground, tab: .appearance, section: interface, icon: Symbols.wallpaper,
            label: L("settings_native_hero_background_title"),
            value: .toggle(appearance.heroBackground), help: L("settings_native_hero_background_description"))
    }

    private var heroBlurRow: SettingRow {
        SettingRow(
            id: Self.heroBlur, tab: .appearance, section: interface, icon: Symbols.blurOn, label: L("settings_native_hero_blur_title"),
            value: .slider(value: appearance.heroBlur, range: Self.blurRange, step: Self.heroStep, divisor: 1, unit: " px"),
            help: L("settings_native_hero_blur_description"), enabled: appearance.heroBackground)
    }

    private var heroOpacityRow: SettingRow {
        SettingRow(
            id: Self.heroOpacity, tab: .appearance, section: interface, icon: Symbols.opacity, label: L("settings_native_hero_opacity_title"),
            value: .slider(value: appearance.heroOpacity, range: Self.opacityRange, step: Self.heroStep, divisor: 1, unit: " %"),
            help: L("settings_native_hero_opacity_description"), enabled: appearance.heroBackground)
    }

    private var soundsRow: SettingRow {
        SettingRow(
            id: Self.sounds, tab: .audio, section: interface, icon: Symbols.musicNote, label: L("settings_native_sounds_title"),
            value: .toggle(appearance.sounds), help: L("settings_native_sounds_description"))
    }

    private var hapticsRow: SettingRow {
        SettingRow(
            id: Self.haptics, tab: .controls, section: interface, icon: Symbols.haptics, label: L("settings_native_haptics_title"),
            value: .toggle(appearance.haptics), help: L("settings_native_haptics_description"))
    }

    private var discordPresenceRow: SettingRow {
        SettingRow(
            id: Self.discordPresence, tab: .appearance, section: interface, icon: Symbols.group, label: L("discord_presence_title"),
            value: .toggle(appearance.discordPresence), help: L("discord_presence_description"))
    }

    /// `NativeSettingsHelp.details` (Android `NativeSettingsHelp.kt:17`, owner 2026-12-01): the chosen value with its own
    /// explanation alone; what the row does only when the value has no text of its own.
    static func details(value: String, explanation: String?, about: String?) -> String {
        if let explanation, !explanation.isEmpty { return "\(value)\n\(explanation)" }
        return about ?? value
    }

    // MARK: Changes

    /// Left / right (A: +1) on row [id]: the next value, wrapping around; a slider's next step on its grid, stopping at its
    /// ends; a toggle flips. False when nothing changed.
    @discardableResult
    mutating func step(_ id: String, by direction: Int) -> Bool {
        let before = appearance
        switch id {
        case Self.theme: appearance.theme = Self.next(appearance.theme, in: Self.themes, direction)
        case Self.materialYou where offersMaterialYou: appearance.materialYou.toggle()
        case Self.palette: appearance.palette = Self.next(appearance.palette, in: PaletteName.allCases, direction)
        case Self.matchColors: appearance.matchGameColors.toggle()
        case Self.clock: appearance.clock = Self.next(appearance.clock, in: ClockFormat.allCases, direction)
        case Self.background: appearance.background = Self.next(appearance.background, in: BackgroundKind.allCases, direction)
        case Self.heroBackground: appearance.heroBackground.toggle()
        case Self.heroBlur: slide(Self.heroBlur, to: appearance.heroBlur + direction * Self.heroStep)
        case Self.heroOpacity: slide(Self.heroOpacity, to: appearance.heroOpacity + direction * Self.heroStep)
        // Held at its ends, as Android's ◀ ▶ (InterfaceSize.step)
        case Self.interfaceSize: appearance.interfaceSize = InterfaceSize.step(appearance.interfaceSize, by: direction)
        case Self.motion: appearance.reducedMotion = Self.next(appearance.reducedMotion, in: Self.motions, direction)
        case Self.edgeBlur: appearance.edgeBlur = Self.next(appearance.edgeBlur, in: EdgeBlur.allCases, direction)
        case Self.sounds: appearance.sounds.toggle()
        case Self.haptics: appearance.haptics.toggle()
        case Self.discordPresence where offersDiscordPresence: appearance.discordPresence.toggle()
        default: break
        }
        return appearance != before
    }

    /// A value picked from a choice row's list.
    mutating func pick(_ id: String, option index: Int) {
        switch id {
        case Self.theme: if Self.themes.indices.contains(index) { appearance.theme = Self.themes[index] }
        case Self.palette: if PaletteName.allCases.indices.contains(index) { appearance.palette = PaletteName.allCases[index] }
        case Self.clock: if ClockFormat.allCases.indices.contains(index) { appearance.clock = ClockFormat.allCases[index] }
        case Self.background: if BackgroundKind.allCases.indices.contains(index) { appearance.background = BackgroundKind.allCases[index] }
        case Self.motion: if Self.motions.indices.contains(index) { appearance.reducedMotion = Self.motions[index] }
        case Self.edgeBlur: if EdgeBlur.allCases.indices.contains(index) { appearance.edgeBlur = EdgeBlur.allCases[index] }
        case Self.interfaceSize: if InterfaceSize.options.indices.contains(index) { appearance.interfaceSize = InterfaceSize.options[index] }
        default: break
        }
    }

    /// A slider's value (a step, or set on its track by touch), snapped to its grid within its range (Android's
    /// `RowValue.Slider` adjust).
    /// The blur and the opacity need the app background (Android disables their rows without it).
    mutating func slide(_ id: String, to value: Int) {
        func snapped(_ range: ClosedRange<Int>, _ step: Int) -> Int {
            let low = range.lowerBound
            return min(max(low + Int((Double(value - low) / Double(step)).rounded()) * step, low), range.upperBound)
        }
        switch id {
        case Self.heroBlur where appearance.heroBackground: appearance.heroBlur = snapped(Self.blurRange, Self.heroStep)
        case Self.heroOpacity where appearance.heroBackground: appearance.heroOpacity = snapped(Self.opacityRange, Self.heroStep)
        default: break
        }
    }

    private static func next<T: Equatable>(_ value: T, in list: [T], _ direction: Int) -> T {
        guard let index = list.firstIndex(of: value) else { return list[0] }
        return list[((index + direction) % list.count + list.count) % list.count]
    }
}
