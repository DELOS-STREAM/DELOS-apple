import DelosInput
import DelosMedia
import Foundation
import Observation

/// A console's settings: its own suite with the protocol's original keys, and the rows every platform shares, which are the profile's
/// (``ConsoleStorage``).
@MainActor @Observable
public final class PlayStationSettings {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let profileID: String?
    @ObservationIgnored private let streamStore: StreamSettingsStore
    private var revision = 0

    public init(defaults: UserDefaults = PlayStationSettings.defaults(ps5: true),
                profileID: String? = Profiles.stored().current?.id, streamStore: StreamSettingsStore = StreamSettingsStore()) {
        self.defaults = defaults
        self.profileID = profileID
        self.streamStore = streamStore
        // A mode's parked Sharpness has no default: it is there only once the mode was left; nor has a row whose value may be the profile's
        for key in SettingKey.allCases where !ConsoleStorage.profileKeys.contains(key.rawValue) && !Self.parkedSharpness.contains(key) {
            let value: Any = switch key.defaultValue {
            case .bool(let value): value
            case .int(let value): value
            case .text(let value): value
            }
            defaults.register(defaults: [key.rawValue: value])
        }
        defaults.register(defaults: [
            "list_resolution": "1920x1080", "list_fps": "60", "video_format": "forceh265",
            "seekbar_bitrate_kbps": 20000, "ps_auto_bitrate": true, "ps_visible_loss": true,
            "ps_audio_buffer": "low", "ps_gyro_aim": "off",
            "ps_gyro_aim_h": 100, "ps_gyro_aim_v": 180, "ps_touchscreen_touchpad": true,
            "frame_pacing": "latency", "checkbox_enable_rumble": true, "list_rumble_feel": "ORIGINAL",
            "list_device_vibration": DeviceUse.fallback.rawValue, "seekbar_vibrate_fallback_strength": 100, "ps_sound_on_device": true,
            "ps_metered_bitrate": Self.meteredBitrateDefaultKbps, "ps_metered_auto_bitrate": true, "ps_internet_handover": false
        ])
        if let old = defaults.string(forKey: "ps_gyro_aim_sensitivity") {
            let factor = old == "low" ? 0.5 : old == "high" ? 2.0 : 1.0
            defaults.set(min(max(Int(100 * factor), 25), 300), forKey: "ps_gyro_aim_h")
            defaults.set(min(max(Int(180 * factor), 25), 300), forKey: "ps_gyro_aim_v")
            defaults.removeObject(forKey: "ps_gyro_aim_sensitivity")
        }
        Self.migratePacing(defaults)
    }

    /// The settings of a PS5 ([ps5]) or a PS4 (Android `PsPrefs.prefs(context, ps5)`, #180): each model has its own.
    public convenience init(ps5: Bool) {
        self.init(defaults: Self.defaults(ps5: ps5))
    }

    /// The PS5's store (`ps_settings`, every console's before #180) or the PS4's (`ps_settings_ps4`), which starts as a copy
    /// of the PS5's with a PS4's picture: 720p (1080p needs a PS4 Pro), H.264, no HDR, the 720p bitrate (Android `seedPs4`).
    /// `appSuite`: where the app keeps the profiles and the paired consoles, nil for the standard defaults.
    nonisolated public static func defaults(
        ps5: Bool, ps5Suite: String = "ps_settings", ps4Suite: String = "ps_settings_ps4", appSuite: String? = nil
    ) -> UserDefaults {
        StoredSettings.migrate(suite: ps5Suite)
        if !ps5 { StoredSettings.migrate(suite: ps4Suite) }
        let app = appSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        ConsoleStorage.carry(suite: ps5Suite, streamed: PSConsoleRecord.stored(in: app).contains(where: \.isPS5), profiles: ConsoleStorage.storedProfiles(appSuite))
        guard !ps5 else { return UserDefaults(suiteName: ps5Suite)! }
        let ps4 = UserDefaults(suiteName: ps4Suite)!
        // Its own stored values only: the registered defaults are the whole process's
        if ps4.persistentDomain(forName: ps4Suite)?["list_resolution"] == nil {
            for (key, value) in UserDefaults(suiteName: ps5Suite)!.persistentDomain(forName: ps5Suite) ?? [:] {
                ps4.set(value, forKey: key)
            }
            ps4.set("1280x720", forKey: "list_resolution")
            ps4.set("neverh265", forKey: "video_format")
            ps4.set(false, forKey: "checkbox_enable_hdr")
            ps4.set(12_000, forKey: "seekbar_bitrate_kbps")
        }
        ConsoleStorage.carry(suite: ps4Suite, profiles: ConsoleStorage.storedProfiles(appSuite))
        return ps4
    }

    /// Whether a PS5's ([ps5]) or a PS4's settings were ever changed or streamed with; asking makes none (Android `PsPrefs.used`).
    nonisolated public static func used(ps5: Bool, ps5Suite: String = "ps_settings", ps4Suite: String = "ps_settings_ps4") -> Bool {
        let suite = ps5 ? ps5Suite : ps4Suite, stored = UserDefaults(suiteName: suite)?.persistentDomain(forName: suite) ?? [:]
        // What carrying it over writes by itself says nothing (``ConsoleStorage``)
        return stored.keys.contains { $0 != ConsoleStorage.flag && $0 != SettingKey.controllerRumbleIntensity.rawValue }
    }

    /// The rows a PS4 cannot use (Android `PsPrefs.PS5_ONLY`): it streams H.264 only and no HDR.
    nonisolated public static let ps5Only: Set<String> = ["video_format", "checkbox_enable_hdr"]

    /// The `frame_pacing` modes a console stream offers, PlayStation and XBOX alike (Android `PsPrefs.FRAME_PACING`; owner, 2026-12-29): those that
    /// work on this device alone. Warp Drive, Warp 2 and Balanced with FPS limit are requests to a PC for another frame rate, and Phase lock needs frame
    /// timing on the host; a console takes 30 or 60 and has no timing of ours.
    nonisolated public static let framePacingChoices = ["fast-vsync", "latency", "balanced", "smoothness"]

    /// Replaces a stored pacing mode a console does not offer with the one its stream always ran as, so the settings show what the stream uses and
    /// nobody's picture changes; any other unknown value goes back to the default (Android `PsPrefs.migratePacing`).
    nonisolated public static func migratePacing(_ defaults: UserDefaults) {
        guard let stored = defaults.string(forKey: "frame_pacing"), !framePacingChoices.contains(stored) else { return }
        switch FramePacing(rawValue: stored) {
        case .warp, .warp2: defaults.set(FramePacing.lowestLatency.rawValue, forKey: "frame_pacing")
        case .capFPS: defaults.set(FramePacing.smoothness.rawValue, forKey: "frame_pacing")
        default: defaults.removeObject(forKey: "frame_pacing")
        }
    }

    /// The mode a console stream uses for [pacing], the stored one or a debug A/B override (Android `PsPrefs.framePacing`): Phase lock streams with the
    /// console's default, Lowest latency, and Balanced with FPS limit as Smoothest video.
    nonisolated public static func framePacing(_ pacing: FramePacing) -> FramePacing {
        switch pacing {
        case .phaseLock: .lowestLatency
        case .capFPS: .smoothness
        default: pacing
        }
    }

    public func bool(_ key: String) -> Bool { _ = revision; return shared(key)?.bool ?? defaults.bool(forKey: key) }
    public func string(_ key: String) -> String { _ = revision; return shared(key)?.text ?? defaults.string(forKey: key) ?? "" }
    public func integer(_ key: String) -> Int { _ = revision; return shared(key)?.int ?? defaults.integer(forKey: key) }

    /// What stands under [key], a default too; nil: nothing does.
    public func stored(_ key: String) -> StoredSetting? {
        _ = revision
        return shared(key) ?? defaults.object(forKey: key).flatMap(StoredSettings.setting)
    }

    public func set(_ key: String, _ value: StoredSetting) {
        switch value {
        case .bool(let on): set(key, on)
        case .int(let number): set(key, number)
        case .text(let text): set(key, text)
        }
    }

    /// Keeps what differs between [settings] and [before], two versions of ``streamSettings`` that a PC's rows made.
    public func write(_ settings: StreamSettings, over before: StreamSettings) {
        for key in SettingKey.allCases {
            let now = key == .controllerRumbleIntensity ? settings.value(key) : settings.values[key.rawValue]
            if let now, now != (key == .controllerRumbleIntensity ? before.value(key) : before.values[key.rawValue]) { set(key.rawValue, now) }
        }
        let rumble = settings.rumble, old = before.rumble
        if rumble.enabled != old.enabled { set("checkbox_enable_rumble", rumble.enabled) }
        if rumble.profile != old.profile { set("list_rumble_feel", rumble.profile.rawValue) }
        if rumble.device != old.device { set("list_device_vibration", rumble.device.rawValue) }
        if rumble.deviceStrength != old.deviceStrength { set("seekbar_vibrate_fallback_strength", rumble.deviceStrength) }
        if settings.statisticsOverlay != before.statisticsOverlay {
            // The switch of a hidden overlay does not know what it showed
            if before.statisticsOverlay.isShown { keepStatisticsOverlay(settings.statisticsOverlay) } else { set("checkbox_enable_perf_overlay", true) }
        }
    }

    /// The profile's value of a row that is read there (``ConsoleStorage/profileKeys``); nil for the console's own rows, and where its suite holds a value.
    private func shared(_ key: String) -> StoredSetting? {
        guard ConsoleStorage.profileKeys.contains(key), defaults.object(forKey: key) == nil, let setting = SettingKey(rawValue: key) else { return nil }
        return profileID.map { streamStore.load(profile: $0).value(setting) } ?? setting.defaultValue
    }

    /// Writes a shared row where every platform reads it; false: it is the console's own.
    private func share(_ key: String, _ value: StoredSetting) -> Bool {
        guard let profileID, ConsoleStorage.sharedKeys.contains(key), let setting = SettingKey(rawValue: key) else { return false }
        streamStore.share(setting, value, profile: profileID)
        defaults.removeObject(forKey: key)
        revision &+= 1
        return true
    }

    public func set(_ key: String, _ value: Bool) {
        guard !share(key, .bool(value)) else { return }
        defaults.set(value, forKey: key)
        if key == "ps_unlock_bitrate", !value, bitrateKbps > 50000 { defaults.set(50000, forKey: "seekbar_bitrate_kbps") }
        revision &+= 1
    }
    public func set(_ key: String, _ value: String) {
        guard !share(key, .text(value)) else { return }
        defaults.set(value, forKey: key)
        revision &+= 1
    }

    /// A choice made on the settings screen (Android `StreamSettingsStore.write`): a new upscaler mode parks the old one's
    /// Sharpness and brings back its own (``UpscalerMode/sharpnessSwap(from:to:stored:)``).
    public func choose(_ key: String, _ value: String) {
        if key == SettingKey.upscalerMode.rawValue {
            let swap = UpscalerMode.sharpnessSwap(from: UpscalerMode(value: string(key)), to: UpscalerMode(value: value)) { setting in
                defaults.object(forKey: setting.rawValue) == nil ? nil : defaults.integer(forKey: setting.rawValue)
            }
            for (setting, sharpness) in swap { defaults.set(sharpness, forKey: setting.rawValue) }
        }
        set(key, value)
    }

    private static let parkedSharpness = Set(UpscalerMode.allCases.map(\.parkedSharpnessKey))

    public func set(_ key: String, _ value: Int) {
        guard !share(key, .int(value)) else { return }
        defaults.set(value, forKey: key)
        revision &+= 1
    }

    public var resolution: String { get { string("list_resolution") } set { set("list_resolution", newValue) } }
    public var framesPerSecond: Int { get { Int(string("list_fps")) ?? 60 } set { set("list_fps", String(newValue)) } }
    public var codec: String { get { string("video_format") } set { set("video_format", newValue) } }
    public var hdr: Bool { get { bool("checkbox_enable_hdr") } set { set("checkbox_enable_hdr", newValue) } }
    public var autoBitrate: Bool { get { bool("ps_auto_bitrate") } set { set("ps_auto_bitrate", newValue) } }
    public var unlockBitrate: Bool { get { bool("ps_unlock_bitrate") } set { set("ps_unlock_bitrate", newValue) } }
    /// A PS5 sends no more than about 100 Mbit/s (PsPrefs.UNLOCKED_MAX_BITRATE_KBPS, Android PsPrefs.kt; #190).
    nonisolated public static let unlockedMaxBitrateKbps = 100_000
    public var maximumBitrateKbps: Int { unlockBitrate ? Self.unlockedMaxBitrateKbps : 50000 }
    public var bitrateKbps: Int {
        get { min(max(integer("seekbar_bitrate_kbps"), 2000), maximumBitrateKbps) }
        set { set("seekbar_bitrate_kbps", min(max(newValue, 2000), maximumBitrateKbps)) }
    }
    public var microphone: Bool { get { bool("ps_microphone") } set { set("ps_microphone", newValue) } }
    public var gyroAim: String { get { string("ps_gyro_aim") } set { set("ps_gyro_aim", newValue) } }
    public var gyroHorizontal: Int { get { min(max(integer("ps_gyro_aim_h"), 25), 300) } set { set("ps_gyro_aim_h", min(max(newValue, 25), 300)) } }
    public var gyroVertical: Int { get { min(max(integer("ps_gyro_aim_v"), 25), 300) } set { set("ps_gyro_aim_v", min(max(newValue, 25), 300)) } }
    public var audioBuffer: String { get { string("ps_audio_buffer") } set { set("ps_audio_buffer", newValue) } }
    public var keyframeOnLoss: Bool { get { bool("ps_keyframe_on_loss") } set { set("ps_keyframe_on_loss", newValue) } }
    public var height: Int { Int(resolution.split(separator: "x").last ?? "1080") ?? 1080 }
    public var autoCeilingKbps: Int { Self.autoCeilingKbps(height: height) }
    public var idealBitrateKbps: Int { Self.idealBitrateKbps(height: height) }
    nonisolated public static func autoCeilingKbps(height: Int) -> Int { height <= 360 ? 4000 : height <= 540 ? 8000 : height <= 720 ? 20000 : 50000 }
    nonisolated public static func idealBitrateKbps(height: Int) -> Int { height <= 360 ? 3000 : height <= 540 ? 6000 : height <= 720 ? 12000 : 30000 }

    /// `ps_metered_bitrate`, kbit/s in 2,000–50,000, steps of 1,000, default 5,000: the most a stream asks for on a network
    /// marked as metered (mobile data, some hotspots), on the LAN or over the internet. 5 Mbit/s is about 2.3 GB per hour
    /// (Android PsPrefs.METERED_BITRATE).
    nonisolated public static let meteredBitrateDefaultKbps = 5_000
    nonisolated public static let meteredBitrateStepKbps = 1_000
    public var meteredBitrateKbps: Int {
        get { Self.meteredBitrate(integer("ps_metered_bitrate")) }
        set { set("ps_metered_bitrate", Self.meteredBitrate(newValue)) }
    }
    /// A stored metered bitrate within its range (Android PsSettingsLogic.meteredBitrate and PsPrefs.meteredBitrateKbps).
    nonisolated public static func meteredBitrate(_ value: Int?) -> Int { min(max(value ?? meteredBitrateDefaultKbps, 2000), 50000) }
    /// `ps_metered_auto_bitrate`, default on: on a metered network a session uses automatic bitrate, its ceiling at most the
    /// metered bitrate, whatever ``autoBitrate`` says for other networks (owner, 2026-12-12; Android PsPrefs.METERED_AUTO_BITRATE).
    public var meteredAutoBitrate: Bool { get { bool("ps_metered_auto_bitrate") } set { set("ps_metered_auto_bitrate", newValue) } }
    /// `ps_internet_handover`, default off: a PS5 stream that started at home goes on over internet play when this device
    /// leaves the console's network (Android PsPrefs.INTERNET_HANDOVER).
    public var internetHandover: Bool { get { bool("ps_internet_handover") } set { set("ps_internet_handover", newValue) } }

    /// Whether a session on a network [metered] or not uses automatic bitrate (Android PsPrefs.autoBitrate(prefs, metered)).
    public func autoBitrate(metered: Bool) -> Bool { Self.sessionAutoBitrate(auto: autoBitrate, meteredAuto: meteredAutoBitrate, metered: metered) }
    /// The session's choice: [meteredAuto] on a [metered] network, [auto] on any other.
    nonisolated public static func sessionAutoBitrate(auto: Bool, meteredAuto: Bool, metered: Bool) -> Bool { metered ? meteredAuto : auto }
    /// The bitrate a session asks for: the [chosen] one (fixed, or the automatic ceiling), at most [meteredKbps] on a [metered]
    /// network. The console takes it as a ceiling, so automatic bitrate still moves below it.
    nonisolated public static func sessionBitrateKbps(_ chosen: Int, metered: Bool, meteredKbps: Int) -> Int { metered ? min(chosen, meteredKbps) : chosen }
    /// The data an hour of a stream at [kbps] uses at most, in gigabytes (10^9 bytes).
    nonisolated public static func gigabytesPerHour(_ kbps: Int) -> Double { Double(kbps) * 3600 / 8 / 1_000_000 }

    /// What a stream of the console plays with: its own renderer, input and overlay settings, and the shared rows.
    public var streamSettings: StreamSettings {
        var stream = StreamSettings(fps: framesPerSecond, bitrateKbps: bitrateKbps)
        let parts = resolution.split(separator: "x").compactMap { Int($0) }
        if parts.count == 2 { stream.resolution = StreamResolution(width: parts[0], height: parts[1]) }
        stream.codec = VideoCodec(rawValue: codec) ?? .hevc
        stream.hdr = hdr && stream.codec != .h264
        stream.framePacing = FramePacing(rawValue: string("frame_pacing")) ?? .lowestLatency
        stream.statisticsOverlay = bool("checkbox_enable_perf_overlay") ? (bool("checkbox_enable_perf_overlay_lite") ? .compact : .full) : .off
        for key in SettingKey.allCases where !Self.parkedSharpness.contains(key) || defaults.object(forKey: key.rawValue) != nil {
            let value: StoredSetting = switch key.defaultValue {
            case .bool: .bool(bool(key.rawValue))
            case .int: .int(integer(key.rawValue))
            case .text: .text(string(key.rawValue))
            }
            stream.set(key, value)
        }
        stream.rumble.enabled = bool("checkbox_enable_rumble")
        stream.rumble.profile = RumblePreset(rawValue: string("list_rumble_feel")) ?? .original
        stream.rumble.controllerIntensity = integer("controller_rumble_intensity")
        stream.rumble.device = DeviceUse(rawValue: string("list_device_vibration")) ?? .off
        stream.rumble.deviceStrength = integer("seekbar_vibrate_fallback_strength")
        stream.set(.touchMode, .text(String(TouchMode.multiTouch.rawValue)))
        return stream
    }

    /// Switched off it keeps whether it was compact.
    public func keepStatisticsOverlay(_ overlay: StatisticsOverlay) {
        set("checkbox_enable_perf_overlay", overlay.isShown)
        if overlay.isShown { set("checkbox_enable_perf_overlay_lite", overlay == .compact) }
    }
}

extension PlayStationSettings {
    public var audioBufferFrames: (initial: Int, maximum: Int) {
        switch audioBuffer {
        case "normal": (3, 8)
        case "high": (6, 12)
        default: (2, 6)
        }
    }

    /// Audio frames (10 ms each) buffered before playback starts, and the most kept; one more of each over the [internet],
    /// whose jitter is larger than a home network's (Android PsPrefs.audioBuffer).
    nonisolated public static func audioBuffer(_ frames: (initial: Int, maximum: Int), internet: Bool) -> (initial: Int, maximum: Int) {
        internet ? (frames.initial + 1, frames.maximum + 1) : frames
    }
}
