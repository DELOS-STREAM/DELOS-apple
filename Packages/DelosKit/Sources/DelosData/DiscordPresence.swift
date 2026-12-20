#if os(macOS)
import DelosCore
import Foundation

/// What the player's Discord profile shows of DELOS on the Mac (DELOS-private#9, the port of DELOS for Linux's
/// DiscordPresence.kt; owner, 2026-12-20): nothing (``off``), where in DELOS the player is (``menu(_:)``: "Playing DELOS ·
/// Adjusting the settings") or the game streamed (``streaming(game:startedAtMs:steamAppID:)``: "Playing Elden Ring · via DELOS",
/// its cover and the time since the stream started).
public enum PresenceState: Equatable, Sendable {
    case off
    case menu(DiscordPlace)
    /// [steamAppID] picks the game's cover on Steam's CDN; [startedAtMs] is the stream's start (epoch milliseconds).
    case streaming(game: String, startedAtMs: Int64, steamAppID: Int64?)
}

/// Where in DELOS the player is, as Discord shows it outside a stream (`DiscordPlace`, DiscordPresenceSetting.kt; owner,
/// 2026-12-20: what DELOS is doing and where). The raw value names the line's string (`discord_presence_<raw>`).
public enum DiscordPlace: String, CaseIterable, Sendable {
    case library, start, settings, pairing, setup
}

/// The texts the presence shows, in DELOS's language: each place's line and the stream's "via DELOS".
public struct PresenceTexts: Equatable, Sendable {
    public let places: [DiscordPlace: String]
    public let via: String

    public init(places: [DiscordPlace: String], via: String) {
        self.places = places
        self.via = via
    }
}

/// The activity Discord shows for [state], or nil to clear it. The member list shows the game itself (status_display_type
/// 2: the details line), so friends read "Playing Elden Ring"; the profile adds "via DELOS", the cover (Steam's 600x900
/// capsule, else the DELOS icon) and the elapsed time.
func presenceActivity(_ state: PresenceState, _ texts: PresenceTexts) -> [String: Any]? {
    switch state {
    case .off:
        return nil
    case let .menu(place):
        return ["type": 0, "details": texts.places[place] ?? "", "assets": ["large_image": DiscordPresence.delosIcon, "large_text": "DELOS"]]
    case let .streaming(game, startedAtMs, steamAppID):
        let name = String(game.prefix(DiscordPresence.maxText))
        var assets: [String: Any] = ["large_image": steamAppID.map(DiscordPresence.steamCover) ?? DiscordPresence.delosIcon, "large_text": name]
        if steamAppID != nil {
            assets["small_image"] = DiscordPresence.delosIcon
            assets["small_text"] = "DELOS"
        }
        return [
            "type": 0,
            "status_display_type": 2,
            "details": name,
            "state": texts.via,
            "timestamps": ["start": startedAtMs / 1000],
            "assets": assets,
            "buttons": [["label": "DELOS", "url": DiscordPresence.site]],
        ]
    }
}

/// Keeps Discord's presence at the last ``update(_:)``: a background thread connects to the local client (again every
/// ``retry`` while Discord does not run), sends the activity when it changed and again every ``refresh`` (a Discord that
/// restarted gets it back), and clears it on ``close()``. Any thread.
public final class DiscordPresence: @unchecked Sendable {
    static let retry: TimeInterval = 15
    static let refresh: TimeInterval = 60
    static let closeWait: TimeInterval = 2
    static let delosIcon = "https://delos-stream.com/assets/icons/icon-512.png"
    static let site = "https://delos-stream.com"
    /// Discord's limit for the details and state lines.
    static let maxText = 128

    static func steamCover(_ appID: Int64) -> String { "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/library_600x900.jpg" }

    private let texts: @Sendable () -> PresenceTexts
    private let ipc: DiscordIPC
    private let pid: Int32
    private let condition = NSCondition()
    private let finished = DispatchSemaphore(value: 0)
    private var wanted = PresenceState.off
    private var running = true

    public convenience init(clientID: String, texts: @escaping @Sendable () -> PresenceTexts) {
        self.init(texts: texts, ipc: DiscordIPC(clientID: clientID))
    }

    init(texts: @escaping @Sendable () -> PresenceTexts, ipc: DiscordIPC, pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        self.texts = texts
        self.ipc = ipc
        self.pid = pid
        let thread = Thread { [self] in loop() }
        thread.name = "DELOS Discord presence"
        thread.qualityOfService = .utility
        thread.start()
    }

    public func update(_ state: PresenceState) {
        condition.lock()
        defer { condition.unlock() }
        guard state != wanted else { return }
        wanted = state
        condition.broadcast()
    }

    /// Clears the presence and stops (DELOS quits).
    public func close() {
        condition.lock()
        running = false
        condition.broadcast()
        condition.unlock()
        _ = finished.wait(timeout: .now() + Self.closeWait)
    }

    private func loop() {
        var sent: PresenceState?
        var sentAt: TimeInterval = -.infinity
        var lastLog: Bool?
        while true {
            condition.lock()
            let state = wanted
            let stop = !running
            condition.unlock()
            if stop {
                if ipc.connected, let sent, sent != .off { _ = ipc.setActivity(nil, pid: pid) }
                ipc.close()
                finished.signal()
                return
            }
            let stale = state != .off && ProcessInfo.processInfo.systemUptime - sentAt > Self.refresh
            if state != sent || stale {
                if state == .off, !ipc.connected {
                    sent = state
                } else if ipc.connected || ipc.connect() {
                    if lastLog != true { DiagLog.i("Discord", "Discord found: the presence follows DELOS") }
                    lastLog = true
                    sent = ipc.setActivity(presenceActivity(state, texts()), pid: pid) ? state : nil
                    sentAt = ProcessInfo.processInfo.systemUptime
                } else if lastLog != false {
                    DiagLog.i("Discord", "Discord is not running: no presence for now")
                    lastLog = false
                }
            }
            condition.lock()
            if running, wanted == sent, sent == .off {
                condition.wait()
            } else if running {
                condition.wait(until: Date(timeIntervalSinceNow: wanted == sent ? Self.refresh : Self.retry))
            }
            condition.unlock()
        }
    }
}
#endif
