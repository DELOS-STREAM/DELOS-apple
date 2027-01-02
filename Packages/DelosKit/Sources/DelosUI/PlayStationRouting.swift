import DelosCore
import DelosData
import DelosMedia
import DelosPlayStation
import Foundation

/// What a session asks the console for, read again at every session (a reconnect, a handover): the size, codec and frame
/// rate the settings pick, and the bitrate and loss report of the network it starts on (PsConnection.request of DELOS for
/// Android: on a metered network at most `ps_metered_bitrate`, automatic or fixed by `ps_metered_auto_bitrate`).
struct PlayStationSessionPlan: Sendable {
    /// The request without its bitrate.
    let base: PSStreamRequest
    let autoBitrate: Bool
    let meteredAutoBitrate: Bool
    let bitrateKbps: Int
    let meteredBitrateKbps: Int
    let keyframeOnLoss: Bool
    let visibleLoss: Bool

    /// The request and the stream options for a session on a network [metered] or not.
    func session(metered: Bool) -> (request: PSStreamRequest, options: PSStream.Options) {
        let auto = PlayStationSettings.sessionAutoBitrate(auto: autoBitrate, meteredAuto: meteredAutoBitrate, metered: metered)
        let chosen = auto ? PlayStationSettings.autoCeilingKbps(height: base.height) : bitrateKbps
        var request = base
        request.bitrateKbps = PlayStationSettings.sessionBitrateKbps(chosen, metered: metered, meteredKbps: meteredBitrateKbps)
        var options = PSStream.Options()
        options.keyframeOnLoss = keyframeOnLoss
        options.holdBitrate = !auto
        options.visibleLossOnly = visibleLoss
        return (request, options)
    }
}

/// A PlayStation stream's target and settings, made once for its screen entry (the entry's focus model is new with every
/// stream): the root draws the stream's screen again with every change it observes, and a console settings store made each
/// time (it registers the console's defaults) took most of the main thread during a stream.
@MainActor final class StreamRouteCache {
    private weak var entry: FocusModel?
    private var value: (PlayStationStreamTarget, StreamSettings)?

    /// The value made for [entry], or [make]'s for a new entry; a new stream makes it again from the settings of then.
    func playStation(for entry: FocusModel, make: () -> (PlayStationStreamTarget, StreamSettings)?) -> (PlayStationStreamTarget, StreamSettings)? {
        if self.entry === entry, let value { return value }
        self.entry = entry
        value = make()
        return value
    }

    private var consoleValue: (ConsoleStreamTarget, StreamSettings)?
    /// The same for the stream of another console: its target, and the current profile's settings for ``StreamScreen/streamSettings(profile:console:)``.
    func console(for entry: FocusModel, hostID: String, actions: ShellActions, make: () -> ConsoleStreamTarget) -> (ConsoleStreamTarget, StreamSettings) {
        if self.entry === entry, let consoleValue { return consoleValue }
        self.entry = entry
        let target = make()
        let value = (target, actions.streamSettings(hostID: hostID, appID: 0))
        consoleValue = value
        return value
    }
}

/// Everything a PlayStation stream starts with: the console's address and keys and the request the PlayStation settings make
/// (PsConnection.request of DELOS for Android).
struct PlayStationStreamTarget {
    let consoleID: String
    let name: String
    /// The names PSN may know the console by (DELOS name, console nickname), for internet play.
    let names: [String]
    let host: String
    let console: PSRegisteredConsole
    /// The request on a network that is not metered (the launch card's figures).
    let request: PSStreamRequest
    let plan: PlayStationSessionPlan
    /// `ps_internet_handover`: a home stream may go on over internet play when Wi-Fi drops.
    let internetHandover: Bool
    let audioBuffer: (start: Int, max: Int)
    /// The setting, while the system permits it: without it the stream keeps the playback session and opens no microphone.
    let microphone: Bool
    let gyroAim: (mode: String, horizontal: Int, vertical: Int)
    let settings: StreamSettings
    let swapChannels: Bool
    let touchscreenTouchpad: Bool
    /// `ps_sound_on_device`: the stream's sound leaves a plugged-in DualSense for the device (PsPrefs.kt:74-75).
    let soundOnDevice: Bool

    private static let resolutions = [(640, 360), (960, 540), (1280, 720), (1920, 1080)]

    /// The size a stream asks for when the settings pick [height] lines: at most 1080p on a PS5 and 720p on a PS4. The
    /// player's choice on every route and network: never lowered automatically (owner, 2026-12-12; PsConnection.streamSize).
    static func streamSize(height: Int, ps5: Bool) -> (width: Int, height: Int) {
        let size = resolutions.last { $0.1 <= height } ?? resolutions[0]
        let maxHeight = ps5 ? 1080 : 720
        return size.1 > maxHeight ? resolutions.last { $0.1 <= maxHeight }! : size
    }

    /// The request from the settings on a network that is not metered: the largest size not above the chosen height,
    /// H.264 when chosen or on a PS4, else HEVC with or without HDR; automatic bitrate takes the ceiling of the size
    /// (PsConnection.request). HDR only where the device shows and decodes it (``supportsHDR``): Android hides the switch
    /// there (SettingsCapabilities.kt:135, PsSettingsScreen.kt:221), so its stored value never asks the console for HDR on an
    /// SDR screen, as a PC stream's (`StreamPlan`) does not.
    @MainActor static func request(settings: PlayStationSettings, target: PSTarget, supportsHDR: Bool) -> PSStreamRequest {
        plan(settings: settings, target: target, supportsHDR: supportsHDR).session(metered: false).request
    }

    @MainActor static func plan(settings: PlayStationSettings, target: PSTarget, supportsHDR: Bool) -> PlayStationSessionPlan {
        let (w, h) = streamSize(height: settings.height, ps5: target.isPS5)
        let codec: PSCodec = settings.codec == "neverh265" || !target.isPS5 ? .h264 : settings.hdr && supportsHDR ? .hevcHDR : .hevc
        return PlayStationSessionPlan(
            base: PSStreamRequest(width: w, height: h, fps: settings.framesPerSecond >= 60 ? 60 : 30, bitrateKbps: 0, codec: codec),
            autoBitrate: settings.autoBitrate, meteredAutoBitrate: settings.meteredAutoBitrate, bitrateKbps: settings.bitrateKbps,
            meteredBitrateKbps: settings.meteredBitrateKbps, keyframeOnLoss: settings.keyframeOnLoss, visibleLoss: settings.bool("ps_visible_loss"))
    }

    /// HDR needs an HDR10 display and a hardware HEVC Main10 decoder (``StreamDevice/supportsHDR``; a console sends HDR as
    /// HEVC Main10 only).
    @MainActor static var supportsHDR: Bool { HDRDisplay.isSupported && DecoderSupport.device.contains(.hevcMain10) }

    @MainActor static func make(record: PSConsoleRecord, store: PSConsoleStore, settings: PlayStationSettings) -> PlayStationStreamTarget? {
        guard let console = try? store.registration(for: record) else { return nil }
        return make(record: record, console: console, settings: settings)
    }

    @MainActor static func make(record: PSConsoleRecord, console: PSRegisteredConsole, settings: PlayStationSettings,
                                microphone: MicrophonePermission = .system) -> PlayStationStreamTarget {
        let permitted = microphone.isGranted()
        if settings.microphone, !permitted { DiagLog.i("PlayStation", "microphone on in the settings but not permitted") }
        let buffer = settings.audioBufferFrames
        let plan = plan(settings: settings, target: console.target, supportsHDR: supportsHDR)
        let request = plan.session(metered: false).request
        var snapshot = settings.streamSettings
        snapshot.resolution = StreamResolution(width: request.width, height: request.height)
        snapshot.fps = request.fps
        snapshot.hdr = request.hdr
        snapshot.codec = request.codec == .h264 ? .h264 : .hevc
        return PlayStationStreamTarget(
            consoleID: record.id, name: record.name, names: [record.name, record.nickname ?? ""].filter { !$0.isEmpty },
            host: record.address, console: console, request: request, plan: plan, internetHandover: settings.internetHandover,
            audioBuffer: (buffer.initial, buffer.maximum), microphone: settings.microphoneOn(permitted: permitted),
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
    func restMode() async -> Bool { await stream?.restMode(); return true }
    var microphoneAvailable: Bool { stream?.microphoneAvailable ?? false }
    var microphoneMuted: Bool { stream?.microphoneMuted ?? true }
    func create() { stream?.tapCreate() }
    func setMicrophoneMuted(_ muted: Bool) { let s = stream; Task { await s?.setMicrophoneMuted(muted) } }
    func setGyroAim(_ mode: String) {
        stream?.setGyroAim(mode: mode, horizontal: settings.gyroHorizontal, vertical: settings.gyroVertical)
    }
    func park() { stream?.park() }
    func takeBack(_ streams: @escaping @MainActor () -> Void) { stream?.takeBack(streams) }
}
