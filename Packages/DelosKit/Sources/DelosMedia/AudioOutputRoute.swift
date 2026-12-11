import AVFAudio
import DelosCore
import Foundation
import Observation

/// What the current audio output can give a stream, before any stream starts: its most channels and whether the system
/// spatializes multichannel content on it.
public struct AudioOutputRoute: Sendable, Equatable {
    /// The output's ports (`AVAudioSession.Port` raw values), for the log.
    public var ports: [String]
    /// The most channels the route can play (`AVAudioSession.maximumOutputNumberOfChannels`).
    public var channels: Int
    /// A port of the route spatializes multichannel content and the user allows it
    /// (`AVAudioSessionPortDescription.isSpatialAudioEnabled`: AirPods, Beats, the built-in speakers of recent iPhones and
    /// iPads).
    public var spatialAudio: Bool

    public init(ports: [String] = [], channels: Int = 2, spatialAudio: Bool = false) {
        self.ports = ports
        self.channels = channels
        self.spatialAudio = spatialAudio
    }

    /// A plain stereo output (the Mac's, whose engine plays every stream; or nothing known yet).
    public static let stereo = AudioOutputRoute(ports: [], channels: 2, spatialAudio: false)

    /// The route now. On the Mac the engine mixes a surround stream to the output itself, so it reads as stereo there.
    public static var current: AudioOutputRoute {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        return AudioOutputRoute(
            ports: outputs.map(\.portType.rawValue), channels: max(session.maximumOutputNumberOfChannels, 1),
            spatialAudio: outputs.contains(where: \.isSpatialAudioEnabled))
        #else
        return .stereo
        #endif
    }

    /// The system can spatialize a stream of [channels] here: it goes to the system renderer
    /// (``AudioRendererPath/choose(channels:systemRendererAvailable:)``) and the route spatializes multichannel content.
    public func spatializes(channels: Int, systemRendererAvailable: Bool = AudioRendererPath.systemRendererAvailable) -> Bool {
        spatialAudio && AudioRendererPath.choose(channels: channels, systemRendererAvailable: systemRendererAvailable) == .system
    }

    /// What Surround's Auto choice gives on this route (Android `SurroundAuto.decide`).
    public func surroundAuto(systemRendererAvailable: Bool = AudioRendererPath.systemRendererAvailable) -> SurroundAuto {
        SurroundAuto.decide(routeChannels: channels,
                            spatializes71: spatializes(channels: 8, systemRendererAvailable: systemRendererAvailable),
                            spatializes51: spatializes(channels: 6, systemRendererAvailable: systemRendererAvailable))
    }
}

/// The channels Surround's Auto choice asks of the PC, and whether the system spatializes them (Android `SurroundAuto`):
/// 7.1 when the route plays eight channels or spatializes 7.1, 5.1 when it plays six or spatializes 5.1, otherwise stereo.
public struct SurroundAuto: Sendable, Equatable {
    /// 2, 6 or 8.
    public var channels: Int
    public var spatial: Bool

    public init(channels: Int, spatial: Bool) {
        self.channels = channels
        self.spatial = spatial
    }

    public static func decide(routeChannels: Int, spatializes71: Bool, spatializes51: Bool) -> SurroundAuto {
        let channels = routeChannels >= 8 || spatializes71 ? 8 : routeChannels >= 6 || spatializes51 ? 6 : 2
        return SurroundAuto(channels: channels, spatial: channels == 8 && spatializes71 || channels == 6 && spatializes51)
    }
}

/// The current output's ``AudioOutputRoute``, kept up to date from the session's route and spatial playback notifications
/// (on the Mac it stays stereo). The settings' Surround row reads it.
@MainActor @Observable
public final class AudioOutputRouteMonitor {
    public static let shared = AudioOutputRouteMonitor()

    public private(set) var route: AudioOutputRoute

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    public init() {
        route = .current
        #if os(iOS) || os(tvOS)
        let center = NotificationCenter.default
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.spatialPlaybackCapabilitiesChangedNotification,
                     AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        #endif
    }

    /// Reads the route again.
    public func refresh() {
        let current = AudioOutputRoute.current
        if current != route { route = current }
    }
}
