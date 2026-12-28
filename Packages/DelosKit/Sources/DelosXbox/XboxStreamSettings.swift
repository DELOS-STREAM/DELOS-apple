#if DELOS_XBOX
import DelosData
import Foundation

/// What one stream asks the console and the transport for (XboxRun.kt).
struct XboxStreamSettings: Equatable, Sendable {
    var identity: XboxIdentity
    var offer: XboxOfferProfile
    /// The bitrate asked for with every report, and the most an ``automaticBitrate`` goes up to.
    var bitsPerSecond: Int
    var automaticBitrate = false
    /// An automatic bitrate gives way only to loss that no repeated packet repaired.
    var visibleLossOnly = true
    /// Ask for a keyframe as soon as a packet is missing, not only when it does not come in time.
    var keyframeAtGap = false
    /// Whole pictures that may wait for the decoder before they are dropped.
    var videoQueue = XboxPrefs.videoQueue
    /// The picture asked for; nil: whatever the console sends by itself.
    var picture: XboxWantedPicture?
    /// How long to stream; nil: until the player leaves.
    var seconds: Int?
    /// Whether the console is told of a controller.
    var withInput = true

    init(identity: XboxIdentity = .windows, offer: XboxOfferProfile = .browser, bitsPerSecond: Int? = nil, seconds: Int? = nil, withInput: Bool = true) {
        (self.identity, self.offer, self.seconds, self.withInput) = (identity, offer, seconds, withInput)
        self.bitsPerSecond = bitsPerSecond ?? identity.bitsPerSecond
    }

    /// What the settings `prefs` ask for on a network that is `metered` or not; `size` and `framesPerSecond` may be lower than the player's.
    static func of(_ prefs: UserDefaults, metered: Bool, size: String? = nil, framesPerSecond: Int? = nil) -> XboxStreamSettings {
        let size = size ?? XboxPrefs.size(prefs)
        let auto = PlayStationSettings.sessionAutoBitrate(auto: XboxPrefs.flag(prefs, "ps_auto_bitrate", true),
                                                          meteredAuto: XboxPrefs.flag(prefs, "ps_metered_auto_bitrate", true), metered: metered)
        let chosen = auto ? XboxPrefs.autoCeilingKbps(size) : min(max(prefs.integer(forKey: XboxPrefs.bitrate), XboxPrefs.minBitrateKbps), XboxPrefs.maxBitrateKbps)
        let meteredKbps = PlayStationSettings.meteredBitrate(prefs.object(forKey: "ps_metered_bitrate") == nil ? nil : prefs.integer(forKey: "ps_metered_bitrate"))
        var settings = XboxStreamSettings(bitsPerSecond: PlayStationSettings.sessionBitrateKbps(chosen, metered: metered, meteredKbps: meteredKbps) * 1000)
        settings.automaticBitrate = auto
        settings.visibleLossOnly = XboxPrefs.flag(prefs, "ps_visible_loss", true)
        settings.keyframeAtGap = XboxPrefs.flag(prefs, "ps_keyframe_on_loss", false)
        settings.picture = XboxWantedPicture.of(size, framesPerSecond ?? prefs.string(forKey: XboxPrefs.fps).flatMap { Int($0) } ?? 60)
        return settings
    }
}

/// A size and rate asked of the console (8.1, 8.2).
struct XboxWantedPicture: Equatable, Sendable {
    let width: Int
    let height: Int
    let framesPerSecond: Int
    let alias: String

    init(width: Int, height: Int, framesPerSecond: Int, alias: String) {
        (self.width, self.height, self.framesPerSecond, self.alias) = (width, height, framesPerSecond, alias)
    }

    /// Nil when nothing differs from what the console sends unasked.
    static func of(_ size: String, _ framesPerSecond: Int) -> XboxWantedPicture? {
        if size == XboxPrefs.auto, framesPerSecond >= 60 { return nil }
        // Without a wish for the size, only the rate is limited
        let lines = Int(size) ?? XboxPrefs.autoLines
        return XboxWantedPicture(width: lines * 16 / 9, height: lines, framesPerSecond: framesPerSecond, alias: XboxQuality.tier(size))
    }
}
#endif
