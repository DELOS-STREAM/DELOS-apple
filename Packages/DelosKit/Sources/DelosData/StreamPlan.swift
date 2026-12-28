import DelosCore
import DelosHost
import struct DelosMedia.AudioOutputRoute
import Foundation

extension HostRecord {
    /// The PC encodes HEVC Main10 or AV1 Main10, as its last answer says (NvConnection.java:301).
    public var streamsHDR: Bool {
        !ServerCodecModes(rawValue: Int32(truncatingIfNeeded: codecModeSupport)).isDisjoint(with: .hdr)
    }

    /// Before the launch asks the PC again: false only when a kept answer already says it cannot stream HDR.
    public var mayStreamHDR: Bool { codecModeSupport == 0 || streamsHDR }
}

/// The launch request and the stream configuration for one stream: the same remote input key goes into both.
public struct StreamPlan: Sendable {
    public let request: LaunchRequest
    public let configuration: StreamConfiguration
    /// The settings and this device would stream HDR, but the PC cannot encode it: the stream is SDR and says so.
    public let hdrUnsupportedByHost: Bool

    /// - Parameters:
    ///   - display: the display's size in pixels: the resolution while the settings have none.
    ///   - decodable: the video formats this device decodes; the settings' codec chooses which are offered (the host
    ///     picks one of them).
    ///   - displaySupportsHDR: the display shows HDR (`HDRDisplay`); without it a stored `hdr = true` is ignored.
    ///   - hostSupportsHDR: the PC encodes a 10-bit codec (``HostRecord/streamsHDR``); without one no 10-bit format and no
    ///     HDR go out (`negotiatedHdr`, NvConnection.java:300-304).
    ///   - virtualDisplayReady: the PC has a virtual display and its driver is ready (`vDisplaySupported &&
    ///     vDisplayDriverReady`); only then does `checkbox_use_virtual_display` ask for one (GameLauncher.kt:100-103).
    ///   - metered: the network is metered (expensive or Low Data Mode); the stream then asks for the metered bitrate
    ///     (`seekbar_metered_bitrate_kbps`), as DELOS for Android does when `isActiveNetworkMetered`.
    ///   - largeScreen: an iPad, Apple TV or Mac, whose default resolution is its shape at 1080 lines (``AspectRatios/defaultResolution(width:height:large:)``).
    ///   - audioRoute: the audio output at the start, which Surround's Auto choice asks for (``audioConfiguration(_:route:)``).
    ///   - location: how this device reaches the PC (``HostRoute``), which decides the packets' size.
    public init(
        app: HostApp, settings: StreamSettings, display: StreamResolution, decodable: VideoFormats, refreshRate: Int, displaySupportsHDR: Bool,
        hostSupportsHDR: Bool = true, virtualDisplayReady: Bool = false, metered: Bool = false, audioRoute: AudioOutputRoute = .stereo, largeScreen: Bool = false,
        location: StreamingLocation = .automatic, randomBytes: (Int) -> [UInt8] = StreamPlan.secureRandom
    ) {
        let key = randomBytes(RemoteInputKey.length)
        let keyID = randomBytes(4).reduce(Int32(0)) { $0 << 8 | Int32($1) }
        // The IV is the key id, big-endian, followed by zeros (as Moonlight and DELOS for Android send it)
        var iv = [UInt8](repeating: 0, count: RemoteInputKey.length)
        withUnsafeBytes(of: keyID.bigEndian) { for (i, byte) in $0.enumerated() { iv[i] = byte } }
        let audio = Self.audioConfiguration(settings, route: audioRoute)
        var formats = settings.codec.formats(
            decodable: decodable, hdr: settings.hdr && displaySupportsHDR, chroma444: settings.pyroWaveChroma444)
        // HDR is asked of the host only with a 10-bit format to carry it, and only of a host that encodes one
        let wantsHDR = !formats.isDisjoint(with: .tenBit)
        let hdr = wantsHDR && hostSupportsHDR
        hdrUnsupportedByHost = wantsHDR && !hostSupportsHDR
        if hdrUnsupportedByHost { formats.subtract(.tenBit) }
        let size = settings.resolution(displayWidth: display.width, displayHeight: display.height, large: largeScreen)
        let fps = settings.streamFPS(refreshRate: refreshRate)
        request = LaunchRequest(
            appID: app.id, appUUID: app.uuid, width: size.width, height: size.height,
            // Optimize game settings is GeForce Experience's; DELOS for Android always sends it off
            frameRate: settings.launchFrameRate(refreshRate: refreshRate), resolutionScaleFactor: Self.resolutionScaleFactor(settings), optimizeGameSettings: false,
            remoteInputKey: Data(key), remoteInputKeyID: keyID, hdr: hdr,
            virtualDisplay: settings.bool(.useVirtualDisplay) && virtualDisplayReady,
            playAudioOnHost: settings.playAudioOnHost, surroundAudioInfo: audio.surroundAudioInfo,
            gamepadMask: 1, persistGamepadsAfterDisconnect: false, coreParameters: CoreInfo.launchQueryParameters)
        configuration = StreamConfiguration(
            width: size.width, height: size.height, fps: fps, bitrateKbps: Self.bitrateKbps(settings, at: size, metered: metered),
            streamingLocation: location, audio: audio, supportedVideoFormats: formats, clientRefreshRateX100: refreshRate * 100,
            colorRange: settings.bool(.fullRange) ? .full : .limited,
            encryption: .audio, remoteInputKey: RemoteInputKey(key: key, iv: iv)!)
    }

    /// The bitrate the stream asks for at [size] (DelosStreamActivity.java:660): the chosen or default one, and on a
    /// metered network the metered bitrate (``StreamSettings/meteredBitrate(normal:)``, a quarter of it unless chosen).
    public static func bitrateKbps(_ settings: StreamSettings, at size: StreamResolution, metered: Bool) -> Int {
        let normal = settings.bitrate(at: size)
        return metered ? settings.meteredBitrate(normal: normal) : normal
    }

    /// The speaker layout of `list_audio_config` (PreferenceConfiguration.java:811-820 of DELOS for Android): "71" is
    /// 7.1, "51" is 5.1, "auto" what [route] can play or spatialize (``AudioOutputRoute/surroundAuto(systemRendererAvailable:)``,
    /// Android `SurroundAuto`), anything else stereo. On a device with fewer speakers the system mixes the layout down
    /// (``AudioOutput``), as Android's audio framework does.
    public static func audioConfiguration(_ settings: StreamSettings, route: AudioOutputRoute = .stereo) -> AudioConfiguration {
        switch settings.text(.audioConfiguration) {
        case "71": .surround71
        case "51": .surround51
        case "auto":
            switch route.surroundAuto().channels {
            case 8: .surround71
            case 6: .surround51
            default: .stereo
            }
        default: .stereo
        }
    }

    /// `seekbar_resolution_scale_factor` in percent (the launch request's `scaleFactor`, NvHTTP.java:919), within the
    /// slider's 20 to 200.
    static func resolutionScaleFactor(_ settings: StreamSettings) -> Int {
        let range = SettingKey.resolutionScaleFactor.range ?? 100...100
        return min(max(settings.int(.resolutionScaleFactor), range.lowerBound), range.upperBound)
    }

    public static func secureRandom(_ count: Int) -> [UInt8] {
        // Like NvConnection.java:77-92, use cryptographic entropy, never an ignored failure's zero buffer.
        guard count > 0 else { return [] }
        var bytes: [UInt8]
        repeat {
            bytes = SecureRandom.bytes(count)
        } while bytes.allSatisfy({ $0 == 0 })
        return bytes
    }

    /// The default bitrate of DELOS for Android and Moonlight (`getDefaultBitrate`): a factor from the resolution,
    /// interpolated in a table, times the frame rate over 30 (above 60 fps it grows with the square root).
    public static func defaultBitrateKbps(width: Int, height: Int, fps: Int) -> Int {
        let frameRateFactor = (fps <= 60 ? Double(fps) : (Double(fps) / 60).squareRoot() * 60) / 30
        let pixels: [Double] = [640 * 360, 854 * 480, 1280 * 720, 1920 * 1080, 2560 * 1440, 3840 * 2160]
        let factors: [Double] = [1, 2, 5, 10, 20, 40]
        let p = Double(width * height)
        var resolutionFactor = factors.last!
        for i in pixels.indices where p <= pixels[i] {
            if p == pixels[i] || i == 0 {
                resolutionFactor = factors[i]
            } else {
                resolutionFactor = (p - pixels[i - 1]) / (pixels[i] - pixels[i - 1]) * (factors[i] - factors[i - 1]) + factors[i - 1]
            }
            break
        }
        // Java's Math.round of a float: half up
        return Int((Double(Float(resolutionFactor)) * frameRateFactor + 0.5).rounded(.down)) * 1000
    }

    /// What the core needs to know about the host for the stream.
    public static func serverInformation(_ record: HostRecord, address: HostAddress, sessionURL: String?) -> ServerInformation {
        ServerInformation(
            address: address.host, appVersion: record.appVersion ?? "7.1.431.-1", gfeVersion: record.gfeVersion,
            rtspSessionURL: sessionURL, codecModeSupport: ServerCodecModes(rawValue: Int32(truncatingIfNeeded: record.codecModeSupport)))
    }
}
