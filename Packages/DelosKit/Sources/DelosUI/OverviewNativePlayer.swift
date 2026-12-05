import AVFoundation
import CoreImage
import DelosCore
import DelosData
import SwiftUI
import UniformTypeIdentifiers

/// A Steam movie in AVPlayer for ``OverviewVideo``: one player item at a time, its state reported every 250 ms and on each
/// change of the player's or the item's status, the first frame on screen reported from the layer, and DELOS's commands.
/// A load that fails or does not get ready within 15 s is the video's error. Everything goes once the viewer browses
/// away or closes (``invalidate()``): the player pauses and drops its item.
///
/// The quality is ``TrailerQuality``'s (Android `OverviewNativeVideo.android.kt`): Steam's HLS master playlist is read
/// first (``TrailerVariants``) and the best variant plays; a stall steps down exactly one variant at the position the
/// trailer is at, never back up. AVPlayer cannot be pinned to a variant of a master playlist, so each item is a master
/// playlist listing only one variant (``HLSVariants/Choice/master``), served by ``TrailerMasterLoader``.
@MainActor
final class OverviewNativePlayback {
    let player: AVPlayer
    private weak var video: OverviewVideo?
    private let generation: Int
    private var observations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private var timeObserver: Any?
    private var endObserver: (any NSObjectProtocol)?
    private var watchdog: Task<Void, Never>?
    private var load: Task<Void, Never>?
    private weak var layer: AVPlayerLayer?
    private var ended = false
    private var invalidated = false
    /// DELOS wants the trailer to play (``setPlaying(_:)``).
    private var wanted = false
    #if os(iOS) || os(tvOS)
    private var previousAudio: (category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions)?
    #endif
    private var output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
    private nonisolated static let imageContext = CIContext()
    private static let tag = "OverviewNativePlayer"

    private let quality = TrailerQuality()
    /// The trailer's qualities, best first; empty until the master playlist is read.
    private var ladder: [HLSVariants.Choice] = []
    /// The current item's master playlist (the asset's resource loader holds its delegate weakly).
    private var loader: TrailerMasterLoader?
    /// A step down is under way: the position the next variant plays on from; nil otherwise.
    private var stepTarget: CMTime?
    /// The step's item until it is ready and seeked to ``stepTarget``.
    private var stepItem: AVPlayerItem?
    /// The last frame of the variant before a step, over the picture until the next variant shows its own.
    private var cover: CALayer?

    init(url: URL, video: OverviewVideo) {
        self.video = video
        generation = video.generation
        player = AVPlayer()
        player.isMuted = video.muted || OverviewVideo.startsMuted
        player.volume = Float(video.volume / 100)
        #if os(iOS) || os(tvOS)
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        #endif
        let changed: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.refresh() } }
        observations = [player.observe(\.timeControlStatus) { _, _ in changed() }]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.current, self.player.currentItem?.status != .readyToPlay else { return }
            self.fail()
        }
        if TrailerVariants.readsPlaylist(url) {
            load = Task { @MainActor [weak self] in
                do {
                    let ladder = try await TrailerVariants.ladder(stream: url)
                    guard let self, !self.invalidated else { return }
                    self.start(ladder)
                } catch {
                    guard !Task.isCancelled, let self, self.current else { return }
                    self.fail()
                }
            }
        } else {
            start([.alone(url)])
        }
    }

    private var current: Bool { !invalidated && video?.generation == generation }

    /// The trailer's qualities are known: the best plays.
    private func start(_ ladder: [HLSVariants.Choice]) {
        self.ladder = ladder
        quality.rungs = ladder.count
        install(item(ladder[0]))
        if wanted { player.play() }
    }

    /// The player item of quality [choice]: its own master playlist through ``TrailerMasterLoader``, else its file.
    private func item(_ choice: HLSVariants.Choice) -> AVPlayerItem {
        guard let master = choice.master else {
            loader = nil
            return AVPlayerItem(url: choice.video)
        }
        let loader = TrailerMasterLoader(playlist: Data(master.utf8))
        let asset = AVURLAsset(url: TrailerMasterLoader.url)
        asset.resourceLoader.setDelegate(loader, queue: TrailerMasterLoader.queue)
        self.loader = loader
        return AVPlayerItem(asset: asset)
    }

    /// [item] becomes the player's, with its video output, status and end observers.
    private func install(_ item: AVPlayerItem) {
        itemObservations.forEach { $0.invalidate() }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let changed: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.refresh() } }
        itemObservations = [item.observe(\.status) { _, _ in changed() }]
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ended = true
                self?.restoreAudio()
                self?.refresh()
            }
        }
        player.replaceCurrentItem(with: item)
    }

    /// Shows the player in [layer] and tells the video it is ready for commands.
    func attach(_ layer: AVPlayerLayer) {
        guard current, let video else { return }
        self.layer = layer
        layer.player = player
        observations.append(layer.observe(\.isReadyForDisplay) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in
                guard let self, self.current else { return }
                self.video?.firstFrame()
                if self.stepTarget == nil { self.uncover() }
            }
        })
        video.attach(self, generation: generation)
        refresh()
    }

    /// Plays or pauses; at the end, plays from the start. The player's status change reports the new state.
    func setPlaying(_ on: Bool) {
        guard !invalidated else { return }
        wanted = on
        if on {
            if ended {
                ended = false
                player.seek(to: .zero)
                quality.restart()
            }
            activateAudio()
            player.play()
        } else {
            player.pause()
        }
    }

    func seek(by seconds: Double) { seek(to: (stepTarget ?? player.currentTime()).seconds + seconds) }

    func seek(to seconds: Double) {
        guard !invalidated, let item = player.currentItem else { return }
        let end = item.duration.seconds
        let target = CMTime(seconds: max(0, end.isFinite ? min(seconds, end) : seconds), preferredTimescale: 600)
        ended = false
        quality.restart()
        if stepItem != nil {
            // The step's item is not ready yet: it plays on from here instead
            stepTarget = target
        } else {
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        refresh()
    }

    func setMuted(_ muted: Bool) {
        player.isMuted = muted
        refresh()
    }

    /// [value]: 0…1; above 0 the sound comes on.
    func setVolume(_ value: Double) {
        player.volume = Float(min(max(value, 0), 1))
        if value > 0 { player.isMuted = false }
        refresh()
    }
    /// Copies a single decoded frame only when browsing away, never on playback ticks.
    func snapshot() async -> CGImage? {
        guard current, let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) else { return nil }
        // The retained decoded buffer crosses only into the render task; AVPlayer stays on the main actor.
        nonisolated(unsafe) let held = buffer
        return await Task.detached(priority: .userInitiated) {
            let image = CIImage(cvPixelBuffer: held)
            return Self.imageContext.createCGImage(image, from: image.extent)
        }.value
    }

    /// The player pauses and lets its item go; nothing is reported from now on.
    func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        watchdog?.cancel()
        load?.cancel()
        observations.forEach { $0.invalidate() }
        observations = []
        itemObservations.forEach { $0.invalidate() }
        itemObservations = []
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.pause()
        restoreAudio()
        player.replaceCurrentItem(with: nil)
        uncover()
        layer?.player = nil
        if let video { video.detach(self) }
    }

    /// The player's state (1 playing, 3 buffering, 2 paused, 0 ended), its time, length, the share
    /// loaded ahead of the start, the sound; a stall steps the video down.
    private func refresh() {
        guard current, let video, let item = player.currentItem else { return }
        if item.status == .failed {
            fail()
            return
        }
        if let stepTarget, item === stepItem, item.status == .readyToPlay {
            stepItem = nil
            player.seek(to: stepTarget, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in self?.stepped() }
            }
        }
        let time = (stepTarget ?? player.currentTime()).seconds
        let duration = item.duration.seconds.isFinite ? item.duration.seconds : 0
        let status = player.timeControlStatus
        let state = switch status {
        case .playing: 1
        case .waitingToPlayAtSpecifiedRate: 3
        default: ended ? 0 : 2
        }
        let buffered = item.loadedTimeRanges.map(\.timeRangeValue).filter { $0.start.seconds <= time + 1 }.map(\.end.seconds).max() ?? 0
        video.report(state: state, time: time.isFinite ? time : 0, duration: duration, muted: player.isMuted,
                     loaded: duration > 0 ? buffered / duration : 0, volume: Double(player.volume) * 100)
        guard stepTarget == nil else { return }
        let ahead = buffered - time
        let stalled = quality.update(
            playing: wanted && status == .playing,
            buffering: wanted && status == .waitingToPlayAtSpecifiedRate && player.reasonForWaitingToPlay == .toMinimizeStalls,
            aheadMs: ahead.isFinite ? Int64(ahead * 1000) : 0,
            loadedToEnd: duration > 0 && buffered >= duration
        )
        if stalled { stepDown() }
    }

    /// The trailer stalled: the next lower variant plays on from the position, the last frame covering the switch.
    private func stepDown() {
        guard ladder.indices.contains(quality.rung) else { return }
        let choice = ladder[quality.rung]
        DiagLog.i(Self.tag, "Steam trailer stalled; stepping down to \(choice.width)x\(choice.height) \(choice.bandwidth) b/s") // l10n-ignore
        stepTarget = player.currentTime()
        coverWithFrame()
        let item = item(choice)
        stepItem = item
        install(item)
        if wanted { player.play() }
    }

    /// The step's item plays from the position: the cover goes once it shows its own picture.
    private func stepped() {
        stepTarget = nil
        if layer?.isReadyForDisplay == true { uncover() }
        refresh()
    }

    /// The frame on screen as a layer over the picture. Rendered here, not in a task: the old item is replaced next, and a
    /// stall is rare (at most one per variant).
    private func coverWithFrame() {
        guard let layer, cover == nil,
              let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let frame = Self.imageContext.createCGImage(image, from: image.extent) else { return }
        let cover = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.contents = frame
        cover.contentsGravity = .resizeAspect
        cover.frame = layer.bounds
        #if os(macOS)
        cover.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        #endif
        layer.addSublayer(cover)
        CATransaction.commit()
        self.cover = cover
    }

    private func uncover() {
        guard let cover else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.removeFromSuperlayer()
        CATransaction.commit()
        self.cover = nil
    }

    /// The movie cannot load: the player goes first, so the video's error does not reach back into it.
    private func fail() {
        let video = video
        invalidate()
        video?.fail(-1)
    }

    /// The trailer's sound plays like a video's: the playback category (also with the silent switch on), unless the
    /// session already has it (a stream's, the interface sounds').
    private func activateAudio() {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        if previousAudio == nil {
            previousAudio = (session.category, session.mode, session.categoryOptions)
        }
        AudioSessionChanges.during {
            if session.category != .playback { try? session.setCategory(.playback, mode: .moviePlayback) }
            try? session.setActive(true)
        }
        #endif
    }

    private func restoreAudio() {
        #if os(iOS) || os(tvOS)
        guard let previousAudio else { return }
        self.previousAudio = nil
        AudioSessionChanges.during {
            try? AVAudioSession.sharedInstance().setCategory(previousAudio.category, mode: previousAudio.mode, options: previousAudio.options)
        }
        #endif
    }
}

/// One trailer quality's master playlist for AVPlayer, which cannot be pinned to a variant of Steam's own
/// (`preferredPeakBitRate` and `preferredMaximumResolution` are only ceilings): the asset's URL has a scheme of DELOS's,
/// so this answers that one request with ``HLSVariants/Choice/master``. Its URIs are absolute `https`, so AVPlayer loads
/// the media playlists and segments from Steam itself.
final class TrailerMasterLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    static let url = URL(string: "delos-trailer://steam/master.m3u8")!
    static let queue = DispatchQueue(label: "delos.trailer-master")
    let playlist: Data

    init(playlist: Data) { self.playlist = playlist }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard loadingRequest.request.url == Self.url else { return false }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = UTType.m3uPlaylist.identifier
            info.contentLength = Int64(playlist.count)
            info.isByteRangeAccessSupported = false
        }
        if let request = loadingRequest.dataRequest {
            let start = min(Int(request.requestedOffset), playlist.count)
            let end = request.requestsAllDataToEndOfResource ? playlist.count : min(playlist.count, start + request.requestedLength)
            request.respond(with: playlist.subdata(in: start..<end))
        }
        loadingRequest.finishLoading()
        return true
    }
}

/// The view of a Steam movie: an `AVPlayerLayer` that letterboxes the video on black, takes no input (the viewer's tap
/// layer and dock drive it) and is in the normal view hierarchy, so the dock's glass blurs the moving picture under it.
@MainActor
struct OverviewNativePlayer {
    let url: URL
    let video: OverviewVideo

    func makeCoordinator() -> OverviewNativePlayback { OverviewNativePlayback(url: url, video: video) }
}

#if os(iOS) || os(tvOS)
final class OverviewPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

extension OverviewNativePlayer: UIViewRepresentable {
    func makeUIView(context: Context) -> OverviewPlayerView {
        let view = OverviewPlayerView()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.playerLayer.videoGravity = .resizeAspect
        context.coordinator.attach(view.playerLayer)
        return view
    }
    func updateUIView(_ view: OverviewPlayerView, context: Context) {}
    static func dismantleUIView(_ view: OverviewPlayerView, coordinator: OverviewNativePlayback) { coordinator.invalidate() }
}
#else
final class OverviewPlayerView: NSView {
    let playerLayer = AVPlayerLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = playerLayer
        wantsLayer = true
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension OverviewNativePlayer: NSViewRepresentable {
    func makeNSView(context: Context) -> OverviewPlayerView {
        let view = OverviewPlayerView()
        context.coordinator.attach(view.playerLayer)
        return view
    }
    func updateNSView(_ view: OverviewPlayerView, context: Context) {}
    static func dismantleNSView(_ view: OverviewPlayerView, coordinator: OverviewNativePlayback) { coordinator.invalidate() }
}
#endif
