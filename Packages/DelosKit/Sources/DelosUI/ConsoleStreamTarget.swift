import DelosCore
import DelosData
import DelosMedia
#if DELOS_XBOX_CLOUD
import DelosXbox
#endif

/// What the stream screen needs of a console's stream whose steps are a part of their own.
struct ConsoleStreamTarget {
    /// One attempt's steps, the stream menu's actions on them, and the page that explains why they failed or ended (nil: the stream's own result).
    struct Steps {
        let steps: any StreamSteps
        let actions: any PlayStationStreamActions
        let explained: @MainActor () -> Screen?
    }

    let name: String
    let side: PlatformSide
    /// The picture, overlay and input settings of the stream.
    let settings: StreamSettings
    /// Where what the stream menu changes is kept.
    let store: PlayStationSettings
    /// Where the time of the stream goes; nil: nobody counts it.
    var played: (@MainActor (Double) -> Void)?
    #if DELOS_XBOX_CLOUD
    /// The plan's hours of one connection of a game of XBOX's cloud, given for how many ms it has played.
    var hours: (@MainActor (_ played: @escaping @MainActor () -> Int64) -> XboxHours)?
    #endif
    let make: @MainActor (any VideoRenderer) -> Steps
}

extension PlatformSide {
    var menuVariant: StreamMenuVariant {
        switch self {
        case .pc: .pc
        case .playStation: .playStation
        #if DELOS_XBOX
        case .xbox: .xbox
        #endif
        }
    }
}

/// The stream menu's actions on the running attempt of such a stream.
@MainActor final class ConsoleStreamActions: PlayStationStreamActions {
    var current: ConsoleStreamTarget.Steps?
    private var actions: (any PlayStationStreamActions)? { current?.actions }

    func restMode() async -> Bool { await actions?.restMode() ?? true }
    var leavingQuits: Bool { actions?.leavingQuits == true }
    var microphoneAvailable: Bool { actions?.microphoneAvailable == true }
    var microphoneMuted: Bool { actions?.microphoneMuted ?? true }
    func create() { actions?.create() }
    func setMicrophoneMuted(_ muted: Bool) { actions?.setMicrophoneMuted(muted) }
    func setGyroAim(_ mode: String) { actions?.setGyroAim(mode) }
    func park() { actions?.park() }
    func takeBack(_ streams: @escaping @MainActor () -> Void) { actions?.takeBack(streams) }
}
