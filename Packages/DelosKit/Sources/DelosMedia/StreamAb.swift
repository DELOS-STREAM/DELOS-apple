import Foundation
import Synchronization

/// The A/B measurement's switch (DELOS-android #173, Android `StreamAb.kt`), debug builds only: launch arguments (or
/// `defaults` values) or the query of an `art://launch` link arm the `[A/B apple]` lines (``AbRecorder``) for the streams
/// of this process and choose what they measure, with Android's names:
///
/// - `ab_pacing` `new` (Android's presentation since #173, ``RefreshRelease``) or `legacy` (Apple's presentation, the one
///   before #173: Balanced's one-frame and Smoothest's two-frame jitter buffer, ``FrameQueue``), `off` disarms. Apple keeps
///   the legacy presentation by default: the newest-frame-wins look of #173 is the one the owner rejected on the iPad Pro
///   M5 (DELOS-apple #9), so the default changes only after an iPad A/B (DELOS-android #173);
/// - `ab_frame_pacing` a frame pacing mode as the settings store it (`latency`, `balanced`, `cap-fps`, `smoothness`,
///   `phase-lock`, `warp`, `warp2`) for these streams, without touching the stored settings;
/// - `ab_seconds` N: the stream ends itself N seconds after it started (it disconnects; the game keeps running).
///
///     xcrun devicectl device process launch --device <id> --console io.github.meitoncz.delos.debug -ab_pacing legacy -ab_frame_pacing balanced -ab_seconds 60
///
/// Release builds ignore all of it: the legacy presentation and the A/B lines are not reachable there.
public enum StreamAb {
    public static let pacingKey = "ab_pacing"
    public static let framePacingKey = "ab_frame_pacing"
    public static let secondsKey = "ab_seconds"

    /// What the switches ask for; `framePacing` nil keeps the stored setting. Without `ab_pacing` the presentation is
    /// Apple's default, the legacy one.
    public struct Config: Equatable, Sendable {
        public var armed: Bool
        public var legacyPacing: Bool
        public var framePacing: FramePacing?
        public var seconds: Int

        public init(armed: Bool, legacyPacing: Bool, framePacing: FramePacing?, seconds: Int) {
            self.armed = armed
            self.legacyPacing = legacyPacing
            self.framePacing = framePacing
            self.seconds = seconds
        }

        public static let off = Config(armed: false, legacyPacing: true, framePacing: nil, seconds: 0)
    }

    /// Nil until the launch arguments were read.
    private static let state = Mutex<Config?>(nil)

    /// What the next streams measure; always ``Config/off`` in release builds.
    public static var current: Config {
        #if DEBUG
        state.withLock { config in
            if let config { return config }
            let defaults = UserDefaults.standard
            let read = parse(
                .off, pacing: defaults.string(forKey: pacingKey), framePacing: defaults.string(forKey: framePacingKey),
                seconds: defaults.object(forKey: secondsKey) == nil ? nil : defaults.integer(forKey: secondsKey)) ?? .off
            config = read
            if read.armed { AbMetrics.log(armedLine(read)) }
            return read
        }
        #else
        .off
        #endif
    }

    /// The configuration the switches ask for on top of `current`, or nil when they ask for nothing (or name an unknown
    /// presentation or pacing mode, which is ignored as a whole rather than half applied). Android `StreamAb.parse`.
    public static func parse(_ current: Config, pacing: String?, framePacing: String?, seconds: Int?) -> Config? {
        if pacing == nil, framePacing == nil, seconds == nil { return nil }
        if pacing == "off" { return .off }
        let legacy: Bool
        switch pacing {
        case nil: legacy = current.legacyPacing
        case "new": legacy = false
        case "legacy": legacy = true
        default: return nil
        }
        let mode: FramePacing?
        if let framePacing {
            guard let parsed = FramePacing(stored: framePacing) else { return nil }
            mode = parsed
        } else {
            mode = current.framePacing
        }
        return Config(armed: true, legacyPacing: legacy, framePacing: mode, seconds: max(0, seconds ?? current.seconds))
    }

    /// Applies the `ab_*` query items of a link that reached DELOS (debug builds only), as Android applies an intent's extras.
    public static func configure(url: URL) {
        #if DEBUG
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let pacing = value(pacingKey), framePacing = value(framePacingKey)
        let seconds = value(secondsKey).map { Int($0) ?? 0 }
        guard let next = parse(current, pacing: pacing, framePacing: framePacing, seconds: seconds) else {
            if pacing != nil || framePacing != nil {
                AbMetrics.log("unknown switches ignored: \(pacingKey)=\(pacing ?? "-") \(framePacingKey)=\(framePacing ?? "-")")
            }
            return
        }
        state.withLock { $0 = next }
        AbMetrics.log(next.armed ? armedLine(next) : "off")
        #endif
    }

    /// The pacing mode a measured stream uses: the A/B's choice, else the stored one.
    public static func framePacing(stored: FramePacing) -> FramePacing {
        current.framePacing ?? stored
    }

    private static func armedLine(_ config: Config) -> String {
        "armed: presentation=\(config.legacyPacing ? "legacy" : "new") framePacing=\(config.framePacing?.rawValue ?? "stored") "
            + "seconds=\(config.seconds)"
    }
}

extension FramePacing {
    /// A mode as the settings store it; Lowest latency reads as Phase lock. Nil for an unknown name.
    init?(stored name: String) {
        self.init(rawValue: name == Self.lowestLatency ? Self.phaseLock.rawValue : name)
    }
}
