#if DELOS_XBOX
import DelosMedia
import Foundation

extension XboxConnection {
    /// The connection to `target` with the signed-in account and the app's own decoder and sound (`XboxConnection.open` of DELOS for Android), and
    /// where the statistics overlay reads. `mode`: the picture this device may get; `renderer`: what shows it; `managesAudioSession`: false where
    /// the caller sets the audio session itself.
    package static func open(_ target: XboxTarget, mode: XboxVideoMode, metered: Bool, renderer: any VideoRenderer, managesAudioSession: Bool,
                             avoidsDualSenseOutput: Bool = false, listener: any XboxConnectionListener) -> (connection: XboxConnection, readings: StreamStatisticsSource) {
        let service = XboxService.shared
        let prefs = XboxPrefs.prefs()
        let watchdog = WatchdogVideoRenderer(renderer: renderer)
        let video = VideoOutput(renderer: watchdog, supportedFormats: .h264)
        video.configure(bitrateKbps: XboxStreamSettings.of(prefs, metered: metered).bitsPerSecond / 1000)
        let audio = AudioOutput(managesAudioSession: managesAudioSession, avoidsDualSenseOutput: avoidsDualSenseOutput)
        audio.whenNetworkPauses { [weak listener] in listener?.networkPauses() }
        let counters = XboxCounters { await renderer.cumulativeCounters() }
        let parts = Parts(http: service.http, tokens: { service.tokens }, store: service.store, clock: SystemXboxClock(), log: service.log,
                          transports: NativeXboxTransport.factory, decoder: XboxVideoOutput(video), speaker: XboxAudioOutput(audio: audio),
                          counters: { counters.read() }, sessionLeft: { XboxLeftSessions.endLater(service) })
        let connection = XboxConnection(target, mode: mode, prefs: prefs, metered: metered, parts: parts, listener: listener)
        let readings = StreamStatisticsSource(video: video.statistics, renderer: renderer, watchdog: watchdog,
                                              roundTrip: { [weak connection] in connection?.estimatedRoundTrip },
                                              console: { [weak connection] in connection?.statistics }, audio: { [weak audio] in audio?.playbackState })
        return (connection, readings)
    }
}
#endif
