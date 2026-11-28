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
}

extension StreamMenuCapabilities {
    func tiles(for variant: StreamMenuVariant) -> [BarItem] {
        variant == .pc ? tiles : [.resume, .overlay, .brightness, .upscaler, .frameGeneration, .more, .disconnect, .quit].filter { $0 != .brightness || brightness }
    }
}
