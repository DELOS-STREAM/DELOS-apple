#if DELOS_XBOX
import DelosData
import Foundation

/// The XBOX stream settings (XboxPrefs.kt), separate from every PC profile and from the PlayStation's: a suite of preferences of their own. What
/// both consoles have (`ps_auto_bitrate`, `ps_gyro_aim`, …) keeps the PlayStation's keys, so ``DelosData/PlayStationSettings`` over ``prefs()``
/// reads and shows them.
package enum XboxPrefs {
    static let suite = "xbox_settings"

    package static let resolution = "list_resolution"
    package static let fps = "list_fps"
    package static let bitrate = "seekbar_bitrate_kbps"
    package static let framePacing = "frame_pacing"

    /// The picture's size asked for: "auto" (default; the console decides, 2560 × 1440 from a Series X), "720", "1080" or "1440" lines.
    /// ``resolution`` follows it for the code that reads the classic key; for "auto" it is the largest picture that then comes, so that what is
    /// decided from it (the loader's line) is true of the stream.
    package static let size = "xbox_resolution"
    package static let auto = "auto"
    package static let sizes = [auto, "720", "1080", "1440"]

    /// The cloud's server the `account` chose (``XboxStore/account``), each account its own; nil: Microsoft's choice.
    static func server(_ prefs: UserDefaults, _ account: String?) -> String? { prefs.string(forKey: serverKey(account)) }

    static func setServer(_ prefs: UserDefaults, _ account: String?, _ server: String?) {
        if let server { prefs.set(server, forKey: serverKey(account)) } else { prefs.removeObject(forKey: serverKey(account)) }
    }

    private static func serverKey(_ account: String?) -> String { "xbox_server_\(account ?? "")" }

    package static let minBitrateKbps = 2_000
    /// Nobody has seen an XBOX send more, at any size. A higher value of an older file is read as this.
    package static let maxBitrateKbps = 30_000
    private static let defaultBitrateKbps = 20_000

    /// The most an automatic bitrate goes up to: what the service's own clients ask for at that `size`.
    package static func autoCeilingKbps(_ size: String) -> Int {
        switch size {
        case "720": 10_000
        case "1080": 20_000
        default: 30_000
        }
    }

    /// The bitrate a picture of `height` lines is sure to get.
    package static func sureKbps(_ height: Int) -> Int { height <= 720 ? 5_000 : height <= 1080 ? 12_000 : 20_000 }

    /// The most a console is reported to send at `height` lines: where its quality tier ends (``XboxQuality``).
    package static func reportedKbps(_ height: Int) -> Int { height <= 720 ? 8_000 : height <= 1080 ? 18_000 : maxBitrateKbps }

    /// The pacing modes of a console stream: a console has no pacing timer of ours either.
    package static let pacingModes = PlayStationSettings.framePacingChoices

    /// The settings, with what a console streams written the first time (the classic keys' own defaults are a PC's).
    package static func prefs() -> UserDefaults {
        StoredSettings.migrate(suite: suite)
        ConsoleStorage.carry(suite: suite)
        return prepared(UserDefaults(suiteName: suite)!)
    }

    static func prepared(_ prefs: UserDefaults) -> UserDefaults {
        if prefs.object(forKey: size) == nil {
            prefs.set(auto, forKey: size)
            prefs.set(classicSize(auto), forKey: resolution)
            prefs.set("60", forKey: fps)
            prefs.set(defaultBitrateKbps, forKey: bitrate)
            prefs.set("neverh265", forKey: "video_format")
            prefs.set(false, forKey: "checkbox_enable_hdr")
            // As on PlayStation: a device without motors in its controller still plays the console's rumble
            prefs.set("fallback", forKey: "list_device_vibration")
        }
        let classic = classicSize(size(prefs))
        if prefs.string(forKey: resolution) != classic { prefs.set(classic, forKey: resolution) }
        PlayStationSettings.migratePacing(prefs)
        return prefs
    }

    package static func size(_ prefs: UserDefaults) -> String { prefs.string(forKey: size).flatMap { sizes.contains($0) ? $0 : nil } ?? auto }

    package static func setSize(_ prefs: UserDefaults, _ value: String) {
        prefs.set(value, forKey: size)
        prefs.set(classicSize(value), forKey: resolution)
    }

    /// The lines of the largest picture `size` brings.
    private static func lines(_ size: String) -> Int { Int(size) ?? autoLines }

    private static func classicSize(_ size: String) -> String { "\(lines(size) * 16 / 9)x\(lines(size))" }

    /// The size to ask for so that no picture has more than `height` lines: the player's own while it fits (this device's decoder may take less).
    static func sizeWithin(_ prefs: UserDefaults, _ height: Int) -> String {
        let own = size(prefs)
        if lines(own) <= height { return own }
        let named = sizes.filter { $0 != auto }
        return named.last { lines($0) <= height } ?? named[0]
    }

    /// What a Series X sends when nothing is asked of it.
    package static let autoLines = 1440

    /// Opus frames of `frameMs` that wait before playback starts, and at most: the time the PlayStation's setting gives its 10 ms frames, one
    /// of them more over the `internet`, and room for ``stallRoomMs``. After a stall the sound waits that much longer; ``AudioCatchUp`` takes it back
    /// once the network is calm.
    static func audioBuffer(_ prefs: UserDefaults, frameMs: Int, internet: Bool = false) -> (initial: Int, maximum: Int) {
        let chosen = switch prefs.string(forKey: "ps_audio_buffer") {
        case "normal": (initial: 3, maximum: 8)
        case "high": (initial: 6, maximum: 12)
        default: (initial: 2, maximum: 6)
        }
        let buffer = PlayStationSettings.audioBuffer(chosen, internet: internet)
        func frames(_ count: Int) -> Int { max(1, (count * 10 + frameMs - 1) / frameMs) }
        let start = frames(buffer.initial)
        return (start, max(frames(buffer.maximum), start + 3, (stallRoomMs + frameMs - 1) / frameMs))
    }

    /// A Series X on Wi-Fi held everything back for about 80 ms every second or two (owner, 2026-12-30): with less room each burst after it was cut, and
    /// the next stall was heard again.
    private static let stallRoomMs = 120

    /// `key` as a flag, `standard` until it was chosen.
    static func flag(_ prefs: UserDefaults, _ key: String, _ standard: Bool) -> Bool { prefs.object(forKey: key) == nil ? standard : prefs.bool(forKey: key) }

    /// Frames waiting for the decoder at most (`ps_video_queue` of DELOS for Android, which has a row for it; here the setting's default).
    static let videoQueue = 2
}
#endif
