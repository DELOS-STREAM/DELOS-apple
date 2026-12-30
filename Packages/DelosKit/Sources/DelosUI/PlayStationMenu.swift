import DelosData

public enum StreamMenuVariant: Sendable {
    case pc, playStation
    #if DELOS_XBOX
    case xbox
    #endif

    /// A console's stream: no keyboard, mouse or clipboard, its settings in the console's own store.
    var isConsole: Bool { self != .pc }

    var side: PlatformSide {
        switch self {
        case .pc: .pc
        case .playStation: .playStation
        #if DELOS_XBOX
        case .xbox: .xbox
        #endif
        }
    }
}

/// The words of the stream menu that each console has of its own (`StreamMenuLayout.kt:1156-1176`). [leavingQuits]: a game of the cloud, which leaving
/// quits.
extension StreamMenuVariant {
    /// The key of the tile that quits the game on a PC and puts a console to sleep.
    func quitKey(leavingQuits: Bool) -> String {
        #if DELOS_XBOX
        #if DELOS_XBOX_CLOUD
        if leavingQuits { return "xbox_menu_quit_game" }
        #endif
        if self == .xbox { return "xbox_menu_sleep" }
        #endif
        return self == .pc ? "stream_menu_tile_quit" : "ps_menu_rest"
    }

    /// The help of the tile [item] where it does something else on a console; nil: the general one.
    func help(_ item: BarItem?, leavingQuits: Bool) -> String? {
        guard isConsole else { return nil }
        if item == .disconnect { return L("ps_menu_help_disconnect") }
        guard item == .quit else { return nil }
        #if DELOS_XBOX
        #if DELOS_XBOX_CLOUD
        if leavingQuits { return L("xbox_menu_help_quit_game") }
        #endif
        if self == .xbox { return L("xbox_menu_help_sleep") }
        #endif
        return L("ps_menu_help_rest")
    }

    /// What gyro aiming "while the left trigger is held" is called: by the console's own name of the trigger.
    var gyroAimHeld: String {
        #if DELOS_XBOX
        if self == .xbox { return L("xbox_settings_gyro_aim_lt") }
        #endif
        return L("ps_settings_gyro_aim_l2")
    }

    /// The help of the menu's gyro aiming.
    var gyroAimHelp: String {
        #if DELOS_XBOX
        if self == .xbox { return L("xbox_settings_gyro_aim_help") }
        #endif
        return L("ps_settings_gyro_aim_description")
    }

    /// The button of the console that this device's own controls may not have: its icon, name and help.
    var extraButton: (icon: String, label: String, help: String) {
        #if DELOS_XBOX
        if self == .xbox { return (Symbols.xboxMark, L("xbox_button"), L("stream_help_xbox_button")) }
        #endif
        return (Symbols.consoleCreate, L("ps_menu_create"), L("ps_menu_help_create"))
    }

    /// The icon of More's Console category.
    var consoleIcon: String {
        #if DELOS_XBOX
        if self == .xbox { return Symbols.consoleXbox }
        #endif
        return Symbols.consoleCreate
    }

    /// The menu's tour of the tile [item]; nil: the PC's text.
    func tourKey(_ item: BarItem, leavingQuits: Bool) -> String? {
        #if DELOS_XBOX
        #if DELOS_XBOX_CLOUD
        if item == .quit, leavingQuits { return "xbox_tour_quit_game" }
        #endif
        if item == .more, self == .xbox { return "stream_tour_more_xbox" }
        #endif
        guard isConsole else { return nil }
        return switch item {
        case .more: "stream_tour_more_ps"
        case .disconnect: "stream_tour_disconnect_ps"
        case .quit: "stream_tour_rest"
        default: nil
        }
    }

    /// What the exit of its stream leads back to, on the result's button.
    var backKey: String { side == .pc || side == .playStation ? "stream_result_back_to_library" : "ps_back_to_start" }
}

@MainActor
public protocol PlayStationStreamActions: AnyObject {
    /// Puts the console to sleep; false when it refused and the stream goes on.
    func restMode() async -> Bool
    /// Leaving quits the game: the one tile that leaves says so, and there is no Disconnect.
    var leavingQuits: Bool { get }
    var microphoneAvailable: Bool { get }
    var microphoneMuted: Bool { get }
    /// A press of the button this device's own controls may not have (Create, the console's guide).
    func create()
    func setMicrophoneMuted(_ muted: Bool)
    func setGyroAim(_ mode: String)
    /// The app went to the background with the stream running: the session stays open but its pictures and sound are
    /// dropped and the microphone is muted (PsSessionPark of DELOS for Android).
    func park()
    /// The app is back while the session was kept: pictures and sound play again from the next keyframe. [streams]: the session is really
    /// back, or a new one stands in its place.
    func takeBack(_ streams: @escaping @MainActor () -> Void)
}

extension PlayStationStreamActions {
    public var leavingQuits: Bool { false }
}

extension StreamMenuCapabilities {
    /// [inputOnly]: a stream without a picture has no tiles about one and no Quit (``StreamController/inputOnly``).
    func tiles(for variant: StreamMenuVariant, inputOnly: Bool = false, leavingQuits: Bool = false) -> [BarItem] {
        if inputOnly { return tiles.filter { [.resume, .keyboard, .touch, .more, .disconnect].contains($0) } }
        return variant == .pc ? tiles : [.resume, .overlay, .brightness, .upscaler, .frameGeneration, .touch, .more, .disconnect, .quit]
            .filter { ($0 != .brightness || brightness) && ($0 != .touch || touchscreen) && ($0 != .disconnect || !leavingQuits) }
    }
}
