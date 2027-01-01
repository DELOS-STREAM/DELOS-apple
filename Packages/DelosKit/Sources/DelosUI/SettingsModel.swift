import DelosCore
import DelosData
import DelosInput
import enum DelosMedia.FramePacing
import enum DelosMedia.RendererChoice
import enum DelosMedia.UpscalerMode
import struct DelosMedia.UpscalerSizes
import enum DelosMedia.VideoScaleMode
import struct DelosMedia.AudioOutputRoute
import struct DelosMedia.SurroundAuto
import enum DelosMedia.GpuFit
import struct DelosMedia.FrameGenerationSettings
import enum DelosInput.ShortcutButton
import Foundation

/// A tab of Settings (`SettingsTab` of DELOS for Android), in Android's order: Stream, Display, Audio, Controls,
/// Appearance (``AppearanceForm``), Covers (``CoversForm``: SteamGridDB), Devices (the default PC, skipping the start
/// screen, the paired PCs and pairing a new one) and About. The rows of the preference catalog are
/// ``SettingsCatalog``; the shell's own rows come from their forms.
enum SettingsTab: CaseIterable, Hashable, Sendable {
    case stream, display, audio, controls, appearance, covers, devices
    #if DELOS_XBOX
    /// An XBOX's alone, before About.
    case account
    #endif
    case about

    /// The tabs of [side]: those with a row there (About has at least the version).
    static func on(_ side: PlatformSide) -> [SettingsTab] { sides[side] ?? [] }
    private static let sides = Dictionary(uniqueKeysWithValues: PlatformSide.allCases.map { side in
        (side, allCases.filter { tab in SettingsSections.sections.contains { $0.tab == tab && $0.keys.contains { SettingScopes.of($0, side) != nil } } })
    })

    var label: String {
        switch self {
        case .stream: L("settings_tab_stream")
        case .display: L("settings_tab_display")
        case .audio: L("settings_tab_audio")
        case .controls: L("settings_tab_controls")
        case .appearance: L("settings_tab_appearance")
        case .covers: L("settings_tab_covers")
        case .devices: L("settings_tab_devices")
        #if DELOS_XBOX
        case .account: L("xbox_settings_tab_account")
        #endif
        case .about: L("settings_tab_about")
        }
    }

    var icon: String {
        switch self {
        case .stream: Symbols.cast
        case .display: Symbols.monitor
        case .audio: Symbols.graphicEq
        case .controls: Symbols.sportsEsports
        case .appearance: Symbols.appearance
        case .covers: Symbols.photoLibrary
        case .devices: Symbols.desktopWindows
        #if DELOS_XBOX
        case .account: Symbols.accountCircle
        #endif
        case .about: Symbols.info
        }
    }

    /// What the description panel says while no row of the tab is focused.
    var help: String {
        switch self {
        case .stream: L("settings_tab_stream_description")
        case .display: L("settings_tab_display_description")
        case .audio: L("settings_tab_audio_description")
        case .controls: L("settings_tab_controls_description")
        case .appearance: L("settings_tab_appearance_description")
        case .covers: L("settings_tab_covers_description")
        case .devices: L("settings_tab_devices_description")
        #if DELOS_XBOX
        case .account: L("xbox_settings_note")
        #endif
        case .about: L("settings_tab_about_description")
        }
    }

    /// The tab [direction] steps away (L1 / R1) on [side], wrapping around.
    func step(_ direction: Int, on side: PlatformSide = .pc) -> SettingsTab {
        let all = Self.on(side)
        guard let index = all.firstIndex(of: self) else { return all[0] }
        return all[((index + direction) % all.count + all.count) % all.count]
    }
}

/// The value side of a settings row (`RowValue` of DELOS for Android).
enum SettingValue: Equatable {
    case toggle(Bool)
    /// [label] of the current value; [options] the values a tap lists; [selected] the current one among them (nil: the
    /// stored value is not offered on this device).
    case choice(label: String, options: [String], selected: Int?)
    case slider(value: Int, range: ClosedRange<Int>, step: Int, divisor: Int, unit: String)
    /// Opens something (a screen, a dialog) or runs it; [label] is shown before the chevron (the API key's "Added").
    case action(label: String?)
    /// A value typed into a dialog (`RowValue.Text`): the custom resolution, bitrate and refresh rate.
    case text(String)
    /// Shows the effective app language and opens its system Settings page, not an in-app picker.
    case appSettings(language: String)
    /// Opens a list whose entries may change while it is open (``RowList``); [reading]: a number that may still be measured, after the label.
    case list(label: String, reading: Reading?)
    /// Shows a fact and does nothing (`RowValue.Info` of DELOS for Android): the app's origin.
    case info(String)
}

extension SettingValue {
    var changeCue: Cue {
        if case .toggle = self { .toggle } else { .step }
    }
    var pressCue: Cue? {
        switch self {
        case .toggle, .choice, .slider, .list: nil
        default: .open
        }
    }


    /// What a row that opens a dialog holds (`RowValue.Text`): the API key's state, a typed value.
    var heldText: String? {
        switch self {
        case .action(let label): label
        case .text(let value): value
        default: nil
        }
    }
}

/// One row of Settings: the key of the same setting in DELOS for Android, where it is, what it shows and its help.
struct SettingRow: Identifiable, Equatable {
    let id: String
    var tab: SettingsTab
    var section: String
    let icon: String
    let label: String
    let value: SettingValue
    /// The description panel's text: the chosen value and what it means, then what the setting does
    /// (`SettingsHelp.details`); the bitrate row adds the link guidance (``LinkGuidanceRows``).
    var help: String
    /// A color dot before a choice's value (`RowValue.Choice.swatch` of DELOS for Android: the palette's main hue).
    var swatch: RGBA? = nil
    /// False: the row is dimmed, its value cannot change and the panel says it is unavailable (`SettingsItem.enabled`).
    var enabled = true
    /// A line under the label (`SettingRow`'s `description`: the side menu's hidden-games count).
    var note: String? = nil
    /// What the profile has ("Profile: 225 Mbps") on a row that the app overrides (`RowOverride.profileLine` of DELOS
    /// for Android): the row then carries the CUSTOM badge and this line instead of its note.
    var customLine: String? = nil
    /// What the current value costs (GPU, latency, network): three chips on their own line above the label, which the row
    /// reserves room for (`SettingsItem.impact`).
    var impact: SettingImpact? = nil
    /// A slider's text at its minimum instead of the number (`RowValue.Slider.minText`: Gyro smoothing's "0 % (off)").
    var sliderMinText: String? = nil
    var sliderZones: [SliderZone] = []
    /// A second way to do the row above (`SettingsItem.attached`): indented under its icon, joined to it by a rounded
    /// connector, compact.
    var attached = false
    /// DELOS Pearl's and DELOS Tide's rows: the background benchmark's result (the row's dot and its help's badge;
    /// NativeSettings.kt:75-76 `SettingsItem.gpuFit`).
    var gpuFit: GpuFitNote? = nil
    /// A bar before a fact (`RowValue.Info(progress)`), 0 to 1.
    var progress: Double? = nil
    /// The second line of a subpage's entry (its main values) and of the switch over the advanced rows (their names; ``PagedRows``).
    var line: String? = nil
    /// What an app has of its own behind this row (a subpage's entry): the CUSTOM badge with this after it (Rows.kt `custom`).
    var inside: String? = nil
    /// Whose value it is (a subpage's entry: whose values it holds): a badge behind the name (``SettingsScopes``).
    var scopes: [ValueScope] = []
    /// One of a subpage's advanced rows, which stand in an inset group.
    var inset = false
}

/// A slider segment ends at this value; the next segment starts there.
struct SliderZone: Equatable {
    let limit: Int
    let color: RGBA
}

extension Array where Element == SettingRow {
    /// The rows in Android's presentation order with Android's section titles (`SettingsLayout.kt`, ported as
    /// ``SettingsSections``), then each section's rows together, the sections in the order they first appear (Android
    /// groups a tab's rows by section, so a category split across tabs still has one heading per tab). A row the table
    /// does not list keeps its section and stays after the listed row it followed.
    func groupedBySection() -> [SettingRow] {
        var keyed: [(order: Double, row: SettingRow)] = []
        var last = -1.0
        for (index, original) in enumerated() {
            var row = original
            if let placed = SettingsSections.place(row.id) {
                row.section = placed.title
                last = Double(placed.order)
                keyed.append((last, row))
            } else {
                keyed.append((last + Double(index + 1) / Double(count + 1), row))
            }
        }
        let sorted = keyed.enumerated().sorted { a, b in
            a.element.order != b.element.order ? a.element.order < b.element.order : a.offset < b.offset
        }.map(\.element.row)
        var order: [String] = []
        var bySection: [String: [SettingRow]] = [:]
        for row in sorted {
            if bySection[row.section] == nil { order.append(row.section) }
            bySection[row.section, default: []].append(row)
        }
        return order.flatMap { bySection[$0] ?? [] }
    }
}

/// What this device offers Settings (`SettingsCapabilities` of DELOS for Android).
struct StreamDevice: Equatable, Sendable {
    var pixelWidth: Int
    var pixelHeight: Int
    var maxFramesPerSecond: Int
    /// The formats VideoToolbox decodes in hardware (``DecoderSupport``).
    var decodable: VideoFormats
    /// The display shows HDR (``HDRDisplay``).
    var hdrDisplay = false
    /// The panel in landscape without its camera cutout (the notch or the Dynamic Island; ``CameraCutout``), nil without one:
    /// the Camera cutout row and, beside the cutout, the screen's own size (Android `SettingsCapabilities.cutoutWidth`).
    var cutoutFree: StreamResolution? = nil
    /// A touchscreen: the on-screen controls and their key layouts (Android's touchscreen-only categories) and the touch rows.
    var touchscreen = false
    /// A trackpad whose scrolling the trackpad rows tune (the Mac's, ``GameInput/scrollWheel(dx:dy:precise:)``).
    var trackpad = false
    /// The device's own gyroscope and accelerometer (Core Motion): the built-in motion rows.
    var deviceMotion = false
    /// A vibration motor the app can drive (Core Haptics): the device rumble rows and the rumble feel.
    var haptics = false
    /// Picture in Picture for the stream.
    var pictureInPicture = false
    /// The stream's sound can leave a USB DualSense's speaker for the device's own (Android's `usbHost`, which shows
    /// "Sound on this device"): iPhone and iPad, whose audio session overrides the output to the speaker.
    var dualSenseAudio = false
    /// A GPU upscaler for the stream (Metal on every supported device).
    var upscaler = true
    /// A PyroWave decoder.
    var pyroWave = false
    /// An iPad, Apple TV or Mac (``DeviceHardware/largeScreen``): the default resolution is its shape at 1080 lines.
    var largeScreen = false

    /// HDR streaming needs a hardware HEVC Main10 decoder and an HDR display, both as on Android
    /// (`SettingsCapabilities`: no HDR10 display or no Main10 hides the row).
    var supportsHDR: Bool { hdrDisplay && decodable.contains(.hevcMain10) }

    /// The screen's own size for [settings]: the display, or the panel without the cutout's band beside it
    /// (``StreamChoices/screen(display:cutout:settings:)``).
    func screen(_ settings: StreamSettings) -> StreamResolution {
        StreamChoices.screen(display: StreamResolution(width: pixelWidth, height: pixelHeight), cutout: cutoutFree, settings: settings)
    }

    /// The screen's resolution while the profile has not chosen one.
    func defaultResolution(_ settings: StreamSettings) -> StreamResolution {
        let own = screen(settings)
        return .forDisplay(pixelWidth: own.width, pixelHeight: own.height, large: largeScreen)
    }

    /// The catalog rows this device does not have (`SettingsCapabilities.hidden` plus the touchscreen-only categories and
    /// rows).
    func hides(_ spec: CatalogSpec) -> Bool {
        if spec.phoneOnly { return true }
        if !touchscreen, ["category_onscreen_controls", "category_special_key_layout", "category_virtual_trackpad_settings"].contains(spec.category) { return true }
        switch spec.id {
        case SettingKey.upscaler.rawValue, SettingKey.upscalerMode.rawValue, SettingKey.upscalerSharpness.rawValue,
             SettingKey.upscalerSupersampling.rawValue, SettingKey.pearlNet.rawValue:
            return !upscaler && !pyroWave
        // Ignoring the benchmark's limits only means something where DELOS Pearl or DELOS Tide can run (SettingsCapabilities.kt:138-139)
        case SettingKey.ignoreGpuFit.rawValue: return !upscaler
        case SettingKey.pyroWaveChroma.rawValue: return !pyroWave
        case SettingKey.deviceMotion.rawValue: return !deviceMotion
        case SettingKey.enablePip.rawValue: return !pictureInPicture
        // Camera cutout only on a screen that has one (Android SettingsCapabilities.kt, #166)
        case SettingKey.displayCutout.rawValue: return cutoutFree == nil
        // A device that cannot move the sound off a USB DualSense (SettingsCapabilities.kt:130, no USB host)
        case SettingKey.soundOnDevice.rawValue: return !dualSenseAudio
        // What the system keyboard types: only iPhone and iPad raise one in a stream (`StreamMenuCapabilities.systemKeyboard`)
        case SettingKey.enableCommitText.rawValue: return !touchscreen
        // What a finger does on the screen (Android's touch-only rows, hidden without a touchscreen)
        case SettingKey.touchMode.rawValue, SettingKey.multiTouchGestures.rawValue, SettingKey.rememberZoomPan.rawValue: return !touchscreen
        case SettingKey.trackpadSensitivity.rawValue, SettingKey.trackpadSwapAxis.rawValue:
            return !touchscreen && !trackpad
        // Rumble intensity scales the controller's rumble, not the device's motor: shown everywhere (Android)
        case "list_device_vibration", "seekbar_vibrate_fallback_strength", "list_rumble_feel",
             SettingKey.vibrateKeyboard.rawValue, SettingKey.geranosHaptics.rawValue,
             SettingKey.geranosRumble.rawValue:
            return !haptics
        default: return false
        }
    }
}

/// The rows of the preference catalog over one profile's ``StreamSettings`` (Stream, Display, Audio, Controls and the
/// catalog's Appearance rows), the profile's own shell rows (stream menu swipe, statistics position), and the changes the controller and touch make to them. Everything a row shows and does is here; the view
/// only draws it.
struct StreamSettingsForm: Equatable {
    var settings: StreamSettings
    /// The display the rows describe (Automatic resolution, Device native). The screen sets it again when the window changes
    /// (iPhone Duo folded or unfolded) without normalizing the settings again: a choice stays as it was made.
    var device: StreamDevice
    /// Whether the bitrate is chosen here (an app's bitrate override; nil: it is whenever the settings have one), which
    /// decides if a codec change keeps it for the codec left.
    var ownsBitrate: Bool? = nil
    /// The PyroWave colour detail row is listed whatever the codec (an app's settings, GameSettingsScreen.kt:126); Settings
    /// lists it only while PyroWave is chosen (SettingsScreen.kt:220).
    var listsPyroWaveChroma = false
    /// The audio output now (``AudioOutputRouteMonitor``): Surround's Auto choice shows what it gives there.
    var audioRoute: AudioOutputRoute
    /// The device's frame budget results (``FrameBudgetStore``): the upscaler, supersampling and DELOS Tide rows note a
    /// combination whose last stream dropped frames.
    var frameBudget = FrameBudgetStore()
    /// This device's GPU benchmark results (``GpuFitStore``): DELOS Pearl and DELOS Tide grey out when they do not fit.
    var gpuFit = GpuFitStore()
    /// The benchmark for ``gpuSize`` has not finished yet (``GpuFitRunner/testing(_:)``; NativeSettings.kt:103-104): the rows
    /// say the graphics chip is being tested.
    var gpuTesting = false

    init(settings: StreamSettings, device: StreamDevice, audioRoute: AudioOutputRoute = .stereo) {
        // Choices the device does not offer are replaced when the screen opens, as on Android
        self.settings = Self.normalized(settings, device: device)
        self.device = device
        self.audioRoute = audioRoute
    }

    private static func normalized(_ settings: StreamSettings, device: StreamDevice) -> StreamSettings {
        StreamChoices.normalized(
            settings, displayWidth: device.pixelWidth, displayHeight: device.pixelHeight,
            maxFramesPerSecond: device.maxFramesPerSecond, decodable: device.decodable,
            cutout: device.cutoutFree, pyroWave: device.pyroWave)
    }

    /// The screen's own size for these settings (beside a camera cutout, the panel without its band).
    var screen: StreamResolution { device.screen(settings) }

    static let aspectRatio = SettingKey.aspectRatio.rawValue
    static let resolution = "list_resolution"
    static let frameRate = "list_fps"
    static let bitrate = "seekbar_bitrate_kbps"
    static let codec = "video_format"
    static let hdr = "checkbox_enable_hdr"
    static let framePacing = "frame_pacing"
    static let hostAudio = "checkbox_host_audio"
    static let perfOverlay = "checkbox_enable_perf_overlay"
    static let perfOverlayLite = "checkbox_enable_perf_overlay_lite"
    static let statsPosition = SettingKey.statsPosition.rawValue
    /// The profile's shell rows (`nativeSettings`): stream menu buttons and swipe, statistics position.
    static let menuButtons = "ui_stream_menu_buttons"
    static let menuSwipe = "ui_stream_menu_swipe"
    /// The buttons that open the stream menu beside Select + Start, none by default.
    var menuButtonsChosen: Set<ShortcutButton> { MenuShortcuts.additional(settings.streamMenuButtons) }

    /// The buttons the recording returned.
    mutating func setMenuButtons(_ buttons: Set<ShortcutButton>) {
        settings.streamMenuButtons = ShortcutButton.stored(buttons)
    }

    /// The video the settings stream at as their rows name it: the resolution, the frame rate, the codec (and HDR where it is on;
    /// the tablet start card's, `DeviceScreens.kt · streamLines`).
    var videoLines: [String] {
        let gpu = gpuVerdict
        func label(_ id: String) -> String? {
            guard let spec = SettingsCatalog.all.first(where: { $0.id == id }), case .choice(let label, _, _)? = row(spec, gpu: gpu)?.value
            else { return nil }
            return label
        }
        let codec = label(Self.codec)
        return [label(Self.resolution), label(Self.frameRate), settings.hdr ? codec.map { L("home_meta_join", $0, "HDR") } : codec].compactMap { $0 }
    }

    /// The HDR row shows where HDR can work, and also while `hdr` is stored as on where it cannot (a profile from
    /// another device, another monitor): the row is then the way to switch it off.
    private var showsHDRRow: Bool { device.supportsHDR || settings.hdr }

    /// Every row of [tab]: the shell's own rows first, then the catalog's, as Android lists them.
    func rows(_ tab: SettingsTab) -> [SettingRow] { nativeRows(tab) + catalogRows(tab) }

    /// The catalog rows of [tab] in Android's order, without the ones this device does not have, with their cost chips.
    func catalogRows(_ tab: SettingsTab) -> [SettingRow] {
        let context = impactContext
        // Read once for the whole list: each read decodes the stored GPU measurements (every row asked twice, at every redraw)
        let gpu = gpuVerdict
        return SettingsCatalog.all.filter { $0.tab == tab && visible($0) }.compactMap { spec in
            guard var row = row(spec, gpu: gpu) else { return nil }
            row.impact = settingImpact(id: row.id, context: context)
            return row
        }
    }

    /// Every catalog row of every tab, by id (the App settings screen picks its rows from them).
    func catalogRow(_ id: String) -> SettingRow? {
        guard let spec = SettingsCatalog.spec(id), visible(spec), var row = row(spec, gpu: gpuVerdict) else { return nil }
        row.impact = settingImpact(id: row.id, context: impactContext)
        return row
    }

    /// DELOS Pearl's own rows, its neural model and supersampling quality (Sharpen only runs neither).
    static let pearlOnly: Set<String> = [SettingKey.pearlNet.rawValue, SettingKey.upscalerSupersampling.rawValue]

    /// Whether row [id] shows with the upscaler [mode] (Android `rowShownFor`, settings/UpscalerSave.kt; owner, 2026-12-14):
    /// DELOS Pearl's own rows only in its DELOS Pearl mode, hidden rather than greyed out. Settings, an app's settings and the
    /// PlayStation settings follow it.
    static func shown(_ id: String, mode: UpscalerMode) -> Bool { mode == .pearl || !pearlOnly.contains(id) }

    private func visible(_ spec: CatalogSpec) -> Bool {
        guard !device.hides(spec), Self.shown(spec.id, mode: UpscalerMode(value: settings.text(.upscalerMode))),
              GeranosPrefs.shows(spec.id, settings) else { return false }
        if spec.id == SettingKey.pyroWaveChroma.rawValue { return listsPyroWaveChroma || settings.codec == .pyroWave }
        return spec.id != Self.hdr || showsHDRRow
    }

    // MARK: The shell's own rows of the profile

    /// The stream menu's rows of Settings → Controls (`ui_stream_menu_buttons`, `ui_stream_menu_swipe`, and the Windows Back
    /// shortcuts that NativeSettings.kt lists in the same section).
    func streamMenuRows(_ tab: SettingsTab) -> [SettingRow] {
        tab == .controls ? [menuButtonsRow, menuSwipeRow] : []
    }

    func nativeRows(_ tab: SettingsTab) -> [SettingRow] {
        switch tab {
        case .controls:
            streamMenuRows(tab) + (device.touchscreen && settings.bool(.geranos) ? geranosRumbleRows + [oscPreviewRow] : [])
        case .display: [statsPositionRow]
        default: []
        }
    }

    /// Rumble feel and Device rumble strength once more, after the touch controls' Game vibration.
    private var geranosRumbleRows: [SettingRow] {
        guard device.haptics else { return [] }
        return [GeranosPrefs.feelRow, GeranosPrefs.strengthRow].filter { GeranosPrefs.shows($0, settings) }.compactMap { id in
            guard let row = rumbleRows.first(where: { $0.id == GeranosPrefs.setting(id) }) else { return nil }
            return SettingRow(id: id, tab: row.tab, section: L("subtitle_geranos"), icon: row.icon, label: row.label, value: row.value, help: row.help,
                              enabled: settings.rumble.enabled)
        }
    }

    /// "Preview on-screen controls" (Android's Debug info → On-screen controls → `osc_preview`; DELOS for Apple has no Debug
    /// screen, so it is the last of the touch controls' rows): the controls without a stream (``OnScreenControlsPreview``).
    static let oscPreview = "osc_preview"

    private var oscPreviewRow: SettingRow {
        SettingRow(
            id: Self.oscPreview, tab: .controls, section: L("subtitle_geranos"), icon: Symbols.joystick,
            label: L("debug_osc_label"), value: .action(label: nil), help: L("debug_osc_description"))
    }

    static func statsLabel(_ position: StatsPosition) -> String {
        switch position {
        case .topLeft: L("settings_native_stats_top_left")
        case .topRight: L("settings_native_stats_top_right")
        case .bottomLeft: L("settings_native_stats_bottom_left")
        case .bottomRight: L("settings_native_stats_bottom_right")
        }
    }

    private static func statsHelp(_ position: StatsPosition) -> String {
        switch position {
        case .topLeft: L("settings_native_help_stats_top_left")
        case .topRight: L("settings_native_help_stats_top_right")
        case .bottomLeft: L("settings_native_help_stats_bottom_left")
        case .bottomRight: L("settings_native_help_stats_bottom_right")
        }
    }

    private var statsPositionRow: SettingRow {
        let position = settings.statsPosition
        let label = Self.statsLabel(position)
        return SettingRow(
            id: Self.statsPosition, tab: .display, section: L("settings_native_section_statistics"), icon: Symbols.statsPosition,
            label: L("settings_native_stats_position_title"),
            value: .choice(label: label, options: StatsPosition.allCases.map(Self.statsLabel), selected: StatsPosition.allCases.firstIndex(of: position)),
            help: AppearanceForm.details(value: label, explanation: Self.statsHelp(position), about: L("settings_native_stats_position_description")))
    }

    // MARK: The values of the typed rows

    /// The resolutions: the display's own (nil: Android has no such row; it is the default here), then the four steps of the
    /// chosen aspect ratio by their numbers ("1920 × 1200", Android 1.6.1 `AspectRatios.name`), the native ones and the
    /// custom one.
    var resolutionOptions: [(value: StreamResolution?, label: String)] {
        let steps = StreamChoices.resolutions(
            displayWidth: screen.width, displayHeight: screen.height, custom: StreamChoices.customResolution(settings),
            aspect: settings.text(.aspectRatio))
        return [(nil, L("settings_screen_dot_join", L("videoformat_auto"), AspectRatios.name(device.defaultResolution(settings))))]
            + steps.map { choice in
                switch choice {
                case .preset(let r): (r, AspectRatios.name(r))
                case .native(let r, let portrait): (r, Self.nativeLabel(r, portrait: portrait))
                case .custom(let r): (r, L("settings_resolution_custom", AspectRatios.name(r)))
                }
            }
    }

    private static func nativeLabel(_ size: StreamResolution, portrait: Bool) -> String {
        L(portrait ? "settings_resolution_native_portrait" : "settings_resolution_native", AspectRatios.name(size))
    }

    /// The name of [size] where it is this screen's own, as in a PC's list (`SettingsCapabilities.named`); nil: another size.
    func nativeName(_ size: StreamResolution) -> String? {
        for case .native(let own, let portrait) in StreamChoices.resolutions(displayWidth: screen.width, displayHeight: screen.height) where own == size {
            return Self.nativeLabel(own, portrait: portrait)
        }
        return nil
    }

    /// The name of a frame rate a console streams at, "Native" where it is the screen's highest.
    func rateName(_ fps: Int) -> String { fps == device.maxFramesPerSecond ? L("settings_fps_native", fps) : Self.presetLabel(fps: fps) }

    /// The aspect ratios, Device native first labelled with the screen's ratio ("Device native (16:9)"). That ratio is listed
    /// once; a saved preset of it keeps its value under the same name (Android `SettingsCapabilities.deviceChoices`).
    var aspectRatioOptions: [(value: String, label: String)] {
        let own = AspectRatios.label(width: screen.width, height: screen.height)
        let twin = settings.text(.aspectRatio) == own ? AspectRatios.native : own
        return AspectRatios.choices.filter { $0 != twin }.map { value in
            (value, value == AspectRatios.native || value == own ? L("settings_aspect_native", own) : value)
        }
    }

    /// A new aspect ratio keeps the resolution when it is in the ratio's steps, else takes the same width, else the nearest
    /// height (Android `StreamSettingsStore.write` with `SettingsCapabilities.resolutionValues`); Automatic stays Automatic.
    private mutating func chooseAspectRatio(_ value: String) {
        settings.set(.aspectRatio, .text(value))
        guard let current = settings.resolution else { return }
        let steps = AspectRatios.values(aspect: value, width: screen.width, height: screen.height)
        if let next = AspectRatios.closest(current, in: steps) { settings.resolution = next }
    }

    /// Camera cutout changes the screen's own sizes (Android `StreamSettingsStore.write`): a resolution of the old list (the
    /// native one, a step of the native shape) becomes the new list's of nearest height, so Native stays native; any other
    /// resolution and Automatic stay.
    private mutating func followCutout(from before: StreamSettings) {
        guard let current = settings.resolution else { return }
        let old = device.screen(before)
        guard StreamChoices.resolutions(displayWidth: old.width, displayHeight: old.height, aspect: before.text(.aspectRatio))
            .contains(where: { $0.resolution == current }) else { return }
        let steps = AspectRatios.values(aspect: settings.text(.aspectRatio), width: screen.width, height: screen.height)
        if let next = AspectRatios.closest(current, in: steps) { settings.resolution = next }
    }

    /// A typed-in value as its row shows it, with its unit (Android `GameSettingsLogic.kt · textValueLabel`, owner 2026-12-01:
    /// every value names its unit): the custom frame rate in FPS, the custom bitrate in Mbps, the custom resolution as
    /// "1920 × 1080". Empty when nothing is set; the row keeps the typed text for its editor.
    nonisolated static func textValueLabel(_ id: String, _ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return "" }
        switch id {
        case "custom_refresh_rate": return L("settings_value_fps", text)
        case "edit_diy_bitrate": return "\(text) \(L("suffix_seekbar_bitrate_mbps"))"
        case "edit_diy_w_h": return text.replacingOccurrences(of: "x", with: " × ")
        default: return text
        }
    }

    var frameRateOptions: [(value: StreamChoices.FrameRate, label: String)] {
        StreamChoices.frameRates(
            maxFramesPerSecond: device.maxFramesPerSecond, unlocked: settings.bool(.unlockFps),
            custom: StreamChoices.customFrameRate(settings)
        ).map { choice in
            switch choice {
            case .preset(let fps): (choice, Self.presetLabel(fps: fps))
            case .native(let fps): (choice, L("settings_fps_native", fps))
            case .custom(_, let text): (choice, L("settings_fps_custom", text))
            }
        }
    }

    private mutating func chooseFrameRate(_ choice: StreamChoices.FrameRate) {
        settings.fps = choice.fps
        settings.customFrameRateChosen = choice.isCustom
    }

    var codecOptions: [(value: VideoCodec, label: String)] {
        VideoCodec.choices(decodable: device.decodable, pyroWave: device.pyroWave).map { ($0, Self.codecLabel($0)) }
    }

    private static func presetLabel(fps: Int) -> String {
        switch fps {
        case 30: L("fps_30")
        case 90: L("fps_90")
        case 120: L("fps_120")
        case 144: L("fps_144")
        case 165: L("fps_165")
        case 240: L("fps_240")
        default: L("fps_60")
        }
    }

    /// What the chosen codec means (`help_video_format_<value>`).
    static func codecHelp(_ codec: VideoCodec) -> String {
        switch codec {
        case .automatic: L("help_video_format_auto")
        case .av1: L("help_video_format_forceav1")
        case .hevc: L("help_video_format_forceh265")
        case .h264: L("help_video_format_neverh265")
        case .pyroWave: L("help_video_format_pyrowave_gpu")
        }
    }

    static func codecLabel(_ codec: VideoCodec) -> String {
        switch codec {
        case .automatic: L("videoformat_auto")
        case .av1: L("videoformat_av1always")
        case .hevc: L("videoformat_hevcalways")
        case .h264: L("videoformat_h264always")
        case .pyroWave: L("videoformat_pyrowave")
        }
    }

    /// The resolution the next stream asks for.
    var effectiveResolution: StreamResolution { settings.resolution ?? device.defaultResolution(settings) }

    /// What the upscaler works with for the next stream: its resolution on this display's whole panel (beside a camera
    /// cutout, the panel without its band), placed by the scale mode.
    var upscalerSizePlan: UpscalerSizePlan {
        UpscalerSizePlan(
            stream: effectiveResolution, displayWidth: screen.width, displayHeight: screen.height,
            scaleMode: VideoScaleMode(value: settings.text(.videoScaleMode)))
    }

    /// The sizes the upscaler will use for the next stream with the chosen mode and supersampling level.
    var upscalerSizes: UpscalerSizes {
        let upscaler = settings.upscalerSettings
        return upscalerSizePlan.sizes(mode: upscaler.mode, level: upscaler.supersamplingLevel)
    }

    /// The bitrate the slider shows: the chosen one, else the default for the resolution and frame rate.
    var effectiveBitrate: Int { settings.bitrate(at: effectiveResolution) }

    /// The frame pacing modes in Android's order (`arrays.xml` `video_frame_pacing_values`), which ``FramePacing``'s
    /// cases keep.
    var framePacingOptions: [(value: FramePacing, label: String)] {
        FramePacing.allCases.map { ($0, Self.pacingLabel($0)) }
    }

    private static func pacingLabel(_ mode: FramePacing) -> String {
        switch mode {
        case .phaseLock: L("pacing_phase_lock")
        case .fastVSync: L("pacing_fast_vsync")
        case .lowestLatency: L("pacing_latency")
        case .balanced: L("pacing_balanced")
        case .capFPS: L("pacing_balanced_alt")
        case .smoothness: L("pacing_smoothness")
        case .warp: L("pacing_warp")
        case .warp2: L("pacing_warp2")
        }
    }

    static func pacingHelp(_ mode: FramePacing) -> String {
        switch mode {
        case .phaseLock: L("help_frame_pacing_phase_lock")
        case .fastVSync: L("help_frame_pacing_fast_vsync")
        case .lowestLatency: L("help_frame_pacing_latency")
        case .balanced: L("help_frame_pacing_balanced")
        case .capFPS: L("help_frame_pacing_cap_fps")
        case .smoothness: L("help_frame_pacing_smoothness")
        case .warp: L("help_frame_pacing_warp")
        case .warp2: L("help_frame_pacing_warp2")
        }
    }

    // MARK: Rows

    /// The row of [spec] with this device's GPU verdict [gpu] (``gpuVerdict``), nil for a row another part of the app builds (the
    /// language row, the rumble rows of ``typedRow(_:)``).
    func row(_ spec: CatalogSpec, gpu: GpuVerdict?) -> SettingRow? {
        let enabled = isEnabled(spec, gpu: gpu)
        let row: SettingRow?
        switch spec.kind {
        case .typed:
            row = typedRow(spec)
        case .toggle:
            row = SettingRow(
                id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
                value: .toggle(spec.key.map(settings.bool) ?? false), help: details(spec, value: nil, explanation: nil))
        case .choice where spec.id == Self.rumbleDevice:
            row = typedRow(spec)
        case .choice where spec.id == SettingKey.upscalerSupersampling.rawValue:
            row = supersamplingRow(spec)
        case .choice:
            let options = choices(spec)
            let current = spec.key.map(settings.text) ?? ""
            let selected = options.firstIndex { $0.value == current }
            let known = selected.map { options[$0] } ?? allChoices(spec).first { $0.value == current }
            let label = selected.map { options[$0].label } ?? L("settings_choice_unavailable", known?.label ?? current)
            row = SettingRow(
                id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
                value: .choice(label: label, options: options.map(\.label), selected: selected),
                help: details(spec, value: known?.label, explanation: known?.help, unavailable: selected == nil))
        case let .slider(range, step, divisor, unit):
            row = SettingRow(
                id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
                value: .slider(value: spec.key.map(settings.int) ?? range.lowerBound, range: range, step: step, divisor: divisor, unit: unit),
                help: details(spec, value: nil, explanation: nil),
                sliderMinText: spec.id == SettingKey.gyroSmoothing.rawValue ? L("settings_screen_gyro_off", 0) : nil)
        case .text:
            row = SettingRow(
                id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
                value: .text(spec.key.map(settings.text) ?? ""), help: details(spec, value: nil, explanation: nil))
        case .action:
            row = SettingRow(
                id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
                value: .action(label: nil), help: details(spec, value: nil, explanation: nil))
        }
        guard var row else { return nil }
        row.enabled = row.enabled && enabled
        row.gpuFit = Self.gpuFit(spec.id, pearlMode: settings.upscalerSettings.mode == .pearl, gpu: gpu)
        return row
    }

    /// The rows with a field of their own in ``StreamSettings``. The rumble rows (`checkbox_enable_rumble`,
    /// `list_rumble_feel`, `list_device_vibration`, `seekbar_vibrate_fallback_strength`)
    /// belong to the rumble settings (`StreamSettings.rumble`), which build them in this slot; the language row is
    /// ``AppLanguageSetting``'s.
    private func typedRow(_ spec: CatalogSpec) -> SettingRow? {
        switch spec.id {
        case Self.aspectRatio: aspectRatioRow(spec)
        case Self.resolution: resolutionRow(spec)
        case Self.frameRate: frameRateRow(spec)
        case Self.bitrate: bitrateRow(spec)
        case Self.codec: codecRow(spec)
        case Self.framePacing: framePacingRow(spec)
        case Self.hdr: toggleRow(spec, settings.hdr)
        case Self.hostAudio: toggleRow(spec, settings.playAudioOnHost)
        case Self.perfOverlay: toggleRow(spec, settings.statisticsOverlay.isShown)
        case Self.perfOverlayLite: toggleRow(spec, settings.statisticsOverlay == .compact)
        case Self.rumbleEnabled, Self.rumbleFeel, Self.rumbleDevice, Self.rumbleStrength:
            rumbleRows.first { $0.id == spec.id }
        default: nil
        }
    }

    private func toggleRow(_ spec: CatalogSpec, _ on: Bool) -> SettingRow {
        SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label, value: .toggle(on),
            help: details(spec, value: nil, explanation: nil))
    }

    /// The supersampling levels with the size each renders at on this display ("1.33× · 3226 × 2224"; the bare factor
    /// where that size is over the upscaler's limit), and the explanation of the chosen one for this display. The
    /// catalog's labels and help name a 1080p display's sizes, so they are not shown.
    private func supersamplingRow(_ spec: CatalogSpec) -> SettingRow {
        let plan = upscalerSizePlan, upscaler = settings.upscalerSettings
        let choices = allChoices(spec)
        let current = settings.text(.upscalerSupersampling)
        let selected = choices.firstIndex { $0.value == current }
        let labels = choices.map { UpscalerSizeText.levelLabel(Int($0.value) ?? 1, plan: plan, mode: upscaler.mode) }
        let label = selected.map { labels[$0] } ?? L("settings_choice_unavailable", current)
        let explanation = UpscalerSizeText.levelHelp(upscaler.supersamplingLevel, plan: plan, mode: upscaler.mode)
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: label, options: labels, selected: selected),
            help: details(spec, value: label, explanation: explanation, unavailable: selected == nil))
    }

    /// The aspect ratio row (Android 1.6.1 `AspectRatios.KEY`): each ratio explains itself (`help_list_aspect_ratio_16_9`).
    private func aspectRatioRow(_ spec: CatalogSpec) -> SettingRow {
        let options = aspectRatioOptions
        let current = settings.text(.aspectRatio)
        let selected = options.firstIndex { $0.value == current }
        let label = selected.map { options[$0].label } ?? current
        let explanation = selected.map { Self.aspectRatioHelp(options[$0].value) }
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: label, options: options.map(\.label), selected: selected),
            help: details(spec, value: label, explanation: explanation, unavailable: selected == nil))
    }

    static func aspectRatioHelp(_ value: String) -> String {
        switch value {
        case "16:9": L("help_list_aspect_ratio_16_9")
        case "16:10": L("help_list_aspect_ratio_16_10")
        case "21:9": L("help_list_aspect_ratio_21_9")
        case "32:9": L("help_list_aspect_ratio_32_9")
        case "4:3": L("help_list_aspect_ratio_4_3")
        case "3:2": L("help_list_aspect_ratio_3_2")
        default: L("help_list_aspect_ratio_native")
        }
    }

    private func resolutionRow(_ spec: CatalogSpec) -> SettingRow {
        let options = resolutionOptions
        let selected = options.firstIndex { $0.value == settings.resolution }
        let label = selected.map { options[$0].label } ?? L("settings_choice_unavailable", effectiveResolution.text)
        let explanation = L("help_dynamic_resolution", "\(effectiveResolution.width) × \(effectiveResolution.height)")
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: label, options: options.map(\.label), selected: selected),
            help: details(spec, value: label, explanation: explanation, unavailable: selected == nil))
    }

    private func frameRateRow(_ spec: CatalogSpec) -> SettingRow {
        let options = frameRateOptions
        let selected = options.firstIndex { $0.value.isChosen(by: settings) }
        let label = selected.map { options[$0].label } ?? L("settings_choice_unavailable", "\(settings.fps)")
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: label, options: options.map(\.label), selected: selected),
            help: details(spec, value: label, explanation: L("help_dynamic_fps", "\(settings.fps)"), unavailable: selected == nil))
    }

    private func bitrateRow(_ spec: CatalogSpec) -> SettingRow {
        SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .slider(
                value: effectiveBitrate, range: StreamSettings.bitrateRange, step: StreamSettings.bitrateStep, divisor: 1000,
                unit: CatalogSpec.unit(L("suffix_seekbar_bitrate_mbps"))),
            help: details(spec, value: nil, explanation: nil))
    }

    private func codecRow(_ spec: CatalogSpec) -> SettingRow {
        let options = codecOptions
        let selected = options.firstIndex { $0.value == settings.codec }
        let label = selected.map { options[$0].label } ?? L("settings_choice_unavailable", Self.codecLabel(settings.codec))
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: label, options: options.map(\.label), selected: selected),
            help: details(spec, value: label, explanation: Self.codecHelp(settings.codec), unavailable: selected == nil))
    }

    /// "Not set" or the recorded buttons; the list clears them or records new ones, and a step records (the row's own
    /// value is never a choice of its list once buttons are set).
    private var menuButtonsRow: SettingRow {
        let buttons = menuButtonsChosen
        let label = buttons.isEmpty ? L("row_not_set") : StreamMenuButtonsText.label(buttons)
        return SettingRow(
            id: Self.menuButtons, tab: .controls, section: L("settings_native_section_stream_menu"), icon: Symbols.streamMenuButtons,
            label: L("settings_native_menu_buttons_title"),
            value: .choice(label: label, options: [L("row_not_set"), L("settings_native_menu_buttons_record")], selected: buttons.isEmpty ? 0 : nil),
            help: AppearanceForm.details(value: label, explanation: nil, about: L("settings_native_menu_buttons_description")))
    }

    private var menuSwipeRow: SettingRow {
        SettingRow(
            id: Self.menuSwipe, tab: .controls, section: L("settings_native_section_stream_menu"), icon: Symbols.swipeUp,
            label: L("settings_native_menu_swipe_title"), value: .toggle(settings.streamMenuSwipe),
            help: L("settings_native_menu_swipe_description"))
    }

    private func framePacingRow(_ spec: CatalogSpec) -> SettingRow {
        let options = framePacingOptions
        let selected = options.firstIndex { $0.value == settings.framePacing }
        let label = Self.pacingLabel(settings.framePacing)
        return SettingRow(
            id: spec.id, tab: spec.tab, section: spec.section, icon: spec.icon, label: spec.label,
            value: .choice(label: selected == nil ? L("settings_choice_unavailable", label) : label, options: options.map(\.label), selected: selected),
            help: details(spec, value: label, explanation: Self.pacingHelp(settings.framePacing), unavailable: selected == nil))
    }

    // MARK: Choices, availability and help

    /// Every value of a list row with its label, as the catalog has them.
    private func allChoices(_ spec: CatalogSpec) -> [CatalogChoice] {
        guard case .choice(let choices) = spec.kind else { return [] }
        return choices
    }

    /// The values of a list row this device offers (`SettingsCapabilities.choices`). Surround's Auto choice names what the
    /// current output gives ("Auto (7.1 · spatial audio)", Android `audioconf_auto_preview`).
    func choices(_ spec: CatalogSpec) -> [CatalogChoice] {
        let all = allChoices(spec)
        guard spec.id == SettingKey.audioConfiguration.rawValue else { return all }
        return all.map { choice in
            guard choice.value == "auto" else { return choice }
            return CatalogChoice(value: choice.value, label: Self.surroundAutoLabel(audioRoute.surroundAuto()), help: choice.help)
        }
    }

    /// "Auto (7.1 · spatial audio)", "Auto (5.1)", "Auto (stereo)" (Android `audioconf_auto_preview`).
    static func surroundAutoLabel(_ auto: SurroundAuto) -> String {
        let layout = switch auto.channels {
        case 8: "7.1"
        case 6: "5.1"
        default: L("audioconf_auto_stereo")
        }
        let preview = auto.spatial ? "\(layout) · \(L("audioconf_spatial_audio"))" : layout
        return L("audioconf_auto_preview", L("audioconf_auto"), preview)
    }

    /// Whether the row can change (`StreamSettingsStore.enabled`): the rules between settings, then the dependency chain
    /// (`android:dependency`: the row it depends on is on, and so is that one's).
    func isEnabled(_ spec: CatalogSpec) -> Bool { isEnabled(spec, gpu: gpuVerdict) }

    /// ``isEnabled(_:)`` with the verdict [gpu] (``gpuVerdict``) read once by the caller.
    private func isEnabled(_ spec: CatalogSpec, gpu: GpuVerdict?) -> Bool {
        let pyro = settings.codec == .pyroWave
        switch spec.id {
        // PyroWave has its own decoder; the hardware decoder's options do not apply
        case SettingKey.frameGeneration.rawValue:
            if !device.upscaler || RendererChoice.current == .layer { return false }
        case SettingKey.asyncDecode.rawValue: if pyro { return false }
        // With Gamepad rumble off nothing of a game vibrates
        case SettingKey.geranosRumble.rawValue: if !settings.rumble.enabled { return false }
        // 4:4:4 is PyroWave's alone and is never offered with HDR
        case SettingKey.pyroWaveChroma.rawValue: if !pyro || settings.hdr { return false }
        case SettingKey.upscaler.rawValue, SettingKey.upscalerMode.rawValue, SettingKey.upscalerSharpness.rawValue:
            if !device.upscaler && !pyro { return false }
        case SettingKey.upscalerSupersampling.rawValue:
            if !device.upscaler && !pyro { return false }
            // Sharpen only never scales, so there is no supersampling quality to choose
            if settings.text(.upscalerMode) == "sharpen" { return false }
        // The neural model guides DELOS Pearl only: Sharpen only does not run it. A PyroWave stream runs the same Metal DELOS Pearl
        // with its net here, so it keeps the row like the other upscaler rows
        case SettingKey.pearlNet.rawValue:
            if (!device.upscaler && !pyro) || settings.text(.upscalerMode) == "sharpen" { return false }
        case SettingKey.gyroSmoothing.rawValue: if !gyroSourceOn { return false }
        default: break
        }
        // What this device's GPU cannot fit greys out (StreamSettingsStore.kt:64-70 enabled with its GpuVerdict, owner 2026-12-13):
        // Pearl's switch and neural model in its Pearl mode, the Mode row then stays open for Sharpen only; DELOS Tide without room
        // or fit. A row whose feature is on stays open, so it can be turned off (a stream starts without it anyway, GpuFitStore.apply)
        if let gpu {
            let pearlMode = settings.upscalerSettings.mode == .pearl
            let pearlOn = settings.bool(.upscaler)
            if !gpu.pearlFits, pearlMode, !pearlOn, spec.id == SettingKey.upscaler.rawValue || spec.id == SettingKey.pearlNet.rawValue { return false }
            // The Mode row stays open for Sharpen only, but not back to DELOS Pearl while the upscaler is on: that would turn on a
            // Pearl that does not fit (owner, 2026-12-14; StreamSettingsStore.kt:68-70); with the upscaler off it opens again
            if !gpu.pearlFits, spec.id == SettingKey.upscalerMode.rawValue { return !(pearlOn && !pearlMode) }
            let tideOn = FrameGenerationSettings(value: settings.text(.frameGeneration)).enabled
            if spec.id == SettingKey.frameGeneration.rawValue, !gpu.tideFits, !tideOn { return false }
        }
        var seen: Set<String> = []
        var parent = spec.dependency
        while let id = parent {
            guard seen.insert(id).inserted else { return false }
            guard let parentSpec = SettingsCatalog.spec(id) else { return true }
            guard dependencyValue(parentSpec) else { return false }
            parent = parentSpec.dependency
        }
        return true
    }

    /// Whether a gyroscope source is on, which Gyro smoothing acts on (`gyroSourceEnabled`): the gamepad's sensors
    /// (GameController reads them on every supported system) or the device's own.
    var gyroSourceOn: Bool { settings.bool(.gamepadMotionSensors) || settings.text(.deviceMotion) != DeviceUse.off.rawValue }

    /// A row's value as a dependency sees it: on, or not empty.
    private func dependencyValue(_ spec: CatalogSpec) -> Bool {
        if spec.id == Self.perfOverlay { return settings.statisticsOverlay.isShown }
        if spec.id == Self.rumbleDevice { return settings.rumble.device != .off }
        guard let key = spec.key else { return true }
        switch settings.value(key) {
        case .bool(let on): return on
        case .text(let text): return !text.isEmpty
        case .int: return true
        }
    }

    /// The note that the other settings add to a row's help (`SettingsHelp.context`).
    private func contextNote(_ id: String) -> String? {
        let pyro = settings.codec == .pyroWave
        switch id {
        case SettingKey.frameGeneration.rawValue where !device.upscaler || RendererChoice.current == .layer:
            return L("frame_generation_unavailable_metal")
        case Self.bitrate:
            return settings.pyroWaveRecommendedKbps(displayResolution: device.defaultResolution(settings))
                .map { L("help_note_pyrowave_recommends", $0 / 1000) }
        case SettingKey.asyncDecode.rawValue:
            return pyro ? L("help_note_not_with_pyrowave") : nil
        case SettingKey.pyroWaveChroma.rawValue where !pyro: return L("help_note_needs_pyrowave")
        case SettingKey.pyroWaveChroma.rawValue where settings.hdr: return L("help_note_hdr_420")
        // What the upscaler makes of the next stream on this display
        case Self.resolution, SettingKey.upscaler.rawValue, SettingKey.upscalerMode.rawValue:
            guard settings.bool(.upscaler), device.upscaler || pyro else { return nil }
            return UpscalerSizeText.note(stream: effectiveResolution, sizes: upscalerSizes)
        case SettingKey.upscalerSupersampling.rawValue where settings.text(.upscalerMode) == "sharpen": return L("help_note_sharpen_only")
        case SettingKey.pearlNet.rawValue where settings.text(.upscalerMode) == "sharpen": return L("help_note_sharpen_only")
        case SettingKey.upscalerSupersampling.rawValue where upscalerSizes.mode != .sharpen && !upscalerSizePlan.isNativeInput:
            return L("help_note_supersampling_needs_native", UpscalerSizeText.size(upscalerSizePlan.display))
        default: return nil
        }
    }

    /// The display the GPU benchmark measures for: this panel (beside a camera cutout, without its band) at its fastest refresh.
    var gpuDisplay: GpuDisplay {
        GpuDisplay(width: screen.width, height: screen.height, refreshHz: Double(device.maxFramesPerSecond), hdr: device.hdrDisplay)
    }

    /// What the next stream runs with, as the GPU benchmark and its rule see it (Android `GpuStream.of`).
    var gpuStream: GpuStream {
        let upscaler = settings.upscalerSettings
        let tide = FrameGenerationSettings(value: settings.text(.frameGeneration))
        return GpuStream(
            width: effectiveResolution.width, height: effectiveResolution.height, fps: Double(settings.fps), hdr: settings.hdr,
            pearl: upscaler.enabled && upscaler.mode == .pearl, supersamplingLevel: upscaler.supersamplingLevel,
            frameGenerationMultiplier: tide.enabled ? tide.multiplier : 1, ignoreLimits: settings.bool(.ignoreGpuFit))
    }

    /// The sizes the benchmark runs at for the next stream. A PyroWave stream runs the same Metal DELOS Pearl and DELOS Tide
    /// passes, so it is measured like any other codec.
    var gpuSize: GpuFit.Size? { gpuStream.size(gpuDisplay) }

    /// Whether DELOS Pearl and DELOS Tide fit the next stream on this device (``GpuFitStore``), PyroWave's too.
    var gpuVerdict: GpuVerdict? {
        var verdict = gpuFit.verdict(gpuStream, display: gpuDisplay)
        verdict.testing = gpuTesting && !verdict.measured
        return verdict
    }

    /// Turns off a DELOS Pearl (in its Pearl mode) or DELOS Tide that is on but that [gpu] finds too slow for these settings
    /// (StreamSettingsStore.kt:84-97 `turnOffWhatDoesNotFit`; owner, 2026-12-14: a higher resolution or frame rate chosen after
    /// turning them on must not leave them on); its row is then greyed out. Only a measurement decides, and Tide without room;
    /// turning back to settings that fit leaves them off. True when something was turned off.
    @discardableResult
    mutating func turnOffWhatDoesNotFit(_ gpu: GpuVerdict) -> Bool {
        var changed = false
        if gpu.measured && !gpu.pearlFits && settings.upscalerSettings.mode == .pearl && settings.bool(.upscaler) {
            settings.set(.upscaler, .bool(false))
            changed = true
        }
        var tide = FrameGenerationSettings(value: settings.text(.frameGeneration))
        if tide.enabled && !gpu.tideFits && (gpu.measured || !gpu.tideRoom) {
            tide.enabled = false
            settings.set(.frameGeneration, .text(tide.storedValue))
            changed = true
        }
        return changed
    }

    /// The background benchmark's result for row [id] (``gpuFit(_:pearlMode:gpu:)`` with ``gpuVerdict``).
    func gpuFit(_ id: String) -> GpuFitNote? {
        Self.gpuFit(id, pearlMode: settings.upscalerSettings.mode == .pearl, gpu: gpuVerdict)
    }

    /// The background benchmark's result for DELOS Pearl's rows (in its Pearl mode) and DELOS Tide's row (SettingsHelp.kt:61-90
    /// `gpuFit`; [gpu], the same verdict ``isEnabled(_:)`` greys them out by): whether it fits and the sentence that says so, or
    /// why not (no room for Tide's frames at this frame rate, or the GPU cannot keep up). Nil for other rows, no verdict (a nil
    /// [gpu]) and sizes not measured yet.
    static func gpuFit(_ id: String, pearlMode: Bool, gpu: GpuVerdict?) -> GpuFitNote? {
        // Every row of a tab asks, a few have a note: the sentences are made only for those (each is a localized lookup)
        let pearlRow = pearlRows.contains(id) && (pearlMode || id == SettingKey.upscalerMode.rawValue)
        guard let gpu, pearlRow || id == SettingKey.frameGeneration.rawValue else { return nil }
        let size = L("help_gpu_stream_size", gpu.lines, gpu.fps)
        let testing = GpuFitNote(state: .testing, text: L("help_note_gpu_testing", size))
        // The Mode row tells Pearl's result in Sharpen only too: it is the choice Pearl's verdict closes (SettingsHelp.kt:72-73)
        if pearlRow {
            if gpu.measured {
                switch gpu.pearl {
                case .fits: return GpuFitNote(state: .fits, text: L("help_note_gpu_pearl_fits", size))
                case .edge: return GpuFitNote(state: .edge, text: L("help_note_gpu_pearl_edge", size))
                case .tooSlow: return GpuFitNote(state: .tooSlow, text: L("help_note_gpu_pearl", size))
                }
            }
            return gpu.testing ? testing : nil
        }
        if !gpu.tideRoom { return GpuFitNote(state: .tooSlow, text: L("help_note_tide_no_room", gpu.fps, gpu.refreshHz)) }
        if !gpu.measured { return gpu.testing ? testing : nil }
        switch gpu.tide {
        case .fits: return GpuFitNote(state: .fits, text: L("help_note_gpu_tide_fits", size))
        case .edge: return GpuFitNote(state: .edge, text: L("help_note_gpu_tide_edge", size))
        case .tooSlow: return GpuFitNote(state: .tooSlow, text: L("help_note_gpu_tide", size))
        }
    }

    private static let pearlRows: Set<String> = [
        SettingKey.upscaler.rawValue, SettingKey.upscalerMode.rawValue, SettingKey.pearlNet.rawValue, SettingKey.upscalerSupersampling.rawValue,
    ]

    /// The rows that show the benchmark's dot: DELOS Pearl's switch, its supersampling (DELOS Pearl's verdict at the chosen level;
    /// owner, 2026-12-14) and DELOS Tide's row; their other rows only say it in the help (SettingsHelp.kt:96-100 `showsGpuFitDot`).
    static func showsGpuFitDot(_ id: String) -> Bool {
        id == SettingKey.upscaler.rawValue || id == SettingKey.upscalerSupersampling.rawValue || id == SettingKey.frameGeneration.rawValue
    }

    private func details(_ spec: CatalogSpec, value: String?, explanation: String?, unavailable: Bool = false) -> String {
        let budget = frameBudget.note(spec.id, settings: settings).map {
            L($0 == .supersampled ? "help_note_frame_budget_supersampling" : "help_note_frame_budget")
        }
        // DELOS Pearl's and DELOS Tide's benchmark result is not part of it: the help shows it as its own badge (``gpuFit(_:)``)
        let note = [contextNote(spec.id), budget].compactMap { $0 }.joined(separator: "\n")
        return Self.details(
            value: value, explanation: explanation, unavailable: unavailable, note: note.isEmpty ? nil : note, about: spec.help)
    }

    /// `SettingsHelp.details` (Android `SettingsHelp.kt:43`, owner 2026-12-01): the chosen [value] with its own [explanation] alone,
    /// never followed by what the setting does; the setting's description ([about]) only when there is no chosen value with a
    /// text of its own. The note that it is unavailable and the [note] the other settings add follow either.
    static func details(value: String?, explanation: String?, unavailable: Bool, note: String? = nil, about: String?) -> String {
        let head = value.flatMap { value in explanation.flatMap { $0.isEmpty ? nil : "\(value)\n\($0)" } } ?? about
        return [
            head?.isEmpty == false ? head : nil,
            unavailable ? L("help_note_unavailable") : nil,
            note,
        ].compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: Changes

    /// Left / right (A: +1) on row [id]: the next choice, wrapping around (`nextSettingChoice`), or [direction] steps of
    /// a slider landing on its grid; a toggle flips. False when nothing changed.
    @discardableResult
    mutating func step(_ id: String, by direction: Int) -> Bool {
        let before = settings
        switch id {
        case Self.aspectRatio: chooseAspectRatio(Self.next(settings.text(.aspectRatio), in: aspectRatioOptions.map(\.value), direction))
        case Self.resolution: settings.resolution = Self.next(settings.resolution, in: resolutionOptions.map(\.value), direction)
        case Self.frameRate:
            let choices = frameRateOptions.map(\.value)
            chooseFrameRate(Self.next(choices.first { $0.isChosen(by: settings) } ?? .preset(settings.fps), in: choices, direction))
        case Self.codec: setCodec(Self.next(settings.codec, in: codecOptions.map(\.value), direction))
        case Self.framePacing: settings.framePacing = Self.next(settings.framePacing, in: framePacingOptions.map(\.value), direction)
        case Self.bitrate: setBitrate(effectiveBitrate + direction * StreamSettings.bitrateStep)
        case Self.hdr where showsHDRRow: settings.hdr.toggle()
        case Self.hostAudio: settings.playAudioOnHost.toggle()
        case Self.perfOverlay: settings.statisticsOverlay = settings.statisticsOverlay.isShown ? .off : .full
        case Self.perfOverlayLite where settings.statisticsOverlay.isShown:
            settings.statisticsOverlay = settings.statisticsOverlay == .compact ? .full : .compact
        case Self.menuSwipe: settings.streamMenuSwipe.toggle()
        case Self.statsPosition:
            settings.set(.statsPosition, .text(Self.next(settings.statsPosition, in: StatsPosition.allCases, direction).rawValue))
        case GeranosPrefs.strengthRow where settings.rumble.enabled: settings.rumble.deviceStrength += direction
        case GeranosPrefs.feelRow: stepRumble(Self.rumbleFeel, by: direction)
        default:
            guard let spec = SettingsCatalog.spec(id), let key = spec.key else { stepRumble(id, by: direction); break }
            switch spec.kind {
            case .toggle: settings.set(key, .bool(!settings.bool(key)))
            case .choice:
                let values = choices(spec).map(\.value)
                settings.set(key, .text(Self.next(settings.text(key), in: values, direction)))
            case let .slider(_, step, _, _): setSlider(key, settings.int(key) + direction * step, step: step)
            case .typed, .text, .action: break
            }
        }
        settled(after: before)
        return settings != before
    }

    /// A value picked from a choice row's list.
    mutating func pick(_ id: String, option index: Int) {
        let before = settings
        switch id {
        case Self.aspectRatio: if aspectRatioOptions.indices.contains(index) { chooseAspectRatio(aspectRatioOptions[index].value) }
        case Self.resolution: if resolutionOptions.indices.contains(index) { settings.resolution = resolutionOptions[index].value }
        case Self.frameRate: if frameRateOptions.indices.contains(index) { chooseFrameRate(frameRateOptions[index].value) }
        case Self.codec: if codecOptions.indices.contains(index) { setCodec(codecOptions[index].value) }
        case Self.framePacing: if framePacingOptions.indices.contains(index) { settings.framePacing = framePacingOptions[index].value }
        case Self.statsPosition: if StatsPosition.allCases.indices.contains(index) { settings.set(.statsPosition, .text(StatsPosition.allCases[index].rawValue)) }
        case Self.rumbleFeel where settings.rumble.enabled, GeranosPrefs.feelRow where settings.rumble.enabled:
            if RumblePreset.allCases.indices.contains(index) { settings.rumble.applyPreset(RumblePreset.allCases[index]) }
        case Self.rumbleDevice where settings.rumble.enabled: if DeviceUse.allCases.indices.contains(index) { settings.rumble.device = DeviceUse.allCases[index] }
        // "Not set"; "Record buttons" is the screen's (it opens the recording)
        case Self.menuButtons: if index == 0 { settings.streamMenuButtons = [] }
        default:
            guard let spec = SettingsCatalog.spec(id), let key = spec.key else { break }
            let options = choices(spec)
            if options.indices.contains(index) { settings.set(key, .text(options[index].value)) }
        }
        settled(after: before)
    }

    /// A slider's value set on its track by touch.
    mutating func slide(_ id: String, to value: Int) {
        switch id {
        case Self.bitrate: setBitrate(value)
        case Self.rumbleStrength, GeranosPrefs.strengthRow: settings.rumble.deviceStrength = value
        case Self.rumbleIntensity: settings.rumble.controllerIntensity = value / 5 * 5
        default:
            guard let spec = SettingsCatalog.spec(id), let key = spec.key,
                  case let .slider(_, step, _, _) = spec.kind else { return }
            setSlider(key, value, step: step)
        }
    }

    /// [edit] with what follows a change made on a row.
    mutating func change(_ edit: (inout StreamSettings) -> Void) {
        let before = settings
        edit(&settings)
        settled(after: before)
    }

    /// What follows a change, as Android's store writes it: PyroWave's bitrate follows the resolution, frame rate and HDR,
    /// the choices are normalized again when "Unlock all FPS" changes, a native resolution follows Camera cutout, and a new
    /// upscaler mode brings back its own Sharpness.
    private mutating func settled(after before: StreamSettings) {
        if settings.text(.displayCutout) != before.text(.displayCutout) { followCutout(from: before) }
        settings.keepSharpness(leaving: UpscalerMode(value: before.text(.upscalerMode)))
        if settings.codec == .pyroWave, settings.codec == before.codec,
           settings.resolution != before.resolution || settings.fps != before.fps || settings.hdr != before.hdr
            || settings.text(.pyroWaveChroma) != before.text(.pyroWaveChroma) {
            settings.followPyroWave(displayResolution: device.defaultResolution(settings))
        }
        if settings.bool(.unlockFps) != before.bool(.unlockFps) { settings = Self.normalized(settings, device: device) }
    }

    /// The codec, with each codec's own bitrate (``StreamSettings/changeCodec(to:displayResolution:ownsBitrate:)``).
    mutating func setCodec(_ codec: VideoCodec) {
        settings.changeCodec(to: codec, displayResolution: device.defaultResolution(settings), ownsBitrate: ownsBitrate)
    }

    /// The bitrate from the slider, snapped to whole Mbps within the range. Once moved it stays: it no longer follows
    /// the resolution and the frame rate.
    mutating func setBitrate(_ kbps: Int) {
        let range = StreamSettings.bitrateRange, step = StreamSettings.bitrateStep
        let snapped = range.lowerBound + Int((Double(kbps - range.lowerBound) / Double(step)).rounded()) * step
        settings.bitrateKbps = min(max(snapped, range.lowerBound), range.upperBound)
    }

    /// A catalog slider's value snapped to its grid (from its minimum) within its range.
    private mutating func setSlider(_ key: SettingKey, _ value: Int, step: Int) {
        guard let range = key.range else { return }
        let snapped = range.lowerBound + Int((Double(value - range.lowerBound) / Double(step)).rounded()) * step
        settings.set(key, .int(min(max(snapped, range.lowerBound), range.upperBound)))
    }

    /// Text typed into a TEXT row's dialog (`StreamSettingsStore.writeText`): the custom resolution `<width>x<height>`, the
    /// custom refresh rate (above 0, up to 1000) or the bitrate in Mbps (above 0, up to 9999, which also sets the bitrate).
    /// Returns the error to show, or nil once the value is stored.
    mutating func setText(_ id: String, _ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespaces).lowercased()
        switch id {
        case SettingKey.customResolution.rawValue:
            let parts = value.split(separator: "x", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 2, let w = parts[0], let h = parts[1], (1...32768).contains(w), (1...32768).contains(h) else {
                return L("settings_error_resolution_format")
            }
            // An odd side is stored as the even one the stream uses (``StreamResolution/even``)
            settings.set(.customResolution, .text(StreamResolution(width: w, height: h).even.text))
        case SettingKey.customRefreshRate.rawValue:
            // A decimal comma as typed on a number pad in Czech, German, French and others (59,94) is the decimal point (Android
            // StreamSettingsStore.writeText)
            guard let fps = Double(value.replacingOccurrences(of: ",", with: ".")), fps.isFinite, fps > 0, fps <= 1000 else {
                return L("settings_error_fps_range")
            }
            var text = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), fps)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            settings.set(.customRefreshRate, .text(text))
            // The chosen custom rate follows its new value
            if settings.customFrameRateChosen { settings.fps = min(max(Int(fps.rounded()), 1), 1000) }
        case SettingKey.customBitrate.rawValue:
            guard let mbps = Double(value.replacingOccurrences(of: ",", with: ".")), mbps.isFinite, mbps > 0, mbps <= 9999 else {
                return L("settings_error_bitrate_range")
            }
            settings.bitrateKbps = Int((mbps * 1000).rounded())
            // Show the effective range-clamped value (StreamSettingsStore.kt:113-116 writes the manual bitrate).
            var text = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(settings.bitrateKbps!) / 1000)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            settings.set(.customBitrate, .text(text))
        default:
            guard let key = SettingKey(rawValue: id) else { return nil }
            settings.set(key, .text(input.trimmingCharacters(in: .whitespaces)))
        }
        return nil
    }

    private static func next<T: Equatable>(_ value: T, in list: [T], _ direction: Int) -> T {
        guard !list.isEmpty else { return value }
        guard let index = list.firstIndex(of: value) else { return direction >= 0 ? list[0] : list[list.count - 1] }
        return list[((index + direction) % list.count + list.count) % list.count]
    }

    /// How many steps one repeat of a held direction moves a slider (`sliderAcceleration` of DELOS for Android): one
    /// at first, more the longer it is held, at most a fortieth of the range, so the bitrate's 999 steps cross in about
    /// a second while a short slider never jumps.
    static func sliderAcceleration(steps: Int, repeatCount: Int) -> Int {
        let wanted = switch repeatCount {
        case ..<8: 1
        case ..<20: 5
        case ..<35: 10
        default: 50
        }
        return min(wanted, max(1, steps / 40))
    }
}

/// Settings → Devices → Startup (`ui_default_pc`, `ui_skip_start`): the default PC among the paired ones (None first,
/// then by name) and connecting to it straight away when DELOS starts. Without paired PCs the default cannot be chosen;
/// without a default PC there is nothing to skip to.
struct StartupSetting: Equatable {
    var startup: Startup
    /// The paired PCs: id and name.
    var pcs: [(id: String, name: String)]

    static let defaultPCID = "ui_default_pc"
    static let skipStartID = "ui_skip_start"

    static func == (a: StartupSetting, b: StartupSetting) -> Bool {
        a.startup == b.startup && a.pcs.map(\.id) == b.pcs.map(\.id) && a.pcs.map(\.name) == b.pcs.map(\.name)
    }

    /// None, then the paired PCs alphabetically.
    var choices: [(id: String?, name: String)] {
        [(nil, L("settings_native_default_pc_none"))]
            + pcs.sorted { $0.name.lowercased() < $1.name.lowercased() }.map { (Optional($0.id), $0.name) }
    }

    func rows(_ tab: SettingsTab) -> [SettingRow] {
        guard tab == .devices else { return [] }
        let section = L("settings_native_section_startup")
        let choices = choices
        let index = choices.firstIndex { $0.id == startup.defaultPC } ?? 0
        let label = choices[index].name
        return [
            SettingRow(
                id: Self.defaultPCID, tab: .devices, section: section, icon: Symbols.star, label: L("settings_native_default_pc_title"),
                value: .choice(label: label, options: choices.map(\.name), selected: index),
                help: AppearanceForm.details(
                    value: label,
                    explanation: L(choices[index].id == nil ? "settings_native_help_default_pc_none" : "settings_native_help_default_pc_set"),
                    about: L("settings_native_default_pc_description")),
                enabled: choices.count > 1),
            SettingRow(
                id: Self.skipStartID, tab: .devices, section: section, icon: Symbols.fastForward, label: L("settings_native_skip_start_title"),
                value: .toggle(startup.skipStart), help: L("settings_native_skip_start_description"), enabled: startup.defaultPC != nil),
        ]
    }

    /// The default PC after a step of [direction] (wrapping around); a new default keeps skipping only while it is a PC.
    func steppedDefault(by direction: Int) -> String? {
        let choices = choices
        let index = choices.firstIndex { $0.id == startup.defaultPC } ?? 0
        return choices[((index + direction) % choices.count + choices.count) % choices.count].id
    }
}

/// Android's Devices tab rows for the paired PCs (`devices_manage`, `devices_pair`): the Devices screen and pairing a new PC.
enum DevicesSetting {
    static let manageID = "devices_manage"
    static let pairID = "devices_pair"
    /// Adds a console: the screens the start screen's own circle opens.
    static let addConsoleID = "console_add"

    static func rows(_ tab: SettingsTab) -> [SettingRow] {
        guard tab == .devices else { return [] }
        let section = L("settings_native_section_paired_devices")
        return [
            SettingRow(
                id: manageID, tab: .devices, section: section, icon: Symbols.devices, label: L("settings_native_manage_devices_title"),
                value: .action(label: nil), help: L("settings_native_manage_devices_description")),
            SettingRow(
                id: pairID, tab: .devices, section: section, icon: Symbols.addLink, label: L("settings_native_pair_title"),
                value: .action(label: nil), help: L("settings_native_pair_description")),
        ]
    }
}

/// About → Delos rows: version, the device's details (``DeviceDetailsScreen``) and replaying the welcome film without
/// changing profiles or paired PCs, then About → Diagnostics: Keep diagnostic logs (device-wide, docs/DIAGNOSTICS.md).
/// Android's update rows exist on the Mac only (``UpdateSetting``, MacUpdates.swift): an App Store app does not update itself (App
/// Review guideline 2.5.2), and DELOS for Mac comes as a disk image from GitHub.
enum AboutSetting {
    static let versionID = "about_version"
    static let deviceID = "about_device"
    static let welcomeID = "about_welcome"
    /// Opens ``privacyPage``: App Review wants the privacy policy within reach inside the app (guideline 5.1.1).
    static let privacyID = "about_privacy"
    static let privacyPage = URL(string: "https://delos-stream.com/privacy.html")!
    static let diagLogsID = "about_diag_logs"
    /// Debug builds only: every first-use hint again without replaying the tutorial (NativeSettings.kt `about_hints_reset_debug`).
    static let hintsResetID = "about_hints_reset_debug"

    #if DEBUG
    static let debugBuild = true
    #else
    static let debugBuild = false
    #endif

    static var firstID: String { versionID }

    /// The app's version as the App Store shows it (`CFBundleShortVersionString`).
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    static func rows(
        _ tab: SettingsTab, version: String = version, diagnosticLogs: Bool = DiagLog.isEnabled, debug: Bool = debugBuild,
        hintsReset: Bool = false
    ) -> [SettingRow] {
        guard tab == .about else { return [] }
        // A product name: Android does not translate the section either
        let section = "Delos"
        // Android's description of the row names its own platform: the panel shows the product and its version
        return [
            SettingRow(
                id: versionID, tab: .about, section: section, icon: Symbols.version, label: L("settings_native_version_title"),
                value: .info(version), help: "DELOS \(version)"),
            // What DELOS found on this device (owner, 2026-12-14; NativeSettings.kt:475-479): the device page on A. No value on the
            // row: a device's full name does not fit beside the title (Android 71d3fd38d, the Odin's was cut); the page shows it whole
            SettingRow(
                id: deviceID, tab: .about, section: section, icon: Symbols.deviceModel, label: L("device_details_title"),
                value: .action(label: nil), help: L("device_details_description")),
            SettingRow(
                id: welcomeID, tab: .about, section: section, icon: Symbols.replay, label: L("settings_native_welcome_title"),
                value: .action(label: nil), help: L("settings_native_welcome_description")),
            SettingRow(
                id: privacyID, tab: .about, section: section, icon: Symbols.privacyPolicy, label: L("settings_native_privacy_title"),
                value: .action(label: nil), help: L("settings_native_privacy_description")),
            SettingRow(
                id: diagLogsID, tab: .about, section: L("settings_native_section_diagnostics"), icon: Symbols.diagnosticLogs,
                label: L("settings_native_diag_logs_title"), value: .toggle(diagnosticLogs),
                help: L("settings_native_diag_logs_description") + "\n\n" + L("help_about_diag_logs")),
        ] + (debug ? [
            SettingRow(
                id: hintsResetID, tab: .about, section: L("settings_native_section_diagnostics"), icon: Symbols.debug,
                label: "Show first-use hints again", value: .action(label: hintsReset ? "Done" : "Reset"),
                help: "Debug builds only: every first-use hint shows again the next time its screen opens."),
        ] : [])
    }
}

/// Display → Run the device benchmark again (`gpu_benchmark_run`, owner 2026-12-14; NativeSettings.kt:469-472), under DELOS Pearl
/// and DELOS Tide where they run (Apple TV offers them, unlike Android's TV); app-wide, so an app's settings do not list it.
enum DeviceBenchmarkSetting {
    static let id = "gpu_benchmark_run"

    static func rows(_ tab: SettingsTab, offered: Bool) -> [SettingRow] {
        guard tab == .display, offered else { return [] }
        return [SettingRow(
            id: id, tab: .display, section: L("category_video_settings"), icon: Symbols.speed, label: L("settings_device_benchmark_title"),
            value: .action(label: nil), help: L("settings_device_benchmark_description"))]
    }
}

/// About → Diagnostics → Debug info (`pref_debug_info`), which opens ``DebugInfoScreen``; only a debug build has it (owner, 2026-12-30).
enum DebugInfoSetting {
    static let id = "pref_debug_info"

    static func rows(_ tab: SettingsTab) -> [SettingRow] {
        guard tab == .about, AboutSetting.debugBuild else { return [] }
        return [SettingRow(
            id: id, tab: .about, section: L("title_settings_misc"), icon: Symbols.debug, label: L("title_debug_info"),
            value: .action(label: nil), help: L("help_pref_debug_info"))]
    }
}

/// Android's About → MISC language row; the OS owns the app language, never a profile preference.
enum AppLanguageSetting {
    static let id = "list_languages"

    static var supportsAppSettings: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    static func rows(
        _ tab: SettingsTab, supported: Bool = supportsAppSettings,
        preferredLocalization: String = Bundle.module.preferredLocalizations.first
            ?? Bundle.module.developmentLocalization ?? "en",
        displayLocale: Locale = .current
    ) -> [SettingRow] {
        guard supported, tab == .about else { return [] }
        // The catalog's preferred localization is the actual app language; Locale.current can describe
        // the user's regional formats instead. Preserve regional/script distinctions such as pt-BR/zh-Hans.
        let language = displayLocale.localizedString(forIdentifier: preferredLocalization)
            ?? displayLocale.localizedString(forLanguageCode: preferredLocalization) ?? preferredLocalization
        return [SettingRow(
            id: id, tab: .about, section: L("title_settings_misc"), icon: Symbols.language,
            label: L("title_language_list"), value: .appSettings(language: language),
            help: L("help_list_languages"))]
    }
}

#if os(macOS)
/// `AppLanguage.kt:31–53` and `arrays.xml:145–170`: system default followed by the supported language autonyms.
struct MacAppLanguageSetting {
    private static let key = "AppleLanguages"
    private static let languages = [
        ("en", "English"), ("cs", "Čeština"), ("es", "Español"), ("pt-BR", "Português do Brasil"),
        ("fr", "Français"), ("de", "Deutsch"), ("ja", "日本語"), ("ko", "한국어"),
        ("zh-Hans", "中文(简体)"), ("uk", "Українська"),
    ]

    private let defaults: UserDefaults
    private let domain: String

    init(defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "") {
        self.defaults = defaults
        self.domain = domain
    }

    var selected: Int {
        // Reading the merged defaults would mistake macOS's global AppleLanguages for an app override.
        let tags = defaults.persistentDomain(forName: domain)?[Self.key] as? [String]
        guard let tag = tags?.first?.replacingOccurrences(of: "_", with: "-") else { return 0 }
        let canonical = tag.caseInsensitiveCompare("zh-CN") == .orderedSame ? "zh-Hans" : tag
        return Self.languages.firstIndex { $0.0.caseInsensitiveCompare(canonical) == .orderedSame }.map { $0 + 1 } ?? 0
    }

    @discardableResult
    func choose(_ index: Int) -> Bool {
        guard (0...Self.languages.count).contains(index), index != selected else { return false }
        if index == 0 { defaults.removeObject(forKey: Self.key) }
        else { defaults.set([Self.languages[index - 1].0], forKey: Self.key) }
        return true
    }

    static func rows(_ tab: SettingsTab, selected: Int) -> [SettingRow] {
        guard tab == .about else { return [] }
        let options = [L("settings_mac_language_system")] + languages.map(\.1)
        return [SettingRow(
            id: AppLanguageSetting.id, tab: .about, section: L("title_settings_misc"), icon: Symbols.language,
            label: L("title_language_list"), value: .choice(label: options[selected], options: options, selected: selected),
            help: L("help_list_languages"))]
    }
}
#endif
