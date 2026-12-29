#if DELOS_XBOX
import Synchronization

/// The console's quality tiers (8.2; XboxQuality.kt). The tier, not the bitrate asked for, sets the most it sends: about 12 Mbit/s for the plain
/// 1080 lines, 18 for the high quality ones, 30 for 1440. So DELOS asks for the high quality one, and at 1080 for that alone: one client got
/// the plain tier when it had asked for it first. 720 in the cloud is the exception, see ``requests(_:cloud:)``.
package enum XboxQuality {
    /// Every tier with its lines, for the comparison on the test screen.
    package static let tiers: [(tier: String, lines: Int)] = [("720", 720), ("720HQ", 720), ("1080", 1080), ("1080HQ", 1080), ("1440", 1440)]

    /// The tier asked for at a `size` of the settings.
    static func tier(_ size: String) -> String {
        switch size {
        case XboxPrefs.auto: "Auto"
        case "720", "1080": "\(size)HQ"
        default: size
        }
    }

    /// What is sent for `picture`, in this order and without a pause. Some regions of the cloud ignore "720HQ" and stay at 1080 lines, but take "720"; so
    /// that one goes first there, and the high quality one replaces it where it is given. A tier under ``trial`` is asked for alone.
    static func requests(_ picture: XboxWantedPicture, cloud: Bool) -> [String] {
        cloud && trial == nil && picture.alias == "720HQ" ? [plain720, picture.alias] : [picture.alias]
    }

    static let plain720 = "720"

    private static let chosen = Mutex<String?>(nil)

    /// One of ``tiers`` in place of the settings, for this run of the app; the test screen of debug builds alone sets it.
    package static var trial: String? {
        get { chosen.withLock { $0 } }
        set { chosen.withLock { $0 = newValue } }
    }

    static var trialLines: Int? { trial.flatMap { trial in tiers.first { $0.tier == trial }?.lines } }

    /// `settings` with the tier under ``trial``. The bitrate then asked for is the highest there is, so that only the tier limits; a `metered`
    /// network keeps its own.
    static func tried(_ settings: XboxStreamSettings, metered: Bool = false) -> XboxStreamSettings {
        guard let trial, let lines = trialLines else { return settings }
        var tried = settings
        tried.picture = XboxWantedPicture(width: lines * 16 / 9, height: lines, framesPerSecond: settings.picture?.framesPerSecond ?? 60, alias: trial)
        if !metered {
            tried.bitsPerSecond = XboxPrefs.maxBitrateKbps * 1000
            tried.automaticBitrate = false
        }
        return tried
    }

    /// What came of asking for `asked`, in words; `came` is the size on the way now. Whether it is the high quality one shows only in the bitrate.
    static func outcome(_ asked: XboxWantedPicture, _ came: XboxPicture?) -> String {
        let result = switch came {
        case nil: "no picture came"
        case let came? where came.height < asked.height: "a smaller picture came: \(came)"
        case let came? where came.height > asked.height: "a larger picture came: \(came)"
        case let came?: "\(came) came"
        }
        return "asked for \(asked.alias), \(result)"
    }
}

/// Tells once, some seconds after a tier was asked for, what the console made of it. When 720 lines were asked for and the pictures stay larger, it asks
/// for the plain tier alone, once for each request.
struct XboxQualityWatch {
    private var asked: XboxWantedPicture?
    private let log: XboxLog
    private var waited = 0
    /// Seconds with a larger picture than asked for.
    private var larger = 0
    /// The size came once, or the plain tier was asked for: nothing more is sent.
    private var settled = false

    init(_ asked: XboxWantedPicture?, _ log: XboxLog) { (self.asked, self.log) = (asked, log) }

    mutating func ask(_ picture: XboxWantedPicture) {
        asked = picture
        (waited, larger, settled) = (0, 0, false)
    }

    /// A second of the stream since the request went out, with the size of its pictures. Returns what to ask for now, alone; nil: nothing.
    mutating func second(_ came: XboxPicture?) -> XboxWantedPicture? {
        guard let asked else { return nil }
        waited += 1
        if let came, !settled {
            if came.height <= asked.height {
                settled = true
            } else {
                larger += 1
                if larger == Self.patience, asked.height == 720, XboxQuality.trial == nil {
                    log.line("quality: \(XboxQuality.outcome(asked, came)), \(waited) s after the request; now \(XboxQuality.plain720) alone")
                    let plain = XboxWantedPicture(width: asked.width, height: asked.height, framesPerSecond: asked.framesPerSecond, alias: XboxQuality.plain720)
                    ask(plain)
                    settled = true
                    return plain
                }
            }
        }
        if waited == Self.seconds { log.line("quality: \(XboxQuality.outcome(asked, came)), \(Self.seconds) s after the request") }
        return nil
    }

    /// So many seconds a larger picture is waited out: a console changed its size after three.
    static let patience = 6

    /// The console changed its size within a few seconds in every run.
    static let seconds = 10
}
#endif
