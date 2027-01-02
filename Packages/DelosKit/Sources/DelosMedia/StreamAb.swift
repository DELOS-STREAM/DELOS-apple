import Foundation
import Synchronization

/// The A/B measurement's switch (DELOS-android #173, Android `StreamAb.kt`), debug builds only: launch arguments (or
/// `defaults` values) or the query of an `art://launch` link arm the `[A/B apple]` lines (``AbRecorder``) for the streams
/// of this process and choose what they measure, with Android's names:
///
/// - `ab_pacing` `new` (the current presentation, Android's since #173 with Apple's late latch, ``RefreshRelease``) or
///   `legacy` (the presentation before #173: Balanced's one-frame and Smoothest's two-frame jitter buffer,
///   ``FrameQueue``), `off` disarms;
/// - `ab_frame_pacing` a frame pacing mode as the settings store it (`phase-lock`, `fast-vsync`, `latency`, `balanced`,
///   `cap-fps`, `smoothness`, `warp`, `warp2`) for these streams, without touching the stored settings;
/// - `ab_upscaler` `off` or an upscaler mode (`pearl`, `sharpen`) and `ab_tide` a stored DELOS Tide value (`1` is off), launch
///   arguments only: what the measured stream draws with;
/// - `ab_menu` N, a launch argument only: the stream menu opens N seconds after the start;
/// - `ab_clock` `NO`, a launch argument only: without ``GpuClockKeeper``;
/// - `ab_seconds` N: the stream ends itself N seconds after it started (it disconnects; the game keeps running).
///
///     xcrun devicectl device process launch --device <id> --console io.github.meitoncz.delos.debug -ab_pacing legacy -ab_frame_pacing balanced -ab_seconds 60
///
/// Release builds ignore all of it: the legacy presentation and the A/B lines are not reachable there.
public enum StreamAb {
    public static let pacingKey = "ab_pacing"
    public static let framePacingKey = "ab_frame_pacing"
    public static let secondsKey = "ab_seconds"

    #if DEBUG
    /// `-ab_link <art://launch?…>`, a launch argument only: the shell opens this link itself, without the security prompt, so a
    /// measurement starts on a device nobody touches. A link from outside never gets this way.
    public static let launchLink = ProcessInfo.processInfo.arguments.contains("-ab_link")
        ? UserDefaults.standard.string(forKey: "ab_link").flatMap { URL(string: $0) } : nil
    /// `-ab_silent YES`: the stream's sound is decoded, queued and timed as ever, and played as silence.
    public static let silent = UserDefaults.standard.bool(forKey: "ab_silent")
    #else
    public static let launchLink: URL? = nil
    public static let silent = false
    #endif

    #if DEBUG
    /// `-ab_clock NO`: DELOS Tide without ``GpuClockKeeper``, for a comparison.
    static let keepsClock = UserDefaults.standard.string(forKey: "ab_clock") != "NO"
    /// `-ab_menu N`: the stream menu opens by itself N seconds after the start, to measure the stream under it.
    public static let opensMenuAfter = UserDefaults.standard.string(forKey: "ab_menu").flatMap(Double.init)
    #else
    static let keepsClock = true
    public static let opensMenuAfter: Double? = nil
    #endif

    /// What the switches ask for; `framePacing` nil keeps the stored setting.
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

        public static let off = Config(armed: false, legacyPacing: false, framePacing: nil, seconds: 0)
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
            guard let parsed = FramePacing(rawValue: framePacing) else { return nil }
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

    /// The upscaler and DELOS Tide a measured stream starts with: the A/B's choice, else the stored ones.
    public static func choose(upscaler: inout UpscalerSettings, tide: inout String) {
        #if DEBUG
        guard current.armed else { return }
        if let mode = UserDefaults.standard.string(forKey: "ab_upscaler") {
            upscaler.enabled = mode != "off"
            if upscaler.enabled { upscaler.mode = UpscalerMode(value: mode) }
        }
        tide = UserDefaults.standard.string(forKey: "ab_tide") ?? tide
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
