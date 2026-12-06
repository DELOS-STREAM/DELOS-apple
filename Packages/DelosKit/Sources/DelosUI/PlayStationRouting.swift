import DelosData
import DelosMedia
import DelosPlayStation
import Foundation

/// Everything a PlayStation stream starts with: the console's address and keys and the request the PlayStation settings make
/// (PsConnection.request of DELOS for Android).
struct PlayStationStreamTarget {
    let consoleID: String
    let name: String
    let host: String
    let console: PSRegisteredConsole
    let request: PSStreamRequest
    /// The request of a second reconnect in a row: 720p at most (PsConnection.kt:202-206, automatic step-down F8).
    let stepDownRequest: PSStreamRequest
    let options: PSStream.Options
    let audioBuffer: (start: Int, max: Int)
    let microphone: Bool
    let gyroAim: (mode: String, horizontal: Int, vertical: Int)
    let settings: StreamSettings
    let swapChannels: Bool
    let touchscreenTouchpad: Bool
    /// `ps_sound_on_device`: the stream's sound leaves a plugged-in DualSense for the device (PsPrefs.kt:74-75).
    let soundOnDevice: Bool

    private static let resolutions = [(640, 360), (960, 540), (1280, 720), (1920, 1080)]

    /// The request from the settings: the largest size not above the chosen height (1080p at most on a PS5, 720p on a PS4
    /// and after repeated drops, `stepDown`), H.264 when chosen or on a PS4, else HEVC with or without HDR; automatic
    /// bitrate takes the ceiling of the size (PsConnection.kt:248-260). HDR only where the device shows and decodes it
    /// (``supportsHDR``): Android hides the switch there (SettingsCapabilities.kt:135, PsSettingsScreen.kt:221), so
    /// its stored value never asks the console for HDR on an SDR screen, as a PC stream's (`StreamPlan`) does not.
    @MainActor static func request(settings: PlayStationSettings, target: PSTarget, stepDown: Bool = false, supportsHDR: Bool) -> PSStreamRequest {
        let size = resolutions.last { $0.1 <= settings.height } ?? resolutions[0]
        let maxHeight = stepDown ? 720 : target.isPS5 ? 1080 : 720
        let (w, h) = size.1 > maxHeight ? resolutions.last { $0.1 <= maxHeight }! : size
        let codec: PSCodec = settings.codec == "neverh265" || !target.isPS5 ? .h264 : settings.hdr && supportsHDR ? .hevcHDR : .hevc
        let bitrate = settings.autoBitrate ? PlayStationSettings.autoCeilingKbps(height: h) : settings.bitrateKbps
        return PSStreamRequest(width: w, height: h, fps: settings.framesPerSecond >= 60 ? 60 : 30, bitrateKbps: bitrate, codec: codec)
    }

    /// HDR needs an HDR10 display and a hardware HEVC Main10 decoder (``StreamDevice/supportsHDR``; a console sends HDR as
    /// HEVC Main10 only).
    @MainActor static var supportsHDR: Bool { HDRDisplay.isSupported && DecoderSupport.device.contains(.hevcMain10) }

    @MainActor static func make(record: PSConsoleRecord, store: PSConsoleStore, settings: PlayStationSettings) -> PlayStationStreamTarget? {
        guard let console = try? store.registration(for: record) else { return nil }
        var options = PSStream.Options()
        options.keyframeOnLoss = settings.keyframeOnLoss
        options.holdBitrate = !settings.autoBitrate
        options.visibleLossOnly = settings.bool("ps_visible_loss")
        let buffer = settings.audioBufferFrames
        let hdr = supportsHDR
        let request = request(settings: settings, target: console.target, supportsHDR: hdr)
        var snapshot = settings.streamSettings
        snapshot.resolution = StreamResolution(width: request.width, height: request.height)
        snapshot.fps = request.fps
        snapshot.hdr = request.hdr
        snapshot.codec = request.codec == .h264 ? .h264 : .hevc
        return PlayStationStreamTarget(
            consoleID: record.id, name: record.name, host: record.address, console: console,
            request: request, stepDownRequest: Self.request(settings: settings, target: console.target, stepDown: true, supportsHDR: hdr),
            options: options,
            audioBuffer: (buffer.initial, buffer.maximum), microphone: settings.microphone,
            gyroAim: (settings.gyroAim, settings.gyroHorizontal, settings.gyroVertical),
            settings: snapshot, swapChannels: settings.bool("ps_swap_channels"),
            touchscreenTouchpad: settings.bool("ps_touchscreen_touchpad"), soundOnDevice: settings.bool("ps_sound_on_device"))
    }
}

/// The console circle's Connect: the PlayStation stream screen.
@MainActor struct NavigatorPlayStationLauncher: PlayStationLauncher {
    let navigator: Navigator
    func start(console: PSConsoleRecord) { navigator.push(.playStationStream(consoleID: console.id)) }
}

/// The stream menu's PlayStation actions on the running stream's steps.
@MainActor final class PlayStationActionsBridge: PlayStationStreamActions {
    weak var stream: PlayStationLiveStream?
    /// The running console model's settings (#180), set with the stream.
    var settings = PlayStationSettings()
    func restMode() async { await stream?.restMode() }
    var microphoneAvailable: Bool { stream?.microphoneAvailable ?? false }
    var microphoneMuted: Bool { stream?.microphoneMuted ?? true }
    func create() { stream?.tapCreate() }
    func setMicrophoneMuted(_ muted: Bool) { let s = stream; Task { await s?.setMicrophoneMuted(muted) } }
    func setGyroAim(_ mode: String) {
        stream?.setGyroAim(mode: mode, horizontal: settings.gyroHorizontal, vertical: settings.gyroVertical)
    }
    func park() { stream?.park() }
    func takeBack() { stream?.takeBack() }
}
