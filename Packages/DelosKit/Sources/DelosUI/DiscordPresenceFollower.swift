#if os(macOS)
import DelosData
import Foundation

/// What the root shows that Discord's presence follows: the profile's Discord status row and the stream on screen.
struct DiscordPresenceInput: Equatable {
    /// The stream on screen: [id] tells one stream from the next, [game] is its name, [steamAppID] the first Steam app id
    /// of its game's metadata.
    struct Stream: Equatable {
        let id: String
        let game: String
        let steamAppID: Int64?
    }

    let enabled: Bool
    let stream: Stream?
    /// Where the player is outside a stream.
    var place: DiscordPlace = .library
}

/// Discord's Rich Presence of DELOS on the Mac (DELOS-private#9; `followPresence` and `presenceState` of LinuxShell.kt): the
/// library or the game streamed, while the profile's row allows it; the presence sends changes only and is cleared when
/// DELOS quits (``close()``).
@MainActor
public final class DiscordPresenceFollower {
    public static let shared = DiscordPresenceFollower()

    /// The Discord application "DELOS" (`DISCORD_APP_ID`, LinuxShell.kt).
    static let applicationID = "1584240062541996126"

    private var presence: DiscordPresence?
    private var stream: String?
    private var startedAtMs: Int64 = 0

    /// Follows what the root shows now; the stream's time starts when a new stream appears.
    func follow(_ input: DiscordPresenceInput) {
        if input.stream?.id != stream {
            stream = input.stream?.id
            startedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        }
        let presence = presence ?? DiscordPresence(clientID: Self.applicationID) {
            PresenceTexts(places: Dictionary(uniqueKeysWithValues: DiscordPlace.allCases.map { ($0, L("discord_presence_\($0.rawValue)")) }),
                          via: L("discord_presence_via"))
        }
        self.presence = presence
        presence.update(Self.state(input, startedAtMs: startedAtMs))
    }

    static func state(_ input: DiscordPresenceInput, startedAtMs: Int64) -> PresenceState {
        guard input.enabled else { return .off }
        guard let stream = input.stream else { return .menu(input.place) }
        return .streaming(game: stream.game, startedAtMs: startedAtMs, steamAppID: stream.steamAppID)
    }

    /// The ``DiscordPlace`` of [screen] (`discordPlace`, DiscordPresenceSetting.kt): the library and a game's pages, the start,
    /// settings of every kind, pairing, the first start.
    static func place(_ screen: Screen) -> DiscordPlace {
        switch screen {
        case .start, .devices: .start
        #if DELOS_XBOX
        case .xboxSettings: .settings
        case .xbox: .pairing
        case .xboxStream: .library
        #endif
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: .library
        #endif
        case .settings, .profile, .appSettings, .playStationSettings, .playStationInternetSignIn, .playStationPair, .oscPreview, .debugInfo, .hapticsTrial, .phoneKey,
             .reportCode, .deviceDetails: .settings
        case .pair, .pin, .pairCode: .pairing
        case .boot, .createProfile, .tutorial, .deviceBenchmark: .setup
        case .home, .artwork, .stream, .playStationStream, .streamMenuPreview: .library
        }
    }

    /// Clears the presence and stops (DELOS quits).
    public func close() {
        presence?.close()
        presence = nil
    }
}
#endif
