import Foundation
import SwiftUI

/// The viewer's video player as DELOS sees it, AVPlayer for a Steam movie: the shown video's state as the player reports
/// it (every 250 ms and on each change) and the commands DELOS's controls send to it.
@MainActor
@Observable
final class OverviewVideo {
    /// The video the player plays; nil: no player.
    private(set) var videoID: String?
    /// The player's state: -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering.
    private(set) var state = -1
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var muted = false
    /// The share of the video the player has loaded, 0…1.
    private(set) var loaded = 0.0
    /// The player's volume, 0…100.
    private(set) var volume = 100.0
    /// The player shows its first frame: the video shows instead of the thumbnail.
    private(set) var started = false
    /// The player's error code (-1: it did not load).
    private(set) var error: Int?
    /// The native player of a Steam movie; nil while there is none.
    @ObservationIgnored private(set) var native: OverviewNativePlayback?
    let controls = OverviewViewerControls()
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var active = true
    @ObservationIgnored private var wantsPlayback = true
    /// One still of the outgoing player; playback itself is released before the browse starts.
    struct BrowseFrame {
        let image: CGImage
        let direction: Double
        let serial: Int
    }
    var browseFrame: BrowseFrame?
    @ObservationIgnored var snapshot: (@MainActor () async -> CGImage?)?
    @ObservationIgnored var browseTask: Task<Void, Never>?
    @ObservationIgnored var reducedBrowse = false
    @ObservationIgnored var slideCommitting = false

    /// Revokes pending autoplay as well as current playback. Foregrounding alone does not restart a paused trailer.
    func setActive(_ value: Bool) {
        active = value
        if !value {
            wantsPlayback = false
            state = 2
        }
        applyPlayback()
    }

    private func applyPlayback() {
        native?.setPlaying(active && wantsPlayback)
    }

    /// The native player for the current video is ready: it takes the commands and starts when playback is allowed.
    func attach(_ player: OverviewNativePlayback, generation: Int) {
        guard generation == self.generation, error == nil else { return }
        native = player
        snapshot = { [weak player] in await player?.snapshot() }
        applyPlayback()
    }

    /// The native player [player] went away (its view was dismantled).
    func detach(_ player: OverviewNativePlayback) {
        if native === player { native = nil; snapshot = nil }
    }

    var playing: Bool { state == 1 || state == 3 }

    /// DEBUG only: `-DelosMuteMedia YES` starts every trailer muted, so a simulator stays silent.
    static var startsMuted: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "DelosMuteMedia")
        #else
        false
        #endif
    }

    /// `m:ss`, `h:mm:ss` from an hour.
    nonisolated static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = s / 3600, m = s / 60 % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// A fresh state for the player of [videoID] (nil: the player goes away).
    func reset(_ videoID: String?) {
        generation += 1
        self.videoID = videoID
        state = -1
        time = 0
        duration = 0
        muted = false
        loaded = 0
        volume = 100
        started = false
        error = nil
        snapshot = nil
        native?.invalidate()
        native = nil
        wantsPlayback = active
    }

    /// A status of AVPlayer: the values it has. The player counts as started once its first frame is on screen
    /// (``firstFrame()``).
    func report(state newState: Int?, time newTime: Double?, duration newDuration: Double?, muted newMuted: Bool?,
                loaded newLoaded: Double?, volume newVolume: Double?) {
        if let value = newState, value != state { state = value }
        if !active || !wantsPlayback {
            if state == 1 || state == 3 { applyPlayback() }
            state = 2
        }
        if let value = newTime, value != time { time = value }
        if let value = newDuration, value != duration { duration = value }
        if let value = newMuted, value != muted { muted = value }
        if let value = newLoaded, value != loaded { loaded = min(max(value, 0), 1) }
        if let value = newVolume, value != volume { volume = min(max(value, 0), 100) }
    }

    /// The native player shows its first frame: the sharp video replaces the blurred thumbnail.
    func firstFrame() {
        if !started { started = true }
    }

    /// The player cannot play the video: the error shows instead of it.
    func fail(_ code: Int) {
        guard error == nil, videoID != nil else { return }
        pause()
        error = code
        native?.invalidate()
        native = nil
    }

    /// A: play or pause; at the end, from the start again.
    func toggle() {
        guard active, error == nil else { return }
        wantsPlayback = !playing
        native?.setPlaying(wantsPlayback)
    }

    func pause() {
        wantsPlayback = false
        state = 2
        applyPlayback()
    }

    func seek(by seconds: Double) {
        if let native, error == nil { native.seek(by: seconds) }
    }

    func seek(to fraction: Double) {
        let f = min(max(fraction, 0), 1)
        if let native, error == nil { native.seek(to: f * duration) }
    }

    func toggleMute() {
        if let native, error == nil { native.setMuted(!muted) }
    }

    /// Sets the volume to [value] (0…100); a volume above 0 turns the sound on.
    func setVolume(_ value: Double) {
        let v = min(max(value.rounded(), 0), 100)
        guard error == nil, let native else { return }
        volume = v
        native.setVolume(v / 100)
    }
}

/// In place of a Steam movie AVPlayer could not load: the thumbnail dimmed, a warning and why.
struct OverviewVideoError: View {
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
            VStack(spacing: stage.px(14)) {
                SymbolView(symbol: Symbols.warning, size: 56, color: RGBA(red: 1, green: 1, blue: 1))
                Text(L("overview_video_unavailable")).font(DelosFonts.unbounded(stage.tpx(28), .semibold)).foregroundStyle(.white)
                Text(L("overview_video_failed_steam"))
                    .font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(.white.opacity(0.8))
            }
            .multilineTextAlignment(.center)
            .padding(stage.px(60))
        }
    }
}
