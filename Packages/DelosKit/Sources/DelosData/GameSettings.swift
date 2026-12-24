import DelosInput
import DelosMedia
import Foundation

/// The settings one app overrides in a profile (`GameSettingsStore` of DELOS for Android, docs/PER_APP_SETTINGS.md): every
/// stored setting of Settings' Stream, Display, Audio and Controls tabs but the app-wide ones (``Key``). A setting that is
/// not set follows the profile; one that is set is custom for the app, even when it equals the profile's value. The
/// profile's own settings are never written. Each codec also keeps the app's own bitrate (the codec bitrate slots), which
/// never reach a stream.
public struct GameSettingsOverride: Codable, Equatable, Sendable {
    /// What the app asks for as its resolution: the display's own, or a fixed one.
    public enum Resolution: Codable, Equatable, Sendable {
        case automatic
        case fixed(StreamResolution)
    }

    /// A per-game setting by Android's key (`GameSettingsStore.KEYS`, GameSettingsStore.kt:117-150): the rows of Settings'
    /// Stream, Display, Audio and Controls tabs in their sections and order, less the app-wide rows (`APP_WIDE`, ported as
    /// `GameSettingsModel.appWide`).
    ///
    /// Android keys DELOS for Apple has no setting for, so they are not here:
    /// `pref_low_latency_frame_balance`, `checkbox_ultra_low_latency`, `checkbox_auto_orientation`,
    /// `checkbox_auto_invert_video_resolution`, `checkbox_enable_audiofx`, `checkbox_usb_driver`,
    /// `checkbox_usb_bind_all`, `checkbox_dualsense_usb`, `checkbox_enable_joyconfix`, `checkbox_trackpad_drag_drop_vibration`,
    /// `seekbar_trackpad_drag_drop_threshold`, `checkbox_force_qwerty` and `checkbox_ignore_synth_events`. Rumble feel is one
    /// key here (`list_rumble_feel`, the preset's name), where Android stores the preset's keys (`RUMBLE_FEEL_KEYS`):
    /// ``RumbleConfiguration`` keeps the preset as one value.
    public struct Key: RawRepresentable, Hashable, CaseIterable, Sendable {
        public let rawValue: String

        /// Nil for a key that is not a per-game setting.
        public init?(rawValue: String) {
            guard Self.names.contains(rawValue) else { return nil }
            self.rawValue = rawValue
        }

        public init?(_ setting: SettingKey) { self.init(rawValue: setting.rawValue) }

        private init(_ rawValue: String) { self.rawValue = rawValue }

        // The keys with a field of their own in the override
        public static let resolution = Key("list_resolution")
        public static let frameRate = Key("list_fps")
        public static let bitrate = Key("seekbar_bitrate_kbps")
        public static let codec = Key("video_format")
        public static let framePacing = Key("frame_pacing")
        public static let hdr = Key("checkbox_enable_hdr")
        public static let hostAudio = Key("checkbox_host_audio")
        // Kept in ``GameSettingsOverride/values`` like the catalog's keys, with a field of their own in ``StreamSettings``
        public static let perfOverlay = Key("checkbox_enable_perf_overlay")
        public static let perfOverlayLite = Key("checkbox_enable_perf_overlay_lite")
        public static let rumbleEnabled = Key("checkbox_enable_rumble")
        public static let rumbleFeel = Key("list_rumble_feel")
        public static let rumbleFallback = Key("checkbox_vibrate_fallback")
        public static let rumbleDevice = Key("checkbox_enable_device_rumble")
        public static let rumbleStrength = Key("seekbar_vibrate_fallback_strength")

        /// `STREAM_KEYS`: Video (the aspect ratio first, then the codec's PyroWave colour detail and HDR under the codec,
        /// SettingsLayout.kt:14-23), Timing, Network.
        public static let stream: [Key] = [
            Key(SettingKey.aspectRatio.rawValue), .resolution, .frameRate, .bitrate, .codec, Key(SettingKey.pyroWaveChroma.rawValue),
            .hdr, Key("edit_diy_w_h"),
            Key("custom_refresh_rate"), Key("edit_diy_bitrate"),
            Key("seekbar_metered_bitrate_kbps"), Key("checkbox_unlock_fps"),
            .framePacing, Key("checkbox_async_decode"),
            Key("checkbox_prevent_packet_loss"),
        ]

        /// `DISPLAY_KEYS`: Picture, Enhancement, Refresh, Displays, Statistics.
        public static let display: [Key] = [
            Key("list_video_scale_mode"), Key(SettingKey.displayCutout.rawValue), Key("seekbar_resolution_scale_factor"), Key("checkbox_enable_view_top_center"),
            Key("checkbox_full_range"),
            Key("checkbox_sgsr"), Key("list_sgsr_quality"), Key("list_pearl_net"), Key("seekbar_sgsr_sharpness"), Key("list_sgsr_supersampling_level"),
            Key("list_frame_generation"), Key(SettingKey.ignoreGpuFit.rawValue),
            Key("list_vrr"), Key("checkbox_reduce_refresh_rate"), Key("checkbox_enforce_display_mode"),
            Key("checkbox_use_virtual_display"), Key("checkbox_enable_pip"),
            .perfOverlay, .perfOverlayLite, Key(SettingKey.statsSize.rawValue), Key("ui_stats_position"),
        ]

        /// `AUDIO_KEYS`: Stream audio.
        public static let audio: [Key] = [Key("list_audio_config"), Key("checkbox_sound_on_device"), .hostAudio]

        /// `CONTROLS_KEYS`: DELOS Geranos, Controllers, Rumble, Motion, Mouse and touch, On-screen controls, Physical keyboard, On-screen
        /// keyboard, Send keys, Clipboard.
        public static let controls: [Key] = [
            Key("checkbox_geranos"), Key("list_geranos_layout"), Key("list_geranos_pins"), Key("list_geranos_main"), Key("list_geranos_camera"),
            Key("seekbar_geranos_sensitivity"), Key("checkbox_geranos_invert"), Key("seekbar_geranos_dead_zone"), Key("seekbar_geranos_size"),
            Key("seekbar_geranos_opacity"), Key("checkbox_geranos_toggle"), Key("checkbox_geranos_haptics"),
            Key("checkbox_multi_controller"), Key("seekbar_deadzone"), Key("checkbox_flip_face_buttons"),
            Key("checkbox_gamepad_enable_battery_report"),
            .rumbleEnabled, .rumbleFeel, Key("controller_rumble_intensity"), .rumbleFallback, .rumbleDevice, .rumbleStrength,
            Key("checkbox_gamepad_motion_sensors"), Key("checkbox_gamepad_motion_other_pads"), Key("checkbox_gamepad_motion_fallback"),
            Key("checkbox_force_device_motion"), Key("seekbar_gyro_smoothing"),
            Key("checkbox_mouse_emulation"), Key("analog_scrolling"), Key("mouse_mode_list"), Key("checkbox_absolute_mouse_mode"),
            Key("seekbar_trackpad_sensitivity_x"), Key("seekbar_trackpad_sensitivity_y"), Key("checkbox_trackpad_swap_axis"),
            Key("checkbox_enable_touch_sensitivity"), Key("checkbox_enable_global_touch_sensitivity"),
            Key("checkbox_enable_touch_sensitivity_rotation_auto"), Key("seekbar_touch_sensitivity_opacity_x"),
            Key("seekbar_touch_sensitivity_opacity_y"), Key("seekbar_touchpad_sensitivity_opacity"),
            Key("seekbar_touchpad_sensitivity_y_opacity"), Key("checkbox_remember_zoom_pan"), Key("checkbox_gamepad_touchpad_as_mouse"),
            Key("checkbox_mouse_local_cursor"), Key("checkbox_mouse_nav_buttons"), Key("checkbox_multi_touch_gestures"),
            Key("checkbox_show_onscreen_controls"), Key("seekbar_osc_opacity"), Key("checkbox_hide_osc_when_has_gamepad"),
            Key("checkbox_vibrate_osc"), Key("checkbox_only_show_L3R3"), Key("checkbox_show_guide_button"),
            Key("checkbox_enable_analog_stick_new"), Key("seekbar_osc_free_analog_stick_opacity"),
            Key("checkbox_right_alt_as_meta"), Key("checkbox_enable_commit_text"),
            Key("onscreen_keyboard_autofit"), Key("seekbar_onscreen_keyboard_height"), Key("seekbar_onscreen_keyboard_width"),
            Key("list_onscreen_keyboard_align_mode"), Key("seekbar_keyboard_axi_opacity"), Key("checkbox_vibrate_keyboard"),
            Key("checkbox_enable_sticky_modifier_key_virtual_keyboard"),
            Key("checkbox_enable_clear_default_special_button"),
            Key("checkbox_smart_clipboard_sync"), Key("checkbox_smart_clipboard_sync_toast"), Key("checkbox_hide_clipboard_content"),
        ]

        /// Every per-game row (`ROW_KEYS`), Stream, Display, Audio and Controls in turn.
        public static let allCases: [Key] = stream + display + audio + controls

        /// The Sharpness row: it keeps each upscaler mode's own value as well (``UpscalerMode/parkedSharpnessKey``).
        public static let sharpness = Key(SettingKey.upscalerSharpness.rawValue)
        private static let parkedSharpness = UpscalerMode.allCases.map { Key($0.parkedSharpnessKey.rawValue) }

        /// Every stored per-game key (`KEYS`): the rows' keys with the ones behind them (``storedKeys``), in the rows' order.
        public static let stored: [Key] = allCases.flatMap(\.storedKeys)

        private static let names = Set(stored.map(\.rawValue))

        /// The stored keys behind this row (`GameSettingsStore.storedKeys`): Sharpness keeps each upscaler mode's own value too
        /// (owner, 2026-12-14), so they are the app's own or the profile's together.
        public var storedKeys: [Key] { self == .sharpness ? [self] + Self.parkedSharpness : [self] }

        /// The row this stored key belongs to (`GameSettingsStore.rowOf`).
        public var row: Key { Self.parkedSharpness.contains(self) ? .sharpness : self }

        /// The catalog setting behind the key, nil for the ones with a field of their own.
        public var setting: SettingKey? { SettingKey(rawValue: rawValue) }

        /// The value of this key in [settings] as ``GameSettingsOverride/values`` keeps it; nil for a key with a field of its
        /// own in the override (resolution, frame rate, bitrate, codec, frame pacing, HDR, host audio) and for a Custom
        /// rumble feel (the Debug laboratory's edit, which is no preset).
        public func stored(in settings: StreamSettings) -> StoredSetting? {
            // A mode's parked Sharpness is there only once the mode was left; a parked 0 is a value of its own
            if Self.parkedSharpness.contains(self) { return setting.flatMap { settings.isSet($0) ? settings.value($0) : nil } }
            if let setting { return settings.value(setting) }
            let rumble = settings.rumble
            switch self {
            case .perfOverlay: return .bool(settings.statisticsOverlay.isShown)
            case .perfOverlayLite: return .bool(settings.statisticsOverlay == .compact)
            case .rumbleEnabled: return .bool(rumble.enabled)
            case .rumbleFeel: return rumble.activePreset.map { .text($0.rawValue) }
            case .rumbleFallback: return .bool(rumble.deviceFallback)
            case .rumbleDevice: return .bool(rumble.deviceEnabled)
            case .rumbleStrength: return .int(rumble.deviceStrength)
            default: return nil
            }
        }

        /// Sets [value] (as ``stored(in:)`` reads it) in [settings]; a value the key does not take changes nothing. The
        /// compact overlay applies only while the overlay is shown (``StatisticsOverlay`` has no compact choice while off);
        /// a rumble feel is applied as its preset (`RumblePreferences.applyPreset`).
        public func apply(_ value: StoredSetting, to settings: inout StreamSettings) {
            if let setting {
                settings.set(setting, value)
                return
            }
            switch self {
            case .perfOverlay:
                guard let on = value.bool else { return }
                if !on { settings.statisticsOverlay = .off } else if !settings.statisticsOverlay.isShown { settings.statisticsOverlay = .full }
            case .perfOverlayLite:
                guard let compact = value.bool, settings.statisticsOverlay.isShown else { return }
                settings.statisticsOverlay = compact ? .compact : .full
            case .rumbleEnabled: if let on = value.bool { settings.rumble.enabled = on }
            case .rumbleFeel: if let preset = value.text.flatMap(RumblePreset.init(rawValue:)) { settings.rumble.applyPreset(preset) }
            case .rumbleFallback: if let on = value.bool { settings.rumble.deviceFallback = on }
            case .rumbleDevice: if let on = value.bool { settings.rumble.deviceEnabled = on }
            case .rumbleStrength: if let strength = value.int { settings.rumble.deviceStrength = strength }
            default: break
            }
        }

        /// [value] as ``GameSettingsOverride/values`` keeps it (a slider clamped, an earlier build's value migrated); nil when
        /// the key does not take it or has a field of its own.
        func normalized(_ value: StoredSetting) -> StoredSetting? {
            var settings = StreamSettings()
            if let setting {
                settings.set(setting, value)
                // The controller rumble intensity lives in the rumble settings
                if setting == .controllerRumbleIntensity { return value.int == nil ? nil : settings.value(setting) }
                return settings.values[setting.rawValue]
            }
            switch self {
            case .perfOverlay, .perfOverlayLite, .rumbleEnabled, .rumbleFallback, .rumbleDevice: return value.bool.map(StoredSetting.bool)
            case .rumbleFeel: return value.text.flatMap(RumblePreset.init(rawValue:)).map { .text($0.rawValue) }
            case .rumbleStrength:
                guard value.int != nil else { return nil }
                apply(value, to: &settings)
                return stored(in: settings)
            default: return nil
            }
        }
    }

    public var resolution: Resolution?
    public var fps: Int?
    /// With ``fps``: the app's frame rate is the custom refresh rate (``StreamSettings/customFrameRateChosen``).
    public var customFrameRateChosen: Bool?
    public var bitrateKbps: Int?
    public var codec: VideoCodec?
    public var hdr: Bool?
    public var framePacing: FramePacing?
    public var playAudioOnHost: Bool?
    /// The app's own values of the keys without a field of their own here (``Key/stored(in:)``), by Android's key.
    public var values: [String: StoredSetting] = [:]
    /// The app's bitrate for each codec (`ui_game_<PC>_<app>_ui_codec_bitrate_<codec>`).
    public var codecBitrates: [String: Int] = [:]

    public init() {}

    /// The keys this app overrides.
    public var keys: Set<Key> {
        var keys: Set<Key> = []
        if resolution != nil { keys.insert(.resolution) }
        if fps != nil { keys.insert(.frameRate) }
        if bitrateKbps != nil { keys.insert(.bitrate) }
        if codec != nil { keys.insert(.codec) }
        if hdr != nil { keys.insert(.hdr) }
        if framePacing != nil { keys.insert(.framePacing) }
        if playAudioOnHost != nil { keys.insert(.hostAudio) }
        for name in values.keys { if let key = Key(rawValue: name) { keys.insert(key.row) } }
        return keys
    }

    /// Nothing is custom and no codec keeps a bitrate.
    public var isEmpty: Bool { keys.isEmpty && codecBitrates.isEmpty }

    /// How many settings are custom for this app.
    public var count: Int { keys.count }

    /// [profile] with this app's settings laid over it: what a stream of the app uses. The codec bitrates are the app's
    /// own, so a codec change on the App settings screen keeps them.
    public func merged(onto profile: StreamSettings) -> StreamSettings {
        var settings = profile
        switch resolution {
        case .automatic?: settings.resolution = nil
        case .fixed(let value)?: settings.resolution = value
        case nil: break
        }
        if let fps {
            settings.fps = fps
            settings.customFrameRateChosen = customFrameRateChosen ?? false
        }
        if let bitrateKbps { settings.bitrateKbps = bitrateKbps }
        if let codec { settings.codec = codec }
        if let hdr { settings.hdr = hdr }
        if let framePacing { settings.framePacing = framePacing }
        if let playAudioOnHost { settings.playAudioOnHost = playAudioOnHost }
        // In the order of the keys: the overlay is shown before it is made compact
        for key in Key.stored { if let value = values[key.rawValue] { key.apply(value, to: &settings) } }
        settings.codecBitrates = codecBitrates
        return settings
    }

    /// Makes every setting of [after] that differs from [before] custom for this app: what one edit of the app's rows
    /// changed (an unchanged one is not an override). A bitrate that went back to following leaves the profile's.
    public mutating func record(from before: StreamSettings, to after: StreamSettings) {
        if after.resolution != before.resolution { resolution = after.resolution.map(Resolution.fixed) ?? .automatic }
        if after.fps != before.fps || after.customFrameRateChosen != before.customFrameRateChosen {
            fps = after.fps
            customFrameRateChosen = after.customFrameRateChosen
        }
        if after.bitrateKbps != before.bitrateKbps { bitrateKbps = after.bitrateKbps }
        if after.codec != before.codec { codec = after.codec }
        if after.hdr != before.hdr { hdr = after.hdr }
        if after.framePacing != before.framePacing { framePacing = after.framePacing }
        if after.playAudioOnHost != before.playAudioOnHost { playAudioOnHost = after.playAudioOnHost }
        for key in Key.stored {
            guard let value = key.stored(in: after), value != key.stored(in: before) else { continue }
            // Turning the overlay off leaves the compact choice alone (`toggleHUD` writes only `checkbox_enable_perf_overlay`)
            if key == .perfOverlayLite, !after.statisticsOverlay.isShown { continue }
            values[key.rawValue] = value
        }
        codecBitrates = after.codecBitrates
    }

    /// Whether the app has its own value for [key] (`isCustom`).
    public func isCustom(_ key: Key) -> Bool { keys.contains(key) }

    /// Stores [value] as the app's own value of [key] (one without a field of its own, ``Key/stored(in:)``); a value the
    /// key does not take is ignored.
    public mutating func set(_ key: Key, _ value: StoredSetting) {
        if let normalized = key.normalized(value) { values[key.rawValue] = normalized }
    }

    /// The setting follows the profile again; the bitrate also forgets every codec's bitrate.
    public mutating func reset(_ key: Key) {
        switch key {
        case .resolution: resolution = nil
        case .frameRate:
            fps = nil
            customFrameRateChosen = nil
        case .bitrate:
            bitrateKbps = nil
            codecBitrates = [:]
        case .codec: codec = nil
        case .hdr: hdr = nil
        case .framePacing: framePacing = nil
        case .hostAudio: playAudioOnHost = nil
        default: for stored in key.storedKeys { values[stored.rawValue] = nil }
        }
    }

    /// The Undo of a reset (`restoreMissing`): puts back what [backup] had and this no longer has, and keeps anything
    /// set since.
    public mutating func restoreMissing(from backup: GameSettingsOverride) {
        if resolution == nil { resolution = backup.resolution }
        if fps == nil {
            fps = backup.fps
            customFrameRateChosen = backup.customFrameRateChosen
        }
        if bitrateKbps == nil { bitrateKbps = backup.bitrateKbps }
        if codec == nil { codec = backup.codec }
        if hdr == nil { hdr = backup.hdr }
        if framePacing == nil { framePacing = backup.framePacing }
        if playAudioOnHost == nil { playAudioOnHost = backup.playAudioOnHost }
        values.merge(backup.values) { current, _ in current }
        codecBitrates.merge(backup.codecBitrates) { current, _ in current }
    }

    /// Reads leniently: a value written by another version that this one cannot read follows the profile.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        let stored: Resolution? = value(.resolution)
        // An odd size of an earlier version is made even, as the profile's is (``StreamResolution/even``)
        if case .fixed(let size)? = stored { resolution = size.isValid ? .fixed(size.even) : nil } else { resolution = stored }
        // Numbers are clamped to their ranges like the profile's
        var clamped = StreamSettings()
        let storedFPS: Int? = value(.fps)
        let storedBitrate: Int? = value(.bitrateKbps)
        if let storedFPS { clamped.fps = storedFPS }
        if let storedBitrate { clamped.bitrateKbps = storedBitrate }
        fps = storedFPS == nil ? nil : clamped.fps
        customFrameRateChosen = storedFPS == nil ? nil : value(.customFrameRateChosen)
        bitrateKbps = storedBitrate == nil ? nil : clamped.bitrateKbps
        codec = value(.codec)
        hdr = value(.hdr)
        framePacing = value(.framePacing)
        playAudioOnHost = value(.playAudioOnHost)
        values = ((value(.values) as [String: StoredSetting]?) ?? [:]).reduce(into: [:]) { kept, entry in
            if let normalized = Key(rawValue: entry.key)?.normalized(entry.value) { kept[entry.key] = normalized }
        }
        codecBitrates = ((value(.codecBitrates) as [String: Int]?) ?? [:]).filter { VideoCodec(rawValue: $0.key) != nil }
            .mapValues { min(max($0, StreamSettings.bitrateRange.lowerBound), StreamSettings.bitrateRange.upperBound) }
    }
}

/// Stores the ``GameSettingsOverride`` of each app, per profile and per PC (`ui_game_<PC>_<app>_<key>` in the profile's
/// preferences on Android): sparse, so an app that overrides nothing has no entry. PC and app id are its identity;
/// titles do not matter.
public struct GameSettingsStore: Sendable {
    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    private static let prefix = "gamesettings."

    private func key(_ profile: String, _ hostID: String, _ appID: Int) -> String { "\(Self.prefix)\(profile).\(hostID).\(appID)" }

    /// What the app overrides in the profile; nothing when it has no entry.
    public func load(profile: String, hostID: String, appID: Int) -> GameSettingsOverride {
        guard let data = defaults.data(forKey: key(profile, hostID, appID)),
              let stored = try? JSONDecoder().decode(GameSettingsOverride.self, from: data) else { return GameSettingsOverride() }
        return stored
    }

    public func save(_ settings: GameSettingsOverride, profile: String, hostID: String, appID: Int) {
        let name = key(profile, hostID, appID)
        guard !settings.isEmpty, let data = try? JSONEncoder().encode(settings) else {
            defaults.removeObject(forKey: name)
            return
        }
        defaults.set(data, forKey: name)
    }

    /// What each app with settings of its own overrides in the profile, on every PC, in a fixed order; without their ids.
    public func all(profile: String) -> [GameSettingsOverride] {
        let start = "\(Self.prefix)\(profile)."
        return defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(start) }.sorted().compactMap { name in
            defaults.data(forKey: name).flatMap { try? JSONDecoder().decode(GameSettingsOverride.self, from: $0) }
        }
    }

    /// The apps of the PC the profile overrides something for (the library's "custom" pill); codec bitrates alone do not
    /// count (`countGames` looks at the real keys only).
    public func customApps(profile: String, hostID: String) -> Set<Int> {
        let start = "\(Self.prefix)\(profile).\(hostID)."
        return Set(defaults.dictionaryRepresentation().keys.compactMap { name in
            guard name.hasPrefix(start), let appID = Int(name.dropFirst(start.count)),
                  let data = defaults.data(forKey: name),
                  let stored = try? JSONDecoder().decode(GameSettingsOverride.self, from: data), stored.count > 0 else { return nil }
            return appID
        })
    }

    /// A new profile starts with a copy of the current one's overrides, like its other settings.
    public func copy(from source: String, to target: String) {
        let start = "\(Self.prefix)\(source)."
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(start) {
            if let data = defaults.data(forKey: name) { defaults.set(data, forKey: "\(Self.prefix)\(target).\(name.dropFirst(start.count))") }
        }
    }

    /// Forgets a removed profile's overrides.
    public func remove(profile: String) {
        removeAll { $0.first.map { String($0) } == profile }
    }

    /// Forgets the overrides of a PC that was removed, for every profile.
    public func remove(hostID: String) {
        removeAll { $0.count > 1 && String($0[1]) == hostID }
    }

    /// Removes the entries whose "profile.host.app" parts satisfy [matches].
    private func removeAll(where matches: ([Substring]) -> Bool) {
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(Self.prefix) {
            if matches(name.dropFirst(Self.prefix.count).split(separator: ".", omittingEmptySubsequences: false)) { defaults.removeObject(forKey: name) }
        }
    }
}

/// Where the stream menu keeps a change (`MenuSaveRule` of DELOS for Android, MenuAutoSave.kt:11-28; owner, 2026-11-29,
/// variant A): the stream menu tunes the running app, so every per-app key it changes is written as the app's override
/// and shows as custom in its settings; the profile (main Settings) stays as it was. A stream without its app (no PC or
/// app id) writes the profile only.
public enum MenuSaveRule {
    /// Writes each of [values] (by Android's key) where the rule says, in at most one write per store.
    public static func save(
        _ values: [String: StoredSetting], profile: String, hostID: String?, appID: Int?,
        streams: StreamSettingsStore = StreamSettingsStore(), games: GameSettingsStore = GameSettingsStore()
    ) {
        var game = hostID.flatMap { host in appID.map { games.load(profile: profile, hostID: host, appID: $0) } }
        var settings = streams.load(profile: profile)
        var own = false, rest = false
        // In the order of the keys: the overlay is shown before it is made compact
        for key in GameSettingsOverride.Key.stored {
            guard let value = values[key.rawValue] else { continue }
            if game != nil {
                game?.set(key, value)
                own = true
            } else {
                key.apply(value, to: &settings)
                rest = true
            }
        }
        if own, let game, let hostID, let appID { games.save(game, profile: profile, hostID: hostID, appID: appID) }
        if rest { streams.save(settings, profile: profile) }
    }

    /// What the Overlay tile keeps (`toggleHUD`): whether the overlay is shown and, while it is, whether it is compact; off
    /// leaves the compact choice alone.
    public static func values(_ overlay: StatisticsOverlay) -> [String: StoredSetting] {
        var values = [GameSettingsOverride.Key.perfOverlay.rawValue: StoredSetting.bool(overlay.isShown)]
        if overlay.isShown { values[GameSettingsOverride.Key.perfOverlayLite.rawValue] = .bool(overlay == .compact) }
        return values
    }
}
