import DelosData

public enum StreamMenuVariant: Sendable {
    case pc, playStation
}

@MainActor
public protocol PlayStationStreamActions: AnyObject {
    func restMode() async
    var microphoneAvailable: Bool { get }
    var microphoneMuted: Bool { get }
    func create()
    func setMicrophoneMuted(_ muted: Bool)
    func setGyroAim(_ mode: String)
    /// The app went to the background with the stream running: the session stays open but its pictures and sound are
    /// dropped and the microphone is muted (PsSessionPark of DELOS for Android).
    func park()
    /// The app is back while the session was kept: pictures and sound play again from the next keyframe.
    func takeBack()
}

extension StreamMenuCapabilities {
    /// [inputOnly]: a stream without a picture has no tiles about one and no Quit (``StreamController/inputOnly``).
    func tiles(for variant: StreamMenuVariant, inputOnly: Bool = false) -> [BarItem] {
        if inputOnly { return tiles.filter { [.resume, .keyboard, .touch, .more, .disconnect].contains($0) } }
        return variant == .pc ? tiles : [.resume, .overlay, .brightness, .upscaler, .frameGeneration, .touch, .more, .disconnect, .quit]
            .filter { ($0 != .brightness || brightness) && ($0 != .touch || touchscreen) }
    }
}
