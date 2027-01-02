import CoreMedia
import CoreVideo
import Foundation
import Metal
import QuartzCore
import Synchronization

/// One refresh of the display, as the display link reports it.
struct RefreshTick: @unchecked Sendable {
    /// The display link's estimated presentation time (seconds on the host clock), not an observed presentation.
    var presentation: Double
    /// Seconds from one refresh to the next.
    var refresh: Double
    /// The layer's drawable for this refresh; nil draws into the video layer (``sink``) or an offscreen texture (tests).
    var drawable: (any CAMetalDrawable)?
    /// The CPU deadline for encoding and requesting presentation; GPU work may finish later.
    var deadline: Double?
    /// Apple TV's output: the system's video layer instead of a drawable (``VideoLayerSink``).
    var sink: VideoLayerSink? = nil

    /// The refresh draws for a display (a drawable or the video layer), not offscreen.
    var onOutput: Bool { drawable != nil || sink != nil }

    /// The size of what the refresh draws into on a display; nil offscreen.
    var outputSize: (width: Int, height: Int)? {
        if let drawable { return (drawable.texture.width, drawable.texture.height) }
        return sink?.pixelSize
    }
}

/// The two display-link deadlines are different: `targetTimestamp` is for CPU submission, while the GPU can run
/// until the estimated presentation time. In particular, GPU completion after the first is not itself a missed frame.
struct FrameDrawingTiming: Sendable {
    var callback: Double
    var presentation: Double
    var submissionDeadline: Double?

    func submittedLate(at time: Double) -> Bool { submissionDeadline.map { time > $0 } ?? false }
    func gpuFinishedLate(at time: Double) -> Bool { time > presentation }
}

/// Accounts for completed presentation feedback, independently of selecting or submitting a frame. A ticket resolves
/// once, even if a GPU error and a skipped-drawable callback both report it. Animation/resize redraws have no ticket.
struct FramePresentationLedger {
    struct Pending: Sendable {
        var ticket: Int
        var sequence: Int
        var due: Double
        var decodedAt: Double
        var generated = false
    }

    static let maximumInFlight = 2
    private(set) var inFlight = 0
    private(set) var shown = 0
    private(set) var dropped = 0
    private(set) var accumulatedDelay = 0.0
    private(set) var generated = 0
    private var nextTicket = 0
    private var pending: [Pending] = []

    init() { pending.reserveCapacity(3) }

    var canDraw: Bool { inFlight < Self.maximumInFlight }

    mutating func submitted(sequence: Int, due: Double?, decodedAt: Double, generated: Bool = false) -> Int? {
        inFlight += 1
        guard let due else { return nil }
        let ticket = nextTicket
        nextTicket += 1
        pending.append(Pending(ticket: ticket, sequence: sequence, due: due, decodedAt: decodedAt, generated: generated))
        return ticket
    }

    mutating func gpuCompleted(ticket: Int?, succeeded: Bool) {
        inFlight = max(0, inFlight - 1)
        if !succeeded, let ticket { _ = complete(ticket: ticket, at: nil) }
    }

    /// A positive system timestamp confirms a new picture; zero/nil means it was skipped or drawing failed.
    @discardableResult
    mutating func complete(ticket: Int, at time: Double?) -> Pending? {
        guard let index = pending.firstIndex(where: { $0.ticket == ticket }) else { return nil }
        let frame = pending.remove(at: index)
        guard let time, time > 0 else {
            dropped += 1
            return nil
        }
        shown += 1
        if frame.generated { generated += 1 }
        accumulatedDelay += max(0, time - frame.due)
        return frame
    }

    mutating func failedToEncode(newFrame: Bool) {
        if newFrame { dropped += 1 }
    }

    /// Old feedback cannot change the new stream's windows. GPU work is still in flight until its completion callback.
    mutating func flush() { pending.removeAll(keepingCapacity: true) }
}

/// The Metal renderer without the layer and the display link: decodes (``VideoDecoder``), keeps the decoded pictures in a
/// ``FrameQueue`` timed by ``FramePacer``, and at each refresh draws the frame the queue hands out (``MetalFrameDrawer``,
/// through the upscaler when it is on) and presents the drawable. `MetalRenderer` connects it to a `CAMetalLayer` and a
/// `CAMetalDisplayLink`; the replay tests connect it to a virtual clock and virtual refreshes.
///
/// At most two drawings' GPU work is in flight. A busy refresh leaves frames in the bounded queue rather than taking
/// and replacing them outside it. GPU completion releases this limit; selecting or scheduling a drawable does not
/// count as showing a picture. Whether the drawing keeps its frame budget is measured in one-second windows per combination
/// of settings (``FrameBudget``) and stored when the stream ends; nothing is shown or changed during the stream.
/// A streak of 60 failed drawings switches the upscaler off for the stream (the picture is then drawn directly).
///
/// Three threads meet here: the core's video thread (`enqueue`, which hands the frame to the decoder's own thread), the
/// decoder's or VideoToolbox's (decoded pictures) and the display link's (`tick`); the queue and the counters are behind
/// one lock that is held for a few assignments only.
final class MetalPipeline: @unchecked Sendable {
    typealias Clock = @Sendable () -> Double

    /// A new picture confirmed by the display (or a completed offscreen drawing at its modeled refresh in tests).
    struct PresentedFrame: Sendable, Equatable {
        /// Number of the picture among those the renderer decoded, from 0.
        var sequence: Int
        /// The time the pacer gave the frame.
        var due: Double
        /// The refresh it was shown at.
        var presentation: Double
    }

    /// About a second of frames: a replaced surface recovers within it, a broken upscaler never does (Android
    /// `MAX_CONSECUTIVE_DRAW_FAILURES`).
    static let maximumUpscalerFailures = 60

    private struct State {
        var queue: FrameQueue<NumberedFrame>
        var accepting = true
        var decoded = 0
        var decodeSeconds = 0.0
        var lastFrame: NumberedFrame?
        var lastDrawnSize = (width: 0, height: 0)
        var lastConversion: ColorConversion?
        var lastHDRInfo: HDRPictureInfo?
        var awaitingKeyFrame = true
        var lateRefreshes = 0
        /// The launch scene's arrival while it runs.
        var arrival: ArrivalRun?
        /// The picture on screen was drawn with an arrival pose (so it must be drawn again once the arrival ends).
        var posedOnScreen = false
        var scaleMode: VideoScaleMode
        var scaleModeRedraw = false
        var ambient = AmbientSettings()
        /// Ambient mode changed: the last picture is drawn again even without a new frame (a paused game).
        var ambientRedraw = false
        /// Ambient mode's letterbox trim is easing: the last picture is drawn again until it settles.
        var ambientMoving = false
        /// Reduced motion: the letterbox trim jumps.
        var reducedMotion = false
        var upscaler: UpscalerSettings
        /// DELOS Pearl's bit-rate input of the stream (``VideoOutput`` measures it); nil before a stream sets it up.
        var pearlQuality: PearlQuality?
        var frameGeneration = FrameGenerationSettings()
        /// DELOS Tide's plan: which refresh shows which frame between the two newest pictures.
        var tide = TidePlan()
        /// How many refreshes DELOS Tide's anchor waits, from the GPU time of the pictures before.
        var anchorPacer = TideAnchorPacer()
        var generationRedraw = false
        /// The newest picture came again with a changed detail (``FramePictureCadence/Kind/update``): it is drawn once no step of
        /// DELOS Tide is left (DelosOutput.java:962).
        var updateRedraw = false
        /// The upscaler's settings changed: the last picture is drawn again even without a new frame (a paused game).
        var upscalerRedraw = false
        /// A picture waits for a drawable of its colours (``MetalPipeline/waitsForFormat(_:_:waited:)``), and the refreshes so far.
        var formatRedraw = false
        var formatWaits = 0
        /// DELOS Tide was set while the stream runs: the drawer's own frames are forgotten before the first drawing
        /// planned with the new settings (``MetalPipeline/setFrameGeneration(_:)``).
        var generationReset = false
        /// The upscaler broke on this stream: frames are drawn directly until the stream ends.
        var upscalerFailed = false
        var upscalerFailures = 0
        /// The picture on screen came from the upscaler, and how.
        var upscaledOnScreen: UpscaleReport?
        var presentation = FramePresentationLedger()
        /// The frame budget's current window, the stream's tally and DELOS Tide's late steps at the last window (``FrameBudget``).
        var budget = FrameBudgetMeter()
        var budgetTally = FrameBudgetTally()
        var budgetTideLate = 0
        /// The frame rate the settings ask for, the frame budget's combination (Android `prefs.fps`).
        var budgetFPS = 60.0
        /// Refreshes that drew nothing because two drawings' GPU work was still running while a frame waited.
        var gpuBusySkipped = 0
        /// The GPU time of DELOS Tide's generated drawings in this statistics window, seconds, and their count (the overlay's
        /// Frame generation reading, Android `SharpenMeter.generationMs`).
        var generation = (seconds: 0.0, count: 0)
        /// Smoothed GPU time per upscaled frame, milliseconds (Android `getGpuTimeMs`).
        var upscalerMilliseconds = 0.0
        var sharpen = SharpenMeter()
        var frameTimes = FrameTimes()
        /// Decoded to presented on the display (Android's avail->present, "Render latency").
        var renderLatency = StageWindow()
        /// The total latency's client part (``ClientTime``), and the newest picture it counted: a picture counts once.
        var client = ClientTime()
        var clientSequence = -1
        var vrr = false
        /// Phase lock and the late latch: the refresh whose drawing waits for the next frame, until its latest drawing
        /// time.
        var parked: ParkedRefresh?
        /// Phase lock and the late latch: the CPU's time to encode a drawing and the GPU's to run it, seconds, over the
        /// last frames.
        var encodeTimes = RunningPercentile(capacity: 120, fraction: 0.99)
        var gpuTimes = RunningPercentile(capacity: 120, fraction: 0.99)

        /// Phase lock: the last moment a frame that arrives now can still be drawn for `tick`, from `now` (its callback):
        /// the display link's CPU deadline and the presentation time less the GPU's time, less the encoding, 99th
        /// percentiles each, and never past the next callback. Without a deadline or before any drawing: `now`.
        func latestDrawing(for tick: RefreshTick, now: Double) -> Double {
            guard let deadline = tick.deadline, let encode = encodeTimes.value, let gpu = gpuTimes.value else { return now }
            let latest = min(deadline, tick.presentation - gpu) - encode - MetalPipeline.drawingGuard
            return max(now, min(latest, now + tick.refresh - MetalPipeline.drawingGuard))
        }

        /// Phase lock: the waiting refresh ends without a new picture. Returns its throughput record and the refresh
        /// itself: the caller drops it (and its drawable) after leaving the state lock. Releasing a drawable takes the
        /// layer's lock, which Core Animation holds while it calls the presented handler that takes the state lock.
        mutating func expireParked() -> (refresh: StreamPerf.Refresh, released: ParkedRefresh)? {
            guard let parked else { return nil }
            self.parked = nil
            let repeats = queue.counters.repeatedRefreshes
            queue.idle(at: parked.tick.presentation)
            var refresh = parked.refresh
            refresh.repeated = queue.counters.repeatedRefreshes > repeats
            return (refresh, parked)
        }

        /// Frame generation: the refresh shows a step of DELOS Tide rather than wait for the next real picture.
        func showsGeneratedStep(at tick: RefreshTick) -> Bool {
            frameGeneration.enabled && lastFrame != nil && tide.stepDue(at: tick.presentation, refresh: tick.refresh)
        }

        /// The arrival's pose for a refresh at `time`, nil when the picture is drawn plainly; an arrival that is complete
        /// at `time` ends here.
        mutating func arrivalPose(at time: Double) -> ArrivalPose? {
            guard let run = arrival else { return nil }
            let opening = run.opening(at: time)
            if opening >= 1 {
                arrival = nil
                return nil
            }
            return LaunchArrival.shouldActivate(opening, from: run.from) ? LaunchArrival.pose(opening: opening) : nil
        }

        var upscalerActive: Bool { upscaler.enabled && !upscalerFailed }

        /// The picture lies blurred behind the stream menu, where the upscaler rests.
        var blurred = false

        /// Whether the drawing runs a stage the frame budget measures: the upscaler or DELOS Tide (Android's DELOS output).
        var budgetMeasured: Bool { upscalerActive || frameGeneration.enabled }

        /// Closes the frame budget's window at `now` into the tally, under the combination that runs now (the stream menu may
        /// change it). Tide's steps whose refresh had passed (``TidePlan/late``) are due and missed.
        mutating func closeBudgetWindow(at now: Double) {
            guard budgetMeasured else { budget.reset(); budgetTideLate = tide.late; return }
            guard let window = budget.close(at: now) else { return }
            let late = max(0, tide.late - budgetTideLate)
            budgetTideLate = tide.late
            var settings = upscaler
            settings.enabled = upscalerActive
            budgetTally.add(
                FrameBudget.combination(fps: budgetFPS, upscaler: settings, frameGeneration: frameGeneration),
                seconds: window.seconds, expected: window.expected + late, missed: window.missed + late,
                supersampled: upscaledOnScreen?.dimensions.isSupersampling ?? false)
        }

        /// Whether the drawer forgets its DELOS Tide frames before this drawing; asked once per drawing planned.
        mutating func takeGenerationReset() -> Bool {
            defer { generationReset = false }
            return generationReset
        }
    }

    private struct NumberedFrame {
        var frame: DecodedFrame
        var sequence: Int
        /// When it was decoded (the clock's seconds).
        var arrival: Double
        /// With DELOS Tide on: the picture's summed difference to the decoded frame before (``FramePictureCadence/error``).
        var pairError: Int? = nil
    }

    private struct Work {
        var frame: NumberedFrame
        var due: Double?
        var pose: ArrivalPose?
        var scaleMode: VideoScaleMode
        var upscale: UpscaleRequest?
        var generation: TideDrawing? = nil
        var ambient: AmbientRequest? = nil
        /// The drawer forgets its DELOS Tide frames before drawing this (``State/generationReset``).
        var resetsGeneration = false
        /// The waiting anchor of this picture (``TidePlan/anchorDelay``): its GPU time is measured (``TideAnchorPacer``).
        var anchorOf: Int? = nil

        /// The picture's anchor waits: the drawing only prepares DELOS Tide's pair and shows nothing.
        var prepares: Bool {
            if case .picture(let picture) = generation { return picture.deferred }
            return false
        }
    }

    /// What a drawing tells ``TideAnchorPacer`` once its GPU work ends: a picture's refresh that drew its anchor (taken
    /// at that time), one that only prepared the pair, or the waiting anchor itself. Only drawings for the display count:
    /// the GPU's times share the display link's clock, which offscreen replays model.
    private enum AnchorTiming {
        case drawn(taken: Double)
        case prepared(picture: Int)
        case shown(picture: Int)

        init?(_ work: Work, taken: Double) {
            if case .picture(let picture) = work.generation, picture.anchor != nil {
                self = picture.deferred ? .prepared(picture: picture.number) : .drawn(taken: taken)
            } else if let picture = work.anchorOf {
                self = .shown(picture: picture)
            } else {
                return nil
            }
        }
    }

    /// Phase lock: a refresh whose drawing waits for a frame due before `latest`. The drawable stays with it; a refresh
    /// whose frame does not come is not drawn, and the layer keeps its picture.
    private struct ParkedRefresh {
        var tick: RefreshTick
        var latest: Double
        var refresh: StreamPerf.Refresh
        /// Lowest latency catching up: the frames that waited already. The refresh draws the newest of them when no other comes.
        var held = 0
    }

    /// Hands the decoder's callbacks to the pipeline: the decoder is made in `init` before `self` can be captured.
    /// `pipeline` is set once at the end of `init`, before the pipeline is handed out and so before any frame is
    /// enqueued; afterwards it is only read (a weak reference is safe to read from any thread).
    private final class DecoderRelay: @unchecked Sendable {
        weak var pipeline: MetalPipeline?
    }

    /// Phase lock: seconds kept free before a drawing's deadline and before the next callback.
    static let drawingGuard = 0.0005

    /// Seconds after a waiting refresh's latest drawing time at which its timer ends it.
    static let expiryDelay = 0.0001

    /// The waiting refreshes' timer runs here, not on the display link's or the decoder's thread.
    private static let expiryQueue = DispatchQueue(label: "io.github.meitoncz.delos.waiting-refresh", qos: .userInteractive)

    /// What the pipeline calls back, in one struct and read as a whole: a function kept in a `Mutex` by itself is
    /// wrapped in two more conversion thunks every time `withLock` touches it (the lock hands its value out `inout`,
    /// and a function in generic storage is converted on the way out and again on the way back in), so a callback
    /// that was read once per frame became a chain thousands of calls deep within a minute.
    private struct Observers {
        var presented: (@Sendable (PresentedFrame) -> Void)?
        var conversion: (@Sendable (ColorConversion, HDRPictureInfo?) -> Void)?
        var decoded: (@Sendable (CVPixelBuffer) -> Void)?
    }

    let drawer: MetalFrameDrawer
    /// Nil without a GPU that could run it.
    let clockKeeper: GpuClockKeeper?
    private let clock: Clock
    private let state: Mutex<State>
    /// Serialize layer reattachment/flush with the drawer's mutable textures, separately from short counter locks.
    private let drawing = NSLock()
    /// Prevent a frame from being handed to the decoder after flush/invalidation has drained it.
    private let submissions = NSLock()
    private let pictureCadence = Mutex<FramePictureCadence?>(nil)
    /// `checkbox_enable_view_top_center`: a picture that leaves room is drawn at the top.
    private let topAligned: Bool
    private let decoder: VideoDecoder
    private let offscreen = Mutex<(any MTLTexture)?>(nil)
    /// The offscreen target's size when it is not the picture's (tests).
    private let offscreenSize = Mutex<(width: Int, height: Int)?>(nil)
    private let observers = Mutex(Observers())
    /// Ends a refresh that waited for a frame in vain at its latest drawing time, so its drawable is given back long
    /// before the next callback (``scheduleExpiry(at:)``). Made at the first refresh that waits with a drawable (offscreen
    /// replays have none); used under the drawing lock only.
    private nonisolated(unsafe) var expiryTimer: (any DispatchSourceTimer)?

    func screenshotBuffer() -> CVPixelBuffer? { state.withLock { $0.lastFrame?.frame.pixelBuffer } }
    /// Debug builds: the per-second throughput line (``StreamPerf``).
    private let perf: StreamPerf?
    /// Refreshes may wait for their frame, and drawing times are measured for that: Phase lock, and the late latch of
    /// Balanced (DELOS-android #173's presentation), Fast V-Sync and Lowest latency: with no frame waiting at the callback,
    /// the refresh takes the next frame due before its latest drawing time, as Android's compositor latches the newest
    /// frame just before the refresh.
    private var parks: Bool { parking.load(ordering: .acquiring) }
    private let parking: Atomic<Bool>
    private let legacyPacing: Bool
    private let followsArrivalRate: Bool
    /// The mode the queue runs; under the drawing lock.
    private nonisolated(unsafe) var pacing: FramePacing
    /// The per-frame figures of the A/B measurement (``StreamAb``) and of the statistics overlay (#162): always kept, a
    /// few assignments under one lock per frame (Android starts them with the overlay, `setLiveStatsEnabled`).
    let abFrames: AbFrames
    /// The stream test's records of the frames; nil for every other stream.
    private let probe: StreamTestProbe?

    /// - Parameter ab: the debug A/B measurement (``StreamAb``): whether its figures are recorded, and whether the frames
    ///   are presented as Android presents them since DELOS-android #173 (`-ab_pacing new`) or as before (the default).
    init?(
        pacing: FramePacing, fps: Int, options: VideoRenderOptions = VideoRenderOptions(),
        clock: @escaping Clock = { CACurrentMediaTime() }, device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
        perf: StreamPerf? = StreamPerf.standard, ab: StreamAb.Config = StreamAb.current, probe: StreamTestProbe? = nil
    ) {
        guard let drawer = MetalFrameDrawer(device: device, timed: perf != nil) else { return nil }
        self.drawer = drawer
        clockKeeper = StreamAb.keepsClock ? GpuClockKeeper(device: drawer.device, cache: drawer.cache) : nil
        self.clock = clock
        self.perf = perf
        self.probe = probe
        parking = Atomic(Self.parks(pacing, legacy: ab.legacyPacing))
        legacyPacing = ab.legacyPacing
        followsArrivalRate = options.followsArrivalRate
        self.pacing = pacing
        topAligned = options.topAligned
        abFrames = AbFrames(pacing: pacing, legacyPacing: ab.legacyPacing, fps: fps)
        state = Mutex(State(
            queue: FrameQueue(pacing: pacing, fps: fps, legacy: ab.legacyPacing, followsArrivalRate: options.followsArrivalRate), scaleMode: options.scaleMode,
            upscaler: options.upscaler))
        state.withLock {
            $0.frameGeneration = options.frameGeneration
            $0.budgetFPS = Double(options.frameRate > 0 ? options.frameRate : fps)
            $0.ambient = options.ambient
            $0.reducedMotion = options.reducedMotion
        }
        let relay = DecoderRelay()
        decoder = VideoDecoder(
            asynchronous: options.asyncDecode, perf: perf, probe: probe,
            onFrame: { frame in relay.pipeline?.decoded(frame) },
            onFailure: { _ in
                guard let pipeline = relay.pipeline else { return }
                pipeline.perf?.decodeFailed()
                pipeline.probe?.decodeFailed()
                pipeline.state.withLock { $0.awaitingKeyFrame = true }
            })
        relay.pipeline = self
    }

    /// Called for every new picture confirmed by presentation feedback, on the callback's thread.
    func observePresented(_ body: (@Sendable (PresentedFrame) -> Void)?) {
        observers.withLock { $0.presented = body }
    }

    /// Called when the pictures' colour description changes (and for the first picture), on the thread that draws.
    /// The HDR metadata of the pictures is reported with it.
    func observeConversion(_ body: (@Sendable (ColorConversion, HDRPictureInfo?) -> Void)?) {
        observers.withLock { $0.conversion = body }
    }

    /// Called with every decoded picture as VideoToolbox returns it, on its thread (Picture in Picture's copy of the
    /// stream, ``PictureInPictureVideo``).
    func observeDecoded(_ body: (@Sendable (CVPixelBuffer) -> Void)?) {
        observers.withLock { $0.decoded = body }
    }

    // MARK: Settings while the stream runs

    func setScaleMode(_ mode: VideoScaleMode) {
        state.withLock {
            guard $0.scaleMode != mode else { return }
            $0.scaleMode = mode
            $0.scaleModeRedraw = true
        }
    }

    /// Ambient mode (the stream menu's Visuals page), from the next drawing on; the picture on screen is drawn again.
    func setAmbient(_ settings: AmbientSettings) {
        state.withLock {
            guard $0.ambient != settings else { return }
            $0.ambient = settings
            $0.ambientRedraw = true
        }
    }

    var ambient: AmbientSettings { state.withLock { $0.ambient } }

    /// The stream menu's upscaler controls. Switching on after a failure tries again (Android `setUpscalingEnabled`).
    func setUpscaler(_ settings: UpscalerSettings) {
        state.withLock { s in
            if settings.enabled, !s.upscaler.enabled { s.upscalerFailed = false; s.upscalerFailures = 0 }
            if s.upscaler != settings { s.upscalerRedraw = true }
            s.upscaler = settings
        }
    }

    var upscaler: UpscalerSettings { state.withLock { $0.upscaler } }

    /// This stream's frame budget per combination of settings so far (``FrameBudget``): the stream's end stores its verdicts.
    var frameBudget: FrameBudgetTally { state.withLock { $0.budgetTally } }

    /// The stream's bit-rate measurement for DELOS Pearl's net, from the next drawing on.
    func setPearlQuality(_ quality: PearlQuality?) { state.withLock { $0.pearlQuality = quality } }

    /// The stream menu blurs the picture: it is drawn plainly, and with the upscaler again from the first refresh after.
    func setBlurred(_ blurred: Bool) { state.withLock { $0.blurred = blurred } }

    var frameGeneration: FrameGenerationSettings { state.withLock { $0.frameGeneration } }

    /// Takes effect at the next drawing, without waiting for the drawing lock (a DELOS Tide toggle on the main thread
    /// never waits for a drawing in progress): the plan starts over at once, and the drawer forgets its frames on the
    /// drawing thread before the first drawing planned with the new settings. A drawing planned before keeps its frames.
    func setFrameGeneration(_ settings: FrameGenerationSettings) {
        pictureCadence.withLock { $0 = nil }
        state.withLock {
            $0.frameGeneration = settings
            $0.tide.reset()
            $0.generationRedraw = true
            $0.generationReset = true
        }
    }

    var upscalerStatus: UpscalerStatus {
        state.withLock { s in
            if s.upscaler.enabled, s.upscalerFailed { return .unavailable }
            if s.upscaler.enabled, s.blurred { return .on(s.upscaler.mode) }
            switch (s.upscaler.enabled, s.upscaledOnScreen) {
            case (true, nil): return .starting
            case (false, .some): return .stopping
            case (true, .some(let report)): return .on(report.mode)
            case (false, nil): return .off
            }
        }
    }

    /// Whether the upscaler supersamples now: the stream has the view's size and a scaling mode runs.
    var isSupersampling: Bool {
        state.withLock { s in
            s.upscaler.mode.scales && (s.upscaledOnScreen?.dimensions.isSupersampling ?? false)
        }
    }

    func setVRR(_ active: Bool) {
        state.withLock { $0.vrr = active }
    }

    private static func parks(_ pacing: FramePacing, legacy: Bool) -> Bool {
        pacing == .phaseLock || pacing == .fastVSync || pacing == .lowestLatency || (pacing == .balanced && !legacy)
    }

    /// The plan's pacing mode for the display (DelosStreamActivity.java:1461): Balanced in place of Balanced with FPS limit when the
    /// stream is faster than the display, which would show every frame in turn and stay its whole queue behind.
    func repace(_ pacing: FramePacing) {
        drawing.lock()
        defer { drawing.unlock() }
        guard pacing != self.pacing else { return }
        self.pacing = pacing
        state.withLock { $0.queue = $0.queue.repaced(pacing, legacy: legacyPacing, followsArrivalRate: followsArrivalRate) }
        parking.store(Self.parks(pacing, legacy: legacyPacing), ordering: .releasing)
    }

    func retime(fps: Int) {
        abFrames.setStreamFPS(state.withLock { $0.queue.retime(fps: fps); return $0.queue.pacedFPS })
    }

    /// The rate the display link asks for, for the throughput line.
    func setLinkFrameRate(_ rate: Double) {
        perf?.setLinkFrameRate(rate)
    }

    // MARK: Frames in

    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool {
        submissions.lock()
        defer { submissions.unlock() }
        let keyFrame = Self.isKeyFrame(sample)
        let accepted = state.withLock { s in
            guard s.accepting else { return false }
            if s.awaitingKeyFrame {
                guard keyFrame else { return false }
                s.awaitingKeyFrame = false
            }
            return true
        }
        guard accepted else { return false }
        let submitted = decoder.decode(sample, completeAt: completeAt)
        if submitted { perf?.decodeSubmitted() }
        return submitted
    }

    /// A picture decoded outside VideoToolbox (PyroWave's, ``PyroWaveStream``), on that decoder's thread: it joins the queue
    /// as VideoToolbox's pictures do. Every such picture stands alone, like a key frame.
    func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        let accepted = state.withLock { s in
            guard s.accepting else { return false }
            s.awaitingKeyFrame = false
            return true
        }
        guard accepted else { return false }
        perf?.decodeSubmitted()
        decoded(DecodedFrame(
            pixelBuffer: pixelBuffer, decodeSeconds: decodeSeconds, sourceTime: sourceTime, handedSeconds: decodeSeconds,
            completeAt: completeAt))
        return true
    }

    static func isKeyFrame(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
              CFArrayGetCount(attachments) > 0 else { return true }
        let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFDictionary.self)
        return CFDictionaryGetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque()) == nil
    }

    private func decoded(_ frame: DecodedFrame) {
        let now = clock()
        let generation = state.withLock { $0.frameGeneration.enabled }
        var pairError: Int?
        let kind = !generation ? .picture : pictureCadence.withLock { cadence -> FramePictureCadence.Kind in
            if cadence == nil { cadence = FramePictureCadence() }
            let kind = cadence!.classify(frame.pixelBuffer)
            pairError = cadence!.error
            return kind
        }
        let unique = kind == .picture
        let overflowed = state.withLock { s -> Int? in
            guard s.accepting else { return nil }
            let dropped = s.queue.counters.dropped, paced = s.queue.pacedFPS
            if unique {
                s.queue.push(
                    NumberedFrame(frame: frame, sequence: s.decoded, arrival: now, pairError: pairError), arrival: now,
                    source: frame.sourceTime,
                    enqueued: frame.handedSeconds.map { now - $0 })
                if s.queue.pacedFPS != paced { abFrames.setStreamFPS(s.queue.pacedFPS) }
            } else if kind == .update {
                // The newest picture itself with a changed detail: no new picture for the plan, whose times stay
                let sequence = s.decoded
                func update(_ newest: inout NumberedFrame) { newest.frame = frame; newest.sequence = sequence }
                if !s.queue.changeNewest(update), s.lastFrame != nil {
                    update(&s.lastFrame!)
                    s.updateRedraw = true
                }
            }
            s.decoded += 1
            s.decodeSeconds += frame.decodeSeconds
            if s.budgetMeasured { s.budget.due(at: now) }
            return s.queue.counters.dropped - dropped
        }
        guard let overflowed else { return }
        abFrames.onDecoded(decodeSeconds: frame.handedSeconds)
        abFrames.onSkipped(overflowed)
        probe?.decoded(sourceTime: frame.sourceTime, seconds: frame.handedSeconds, at: now)
        if let perf {
            perf.decodeReturned(seconds: frame.decodeSeconds)
            if unique { perf.queued() } else { perf.samePicture() }
            perf.dropped(.queueFull, count: overflowed)
        }
        observers.withLock { $0 }.decoded?(frame.pixelBuffer)
        if parks { resumeParked(decodedAt: now) }
    }

    /// Phase lock and the late latch: the refresh that waits for a frame, whenever the drawing lock is free. Before its
    /// latest drawing time it takes the frame that came and draws it here; after it, the refresh ends without a new
    /// picture and gives its drawable back. `decodedAt`: a frame was just decoded at that time (on the decoder's thread);
    /// nil: the clock's time, and only when a frame waits or the latest drawing time passed (the callback that released
    /// the lock, the refresh's timer).
    ///
    /// Every thread that releases the drawing lock serves the waiting refresh again: a frame decoded while another
    /// thread held the lock (the callback that had just parked the refresh, mostly) found it taken, and before it waited
    /// for the next frame or callback, too late for its refresh: a repeated refresh, and a skipped frame after it. The
    /// iPad's A/B (DELOS-apple #9, 3200x2400 at 120 Hz) showed that whenever its frames were decoded around the callbacks,
    /// and the display link skipped the next callback as well while the waiting refresh still held its drawable. A flush
    /// or a reattachment that holds the lock decides instead (a flush waits for the decoder's thread).
    private func resumeParked(decodedAt: Double? = nil) {
        var decoded = decodedAt
        while needsResume(decodedAt: decoded), drawing.try() {
            let released = resumeLocked(now: decoded ?? clock(), decoded: decoded != nil)
            withExtendedLifetime(released) { drawing.unlock() }
            decoded = nil
        }
    }

    /// A refresh waits, and a frame was just decoded, a frame waits in the queue or its latest drawing time passed.
    private func needsResume(decodedAt: Double?) -> Bool {
        let now = decodedAt ?? clock()
        return state.withLock { s in
            guard let parked = s.parked else { return false }
            return decodedAt != nil || s.queue.waiting > parked.held || now > parked.latest
        }
    }

    /// Under the drawing lock: ``resumeParked(decodedAt:)``. Returns the refresh that ended without a picture, whose
    /// drawable the caller releases after the drawing lock (see `expireParked`).
    private func resumeLocked(now: Double, decoded: Bool) -> ParkedRefresh? {
        let resumed = state.withLock { s -> (ParkedRefresh?, (refresh: StreamPerf.Refresh, released: ParkedRefresh)?) in
            guard let parked = s.parked else { return (nil, nil) }
            let over = now > parked.latest
            if over, parked.held == 0 || s.queue.waiting == 0 { return (nil, s.expireParked()) }
            guard decoded || over || s.queue.waiting > parked.held else { return (nil, nil) }
            s.parked = nil
            return (parked, nil)
        }
        if let expired = resumed.1 {
            perf?.tick(expired.refresh)
            return expired.released
        }
        if let parked = resumed.0 {
            select(parked.tick, now: now, latest: parked.latest, refresh: parked.refresh, waited: true)
        }
        return nil
    }

    /// Under the drawing lock: the waiting refresh ends at its latest drawing time even when no frame comes. A drawable
    /// kept past it cannot be drawn for its refresh any more, and the iPad's display link did not call back while the
    /// refresh before still held one (DELOS-apple #9: a refresh skipped with every frame that came after the next
    /// callback's time).
    private func scheduleExpiry(at latest: Double) {
        let timer: any DispatchSourceTimer
        if let existing = expiryTimer {
            timer = existing
        } else {
            timer = DispatchSource.makeTimerSource(flags: .strict, queue: Self.expiryQueue)
            timer.setEventHandler { [weak self] in self?.resumeParked() }
            timer.resume()
            expiryTimer = timer
        }
        timer.schedule(deadline: .now() + max(0, latest - clock()) + Self.expiryDelay, leeway: .microseconds(50))
    }

    func flush() {
        clockKeeper?.stop()
        submissions.lock()
        defer { submissions.unlock() }
        // Drain callbacks from the old session before clearing its pictures. discardPending alone leaves
        // asynchronous VideoToolbox frames able to enter the freshly flushed queue. This waits for the decoder, so
        // without the drawing lock: the main thread takes that one as the view leaves its window (`endWaitingRefresh`)
        // and stops the display link, whose callback takes it too; a decoder that hangs would hold the interface.
        decoder.invalidate()
        drawing.lock()
        defer { drawing.unlock() }
        pictureCadence.withLock { $0 = nil }
        abFrames.forgetPending()
        // The waiting refresh leaves the lock first: its drawable is released outside it (see `expireParked`)
        let released = state.withLock { s -> ParkedRefresh? in
            s.queue.flush()
            let parked = s.parked
            s.parked = nil
            s.lastFrame = nil
            s.awaitingKeyFrame = true
            s.presentation.flush()
            s.tide.reset()
            s.lastDrawnSize = (0, 0)
            s.posedOnScreen = false
            return parked
        }
        withExtendedLifetime(released) {}
    }

    /// Blocks until the frames submitted so far are decoded and queued (replay tests only).
    func waitForDecodes() {
        decoder.finishFrames()
    }

    func invalidate() {
        submissions.lock()
        defer { submissions.unlock() }
        drawing.lock()
        expiryTimer?.cancel()
        expiryTimer = nil
        let released = state.withLock { s -> ParkedRefresh? in
            s.accepting = false
            s.queue.flush()
            let parked = s.parked
            s.parked = nil
            s.lastFrame = nil
            s.presentation.flush()
            s.tide.reset()
            return parked
        }
        withExtendedLifetime(released) { drawing.unlock() }
        // As in `flush`: never waited for with the drawing lock held
        decoder.invalidate()
    }

    deinit {
        expiryTimer?.cancel()
    }

    // MARK: Refreshes

    /// Shows the frame due at this refresh, if there is one. While two drawings' GPU work is still running nothing is
    /// drawn and the frames wait in the queue for the next refresh. While the arrival runs the last frame is drawn again
    /// at every refresh with the pose of that refresh's time, and once it ends the last frame is drawn plainly once more,
    /// so a still picture settles too and the stream goes on exactly as without it.
    ///
    /// Phase lock: when no frame waits but the next one is safely due before the refresh's latest drawing time
    /// (``FrameQueue/waitsForFrame(before:)``), the refresh keeps its drawable and draws when that frame is decoded
    /// (``resumeParked(decodedAt:)``), until that time at the latest (``scheduleExpiry(at:)``). A frame then reaches the
    /// screen at the same refresh as one decoded before the callback.
    /// Balanced, Fast V-Sync and Lowest latency (late latch): the same whenever no frame waits at the callback. With frame
    /// generation a refresh that shows a generated step between two real pictures does not wait: it draws the step at
    /// once (Android's late-latch presentation shows DELOS Tide's frames as well), and only the refresh the next real
    /// picture is expected at waits for it.
    func tick(_ tick: RefreshTick) {
        let asked = perf == nil ? 0 : CACurrentMediaTime()
        drawing.lock()
        // A frame decoded on another thread may be drawing (Phase lock and the late latch): the callback waits for it
        if let perf { perf.callbackBlocked(seconds: CACurrentMediaTime() - asked) }
        let released = tickLocked(tick)
        // The refresh that ended gives its drawable back after the lock: releasing it may wait for the layer, and a frame
        // decoded meanwhile would find the lock taken
        withExtendedLifetime(released) { drawing.unlock() }
        // A frame decoded while this callback held the lock is drawn now, for this refresh
        if parks { resumeParked() }
    }

    /// ``tick(_:)`` under the drawing lock. Returns the waiting refresh it ended, whose drawable the caller releases
    /// after the lock.
    private func tickLocked(_ tick: RefreshTick) -> ParkedRefresh? {
        guard state.withLock({ $0.accepting }) else { return nil }
        let now = clock()
        abFrames.setRefresh(tick.refresh)
        var refresh = StreamPerf.Refresh(
            presentation: tick.presentation, lead: tick.presentation - now, budget: tick.deadline.map { $0 - now })
        guard parks else {
            select(tick, now: now, latest: nil, refresh: refresh, waited: false)
            return nil
        }
        let (expired, latest, parked) = state.withLock {
            s -> ((refresh: StreamPerf.Refresh, released: ParkedRefresh)?, Double, Bool) in
            let expired = s.expireParked()
            var latest = s.latestDrawing(for: tick, now: now)
            refresh.margin = s.queue.phaseMargin
            refresh.window = latest - now
            guard s.presentation.canDraw, s.arrival == nil,
                  s.queue.waitsForFrame(before: latest, catchUp: tick.onOutput && !s.frameGeneration.enabled),
                  !s.showsGeneratedStep(at: tick)
            else {
                return (expired, latest, false)
            }
            let held = s.queue.waiting
            if held > 0 { latest = max(now, latest - FrameQueue<NumberedFrame>.heldMargin) }
            s.parked = ParkedRefresh(tick: tick, latest: latest, refresh: refresh, held: held)
            return (expired, latest, true)
        }
        if let expired { perf?.tick(expired.refresh) }
        if parked {
            if tick.onOutput { scheduleExpiry(at: latest) }
        } else {
            select(tick, now: now, latest: latest, refresh: refresh, waited: false)
        }
        return expired?.released
    }

    /// Takes this refresh's frame from the queue (or redraws the last one) and draws it. `latest`: phase lock's latest
    /// drawing time; `waited`: the refresh waited for the frame (``resumeParked(decodedAt:)``).
    ///
    /// DELOS Tide's anchor may wait (``TideAnchorPacer``): the refresh that takes a picture then prepares the pair without
    /// showing anything, and a later refresh shows the anchor as the pair's step 0. The refresh just before the pair's
    /// last step leaves a new picture in the queue, and the refresh of that step shows it and then takes the new picture,
    /// so every picture is still shown on its own.
    private func select(_ tick: RefreshTick, now: Double, latest: Double?, refresh: StreamPerf.Refresh, waited: Bool) {
        let size = tick.outputSize
        var refresh = refresh
        var skipped = 0
        let (step, work) = state.withLock { s -> (Work?, Work?) in
            let pose = s.arrivalPose(at: tick.presentation)
            let upscaling = s.upscalerActive && !s.blurred
            s.closeBudgetWindow(at: now)
            let before = s.queue.counters
            refresh.waiting = s.queue.waiting
            defer {
                let after = s.queue.counters
                refresh.selected = after.presented > before.presented
                refresh.repeated = after.repeatedRefreshes > before.repeatedRefreshes
                refresh.caught = waited && refresh.selected
                skipped = after.dropped - before.dropped
            }
            if !s.presentation.canDraw {
                s.queue.idle(at: tick.presentation)
                if refresh.waiting > 0 {
                    refresh.gpuBusy = true
                    s.gpuBusySkipped += 1
                }
                return (nil, nil)
            }
            let holds = s.frameGeneration.enabled && s.tide.holdsNewPicture(at: tick.presentation, refresh: tick.refresh)
            let taken = holds ? nil : s.queue.take(at: tick.presentation, refresh: tick.refresh, latest: latest)
            func upscale(_ frame: NumberedFrame) -> UpscaleRequest? {
                guard upscaling else { return nil }
                return UpscaleRequest(
                    settings: s.upscaler, sequence: frame.sequence, qn: s.pearlQuality?.qn ?? PearlQuality.usual,
                    qp: s.pearlQuality?.qp, ptsUs: frame.frame.sourceTime.map { UInt64(max(0, ($0 * 1_000_000).rounded())) })
            }
            func ambient(_ frame: NumberedFrame) -> AmbientRequest? {
                s.ambient.enabled
                    ? AmbientRequest(settings: s.ambient, sequence: frame.sequence, reducedMotion: s.reducedMotion) : nil
            }
            /// The step of DELOS Tide's plan this refresh shows, taken; nil when it shows none.
            func tideStep(_ last: NumberedFrame) -> Work? {
                guard s.frameGeneration.enabled, !s.generationRedraw, !s.scaleModeRedraw, !s.ambientRedraw, pose == nil,
                      !s.posedOnScreen
                else { return nil }
                let anchoring = s.tide.nextStep == 0
                guard let step = s.tide.step(at: tick.presentation, refresh: tick.refresh) else { return nil }
                // The newest picture's own step is its display (Android #191): due now, decoded when it was
                let drawing: TideDrawing
                switch step {
                case .picture: drawing = .newest
                case .interpolated(let tau): drawing = .interpolated(tau)
                }
                s.budget.due(at: now)
                return Work(
                    frame: last, due: tick.presentation, pose: nil, scaleMode: s.scaleMode, upscale: nil, generation: drawing,
                    resetsGeneration: s.takeGenerationReset(),
                    anchorOf: anchoring && s.tide.nextStep == 1 ? s.tide.pictures : nil)
            }
            if let taken {
                var generation: TideDrawing?
                var step: Work?
                if s.frameGeneration.enabled {
                    // A waiting anchor's pair shows the step of this refresh before the new picture replaces it
                    if s.tide.anchorDelay > 0, !s.generationReset, let last = s.lastFrame,
                       s.tide.stepDue(at: tick.presentation, refresh: tick.refresh) {
                        step = tideStep(last)
                    }
                    // The arrival poses the pictures: no frame between a posed one and another
                    if pose != nil || s.posedOnScreen { s.tide.reset() }
                    // The plan and the frames share the source clock: decode-arrival jitter is not a source gap
                    let started = s.tide.newPicture(
                        timestamp: taken.frame.frame.sourceTime ?? taken.frame.arrival, period: tick.refresh,
                        multiplier: s.frameGeneration.multiplier, error: taken.frame.pairError, presentation: tick.presentation,
                        delay: s.anchorPacer.delay(lead: tick.presentation - now, refresh: tick.refresh))
                    let deferred = s.tide.anchorDelay > 0
                    if deferred { s.anchorPacer.preparing(picture: s.tide.pictures, taken: now) }
                    generation = .picture(TidePicture(
                        number: s.tide.pictures, anchor: s.tide.interpolates ? s.tide.anchorTau : nil,
                        startedOver: started.startedOver, cut: started.cut, deferred: deferred))
                }
                s.lastFrame = taken.frame
                s.lastDrawnSize = size ?? (0, 0)
                s.posedOnScreen = pose != nil
                s.scaleModeRedraw = false
                s.ambientRedraw = false
                s.upscalerRedraw = false
                s.updateRedraw = false
                s.formatRedraw = false
                return (step, Work(
                    frame: taken.frame, due: taken.due, pose: pose, scaleMode: s.scaleMode, upscale: upscale(taken.frame),
                    generation: generation, ambient: ambient(taken.frame), resetsGeneration: s.takeGenerationReset()))
            }
            // No new picture: the layer keeps the last one, unless the layer's size changed, the arrival moves it, or the
            // upscaler or scale mode changed
            guard let last = s.lastFrame else { return (nil, nil) }
            if let step = tideStep(last) { return (nil, step) }
            let resized = size.map { $0 != s.lastDrawnSize } ?? false
            let upscalerChanged = upscaling != (s.upscaledOnScreen != nil)
            // A changed detail never comes before a step of DELOS Tide that is still to be shown
            let updated = s.updateRedraw && !(s.frameGeneration.enabled && s.tide.hasStep)
            guard resized || pose != nil || s.posedOnScreen || upscalerChanged || s.generationRedraw || s.scaleModeRedraw
                    || s.ambientRedraw || s.ambientMoving || s.upscalerRedraw || updated || s.formatRedraw
            else { return (nil, nil) }
            s.upscalerRedraw = false
            s.updateRedraw = false
            s.formatRedraw = false
            s.generationRedraw = false
            s.scaleModeRedraw = false
            s.ambientRedraw = false
            s.ambientMoving = false
            if let size { s.lastDrawnSize = size }
            s.posedOnScreen = pose != nil
            return (nil, Work(
                frame: last, due: nil, pose: pose, scaleMode: s.scaleMode, upscale: upscale(last),
                generation: s.frameGeneration.enabled ? .redraw : nil, ambient: ambient(last),
                resetsGeneration: s.takeGenerationReset()))
        }
        abFrames.onSkipped(skipped)
        if let perf {
            perf.tick(refresh)
            perf.dropped(.skipped, count: skipped)
        }
        if let step { draw(step, tick: tick, now: now) }
        guard let work else { return }
        draw(work, tick: tick, now: now)
    }

    /// Phase lock: a refresh that waits for its frame ends with its display link (the renderer is detached or attached
    /// to another display), so no frame is drawn into that link's drawable later.
    func endWaitingRefresh() {
        drawing.lock()
        let expired = state.withLock { $0.expireParked() }
        if let expired { perf?.tick(expired.refresh) }
        withExtendedLifetime(expired) { drawing.unlock() }
    }

    /// Starts the launch scene's arrival now on the renderer's clock; it lasts `duration` seconds (the exit's).
    func startArrival(duration: Double, hidden: Bool = true) {
        let now = clock()
        state.withLock { $0.arrival = ArrivalRun(start: now, duration: duration, from: hidden ? LaunchArrival.activateAt : 0) }
    }

    /// Ends the arrival at once: the next refresh draws the picture plainly.
    func cancelArrival() {
        state.withLock { $0.arrival = nil }
    }

    /// HDR went on or off: the layer takes the new colours on the main thread, and a drawable of the old ones would show this picture grey
    /// or far too bright. The refresh keeps the picture before, for ``formatPatience`` refreshes at most.
    static func waitsForFormat(_ format: MTLPixelFormat, _ conversion: ColorConversion, waited: Int) -> Bool {
        format != LayerRetagger.drawableFormat(conversion) && waited < formatPatience
    }

    static let formatPatience = 30

    private func draw(_ work: Work, tick: RefreshTick, now: Double) {
        // Under the drawing lock, before anything can return: a failed drawing still leaves the drawer reset
        if work.resetsGeneration { drawer.resetFrameGeneration() }
        let numbered = work.frame
        let pixelBuffer = numbered.frame.pixelBuffer
        guard let conversion = ColorConversion(pixelBuffer: pixelBuffer) else {
            drawingFailed(work)
            return
        }
        let hdrInfo = conversion.isHDR ? HDRPictureInfo(pixelBuffer: pixelBuffer) : nil
        let changed = state.withLock { s -> Bool in
            defer { s.lastConversion = conversion; s.lastHDRInfo = hdrInfo }
            return s.lastConversion != conversion || s.lastHDRInfo != hdrInfo
        }
        if changed { observers.withLock { $0 }.conversion?(conversion, hdrInfo) }
        if let drawable = tick.drawable {
            let waits = state.withLock { s -> Bool in
                guard Self.waitsForFormat(drawable.texture.pixelFormat, conversion, waited: s.formatWaits) else {
                    s.formatWaits = 0
                    return false
                }
                s.formatWaits += 1
                s.formatRedraw = true
                // DELOS Tide has no picture of this drawing: the pair starts over
                s.tide.reset()
                s.generationReset = true
                return true
            }
            guard !waits else { return }
        }
        let sink = tick.sink
        if let sink, !sink.drawsOnGPU(effect: needsEffect(work), now: now) {
            handOver(work, to: sink, tick: tick, now: now)
            return
        }
        guard let commandBuffer = drawer.queue.makeCommandBuffer() else {
            drawingFailed(work)
            return
        }
        // The video layer's picture of this drawing (``VideoLayerSink``); a drawing that only prepares DELOS Tide's pair
        // draws into the sink's texture and shows nothing
        var layerPicture: CVPixelBuffer?
        let target: any MTLTexture
        if let drawable = tick.drawable {
            target = drawable.texture
        } else if let sink {
            guard let texture = sink.drawingTarget(for: conversion) else {
                drawingFailed(work)
                return
            }
            target = texture
            if !work.prepares {
                // The pool is exhausted while the layer still holds its pictures: the drawing is dropped
                guard let picture = sink.outputBuffer(for: conversion, width: texture.width, height: texture.height) else {
                    drawingFailed(work)
                    return
                }
                layerPicture = picture
            }
        } else if let texture = offscreenTexture(
            width: offscreenSize.withLock({ $0?.width }) ?? CVPixelBufferGetWidth(pixelBuffer),
            height: offscreenSize.withLock({ $0?.height }) ?? CVPixelBufferGetHeight(pixelBuffer),
            format: LayerRetagger.drawableFormat(conversion)) {
            target = texture
        } else {
            drawingFailed(work)
            return
        }
        let fastBefore = drawer.tideFastPairs
        let drawn = drawer.draw(
            pixelBuffer, conversion: conversion, into: target, commandBuffer: commandBuffer, arrival: work.pose,
            scaleMode: work.scaleMode, topAligned: topAligned, upscale: work.upscale, generation: work.generation,
            ambient: work.ambient)
        if work.ambient != nil {
            let moving = drawer.ambientMoving
            state.withLock { $0.ambientMoving = moving }
        }
        let step = work.generation?.isStep ?? false
        guard step ? drawn : afterDrawing(drawn: drawn, upscaled: work.upscale != nil, report: drawer.lastReport) else {
            drawingFailed(work)
            return
        }
        if let sink, let layerPicture,
           !sink.encodePack(target, into: layerPicture, like: pixelBuffer, conversion: conversion, commandBuffer: commandBuffer) {
            drawingFailed(work)
            return
        }
        let timing = FrameDrawingTiming(
            callback: now, presentation: tick.presentation, submissionDeadline: tick.deadline)
        // A drawing that only prepares DELOS Tide's pair leaves the drawable unshown
        let prepares = work.prepares
        let onDisplay = tick.onOutput && !prepares
        #if targetEnvironment(simulator)
        // Simulator drawables expose no presentedTime. Only offscreen tests have an explicitly modeled presentation.
        let due = tick.drawable != nil || prepares ? nil : work.due
        #else
        let due = prepares ? nil : work.due
        #endif
        let ticket = state.withLock {
            $0.presentation.submitted(
                sequence: numbered.sequence, due: due, decodedAt: numbered.arrival, generated: drawer.tideGenerated)
        }
        if let drawable = tick.drawable, !prepares {
            #if !targetEnvironment(simulator)
            drawable.addPresentedHandler { [weak self, perf] shown in
                let time = shown.presentedTime
                let confirmed = self?.drawingPresented(ticket: ticket, at: time, onDisplay: true) ?? false
                perf?.presented(offset: time > 0 ? time - timing.presentation : nil, newFrame: confirmed)
            }
            #endif
            // Timed-present variants assert with display-link drawables. The link owns the presentation schedule.
            commandBuffer.present(drawable)
        }
        let mode = work.upscale == nil ? nil : drawer.lastReport?.mode
        let passes = drawer.lastPasses, timer = passes == nil ? nil : drawer.passTimer, parks = parks, probe = probe
        // The generation GPU time is the steps' between two pictures (Android times `generate()`, DelosOutput.java:1026-1031)
        let generated = drawer.tideGenerated && step
        let anchor = tick.onOutput ? AnchorTiming(work, taken: now) : nil
        let kind: StreamPerf.DrawingKind = step ? .step : work.due != nil ? .picture : .redraw
        // The video layer reports no presentation: its picture counts as shown at the refresh once it is handed over
        // The picture is the pool's and only read from here on
        nonisolated(unsafe) let layerHandOver = layerPicture.flatMap { picture in
            sink.map { (sink: $0, picture: picture, ticket: $0.ticket()) }
        }
        let committing = CACurrentMediaTime()
        clockKeeper?.committing(heavy: tick.onOutput && (work.generation != nil || work.upscale != nil))
        commandBuffer.addCompletedHandler { [weak self, perf, clockKeeper] buffer in
            let succeeded = buffer.status == .completed
            defer {
                if let handOver = layerHandOver {
                    let shown = succeeded && handOver.sink.show(handOver.picture, ticket: handOver.ticket)
                    let confirmed = self?.drawingPresented(ticket: ticket, at: shown ? timing.presentation : 0, onDisplay: true) ?? false
                    perf?.presented(offset: nil, newFrame: confirmed)
                }
            }
            let late = succeeded && onDisplay && timing.gpuFinishedLate(at: buffer.gpuEndTime)
            clockKeeper?.completed(late: late)
            let total = buffer.gpuEndTime - buffer.gpuStartTime
            let times = succeeded ? passes.flatMap { timer?.times(of: $0) } : nil
            self?.state.withLock { s in
                s.presentation.gpuCompleted(ticket: ticket, succeeded: succeeded)
                if late {
                    s.lateRefreshes += 1
                    if s.budgetMeasured { s.budget.miss() }
                }
                if parks, succeeded { s.gpuTimes.add(total) }
                if succeeded, let mode {
                    s.upscalerMilliseconds = smoothedMilliseconds(s.upscalerMilliseconds, total * 1000)
                    if mode == .sharpen, let pass = times?[.sharpen] {
                        s.sharpen.record(passSeconds: pass, prepareSeconds: times?[.conversion])
                    }
                }
                if succeeded, let anchor {
                    switch anchor {
                    case .drawn(let taken): s.anchorPacer.anchorDrawn(taken: taken, end: buffer.gpuEndTime)
                    case .prepared(let picture): s.anchorPacer.prepared(picture: picture, end: buffer.gpuEndTime)
                    case .shown(let picture):
                        s.anchorPacer.anchorDrawn(picture: picture, start: buffer.gpuStartTime, end: buffer.gpuEndTime)
                    }
                }
                if generated, succeeded { s.generation = (s.generation.seconds + total, s.generation.count + 1) }
            }
            if succeeded { probe?.drawn(gpuSeconds: total) }
            guard let perf else { return }
            perf.gpuFinished(
                seconds: total, late: late, failed: !succeeded, upscaler: mode,
                passes: times, kind: kind, queued: succeeded ? buffer.gpuStartTime - committing : nil)
        }
        commandBuffer.commit()
        let submitted = clock()
        if work.due != nil, !step {
            abFrames.onReleased(sequence: numbered.sequence, decodedAt: numbered.arrival, releaseStart: now, releaseEnd: submitted)
            probe?.displayed(sourceTime: numbered.frame.sourceTime, at: submitted)
        }
        // The total latency's client part ends when the picture was handed to the display, its drawable's present committed
        // (Moonlight's rendering time ends at the swap): no scan-out is added. A drawing that only prepares DELOS Tide's pair
        // shows nothing, a generated frame is no sample, and a picture counts once, at its first hand-over.
        if work.due != nil, !prepares, !drawer.tideGenerated {
            state.withLock { s in
                guard numbered.sequence > s.clientSequence else { return }
                s.clientSequence = numbered.sequence
                s.client.record(complete: numbered.frame.completeAt, handedOver: submitted)
            }
        }
        if parks { state.withLock { $0.encodeTimes.add(submitted - timing.callback) } }
        perf?.drawingSubmitted(
            seconds: submitted - timing.callback, late: onDisplay && timing.submittedLate(at: submitted), prepared: prepares,
            kind: kind, generated: onDisplay && drawer.tideGenerated, fastPair: drawer.tideFastPairs > fastBefore)
        if !tick.onOutput {
            commandBuffer.waitUntilCompleted()
            _ = drawingPresented(
                ticket: ticket, at: commandBuffer.status == .completed ? tick.presentation : 0, onDisplay: false)
        }
    }

    /// Whether the video layer cannot show the decoded picture as it is: an effect draws it (the arrival, an upscaler,
    /// DELOS Tide, Ambient, the top alignment), or it is a format the layer is not given (PyroWave's 4:4:4).
    private func needsEffect(_ work: Work) -> Bool {
        work.pose != nil || work.upscale != nil || work.generation != nil || work.ambient != nil || topAligned
            || !VideoLayerSink.showsAsDecoded(work.frame.frame.pixelBuffer)
    }

    /// A picture the video layer shows as it was decoded (``VideoLayerSink``): no GPU work, booked as a drawing shown at its
    /// refresh. A redraw has nothing to do: the layer keeps and scales its picture.
    private func handOver(_ work: Work, to sink: VideoLayerSink, tick: RefreshTick, now: Double) {
        guard let due = work.due else { return }
        let numbered = work.frame
        let ticket = state.withLock { s in
            // Nothing upscaled is on screen any more: no redraw for the upscaler's change
            s.upscaledOnScreen = nil
            return s.presentation.submitted(sequence: numbered.sequence, due: due, decodedAt: numbered.arrival)
        }
        let shown = sink.show(numbered.frame.pixelBuffer, ticket: sink.ticket())
        let submitted = clock()
        state.withLock { s in
            s.presentation.gpuCompleted(ticket: ticket, succeeded: shown)
            if parks {
                s.encodeTimes.add(submitted - now)
                s.gpuTimes.add(0)
            }
        }
        // Released first: a picture is only counted as presented once it is known as released
        abFrames.onReleased(sequence: numbered.sequence, decodedAt: numbered.arrival, releaseStart: now, releaseEnd: submitted)
        let confirmed = shown && drawingPresented(ticket: ticket, at: tick.presentation, onDisplay: true)
        probe?.displayed(sourceTime: numbered.frame.sourceTime, at: submitted)
        state.withLock { s in
            guard numbered.sequence > s.clientSequence else { return }
            s.clientSequence = numbered.sequence
            s.client.record(complete: numbered.frame.completeAt, handedOver: submitted)
        }
        perf?.drawingSubmitted(
            seconds: submitted - now, late: tick.deadline.map { submitted > $0 } ?? false, prepared: false, kind: .picture,
            generated: false, fastPair: false)
        perf?.presented(offset: nil, newFrame: confirmed)
    }

    private func drawingFailed(_ work: Work) {
        state.withLock { $0.presentation.failedToEncode(newFrame: work.due != nil) }
        perf?.drawingFailed()
    }

    /// Returns whether a new frame was confirmed, not a resize/animation redraw or stale feedback after a flush.
    @discardableResult
    private func drawingPresented(ticket: Int?, at time: Double, onDisplay: Bool) -> Bool {
        guard let ticket else { return false }
        var generated = false
        let frame = state.withLock { s -> PresentedFrame? in
            guard let frame = s.presentation.complete(ticket: ticket, at: time) else { return nil }
            generated = frame.generated
            s.frameTimes.add(time)
            if onDisplay, !frame.generated { s.renderLatency.record(time - frame.decodedAt) }
            return PresentedFrame(sequence: frame.sequence, due: frame.due, presentation: time)
        }
        guard let frame else { return false }
        if !generated { abFrames.onPresented(sequence: frame.sequence, at: time) }
        observers.withLock { $0 }.presented?(frame)
        return true
    }

    /// Books a drawing: the upscaler's failures and what it did. False when nothing was drawn.
    private func afterDrawing(drawn: Bool, upscaled: Bool, report: UpscaleReport?) -> Bool {
        guard upscaled else {
            if drawn { state.withLock { $0.upscaledOnScreen = nil } }
            return drawn
        }
        guard drawn, let report else {
            // A single failed frame is skipped; a streak means the upscaler itself is broken
            state.withLock { s in
                s.upscalerFailures += 1
                if s.upscalerFailures >= Self.maximumUpscalerFailures { s.upscalerFailed = true }
            }
            return false
        }
        state.withLock { s in
            s.upscalerFailures = 0
            s.upscaledOnScreen = report
        }
        return true
    }

    /// The offscreen target in the format the layer's drawable would have (``LayerRetagger/drawableFormat(_:)``), so
    /// offscreen drawings take the same pipelines as on screen.
    private func offscreenTexture(width: Int, height: Int, format: MTLPixelFormat) -> (any MTLTexture)? {
        offscreen.withLock { texture in
            if let texture, texture.width == width, texture.height == height, texture.pixelFormat == format { return texture }
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            description.usage = [.renderTarget, .shaderRead]
            description.storageMode = .shared
            texture = drawer.device.makeTexture(descriptor: description)
            return texture
        }
    }

    /// Draws into an offscreen texture of `width` × `height` from now on (tests: a view of another size than the stream).
    func useOffscreenSize(width: Int, height: Int) {
        offscreenSize.withLock { $0 = (width, height) }
    }

    /// The pixels of the last offscreen drawing, 8-bit BGRA, row by row (replay tests only); an HDR drawing's 10-bit
    /// channels keep their top 8 bits.
    func offscreenPixels() -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let texture = offscreen.withLock({ $0 }) else { return nil }
        let region = MTLRegionMake2D(0, 0, texture.width, texture.height)
        guard texture.pixelFormat == .bgr10a2Unorm else {
            var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: region, mipmapLevel: 0)
            return (texture.width, texture.height, bytes)
        }
        var words = [UInt32](repeating: 0, count: texture.width * texture.height)
        texture.getBytes(&words, bytesPerRow: texture.width * 4, from: region, mipmapLevel: 0)
        // Blue in bits 0-9, green 10-19, red 20-29, alpha 30-31
        let bytes = words.flatMap { word -> [UInt8] in
            [UInt8(word >> 2 & 0xFF), UInt8(word >> 12 & 0xFF), UInt8(word >> 22 & 0xFF), UInt8(word >> 30) * 85]
        }
        return (texture.width, texture.height, bytes)
    }

    // MARK: Counters

    /// The cumulative counters and the windows that close with this reading (the queue's peak, the render latency, the
    /// Sharpen only cost). `closingWindows` false: the cumulative counters alone, the windows stay open (the Release log
    /// reads them beside the statistics overlay, ``StreamVideoLog``).
    func counters(closingWindows: Bool = true) -> VideoPresentationCounters {
        state.withLock { s in
            let queue = s.queue.counters
            var counters = VideoPresentationCounters(
                totalFrames: s.presentation.shown + s.presentation.dropped + queue.dropped,
                droppedFrames: s.presentation.dropped + queue.dropped,
                accumulatedDelaySeconds: s.presentation.accumulatedDelay, decodedFrames: s.decoded,
                accumulatedDecodeSeconds: s.decodeSeconds, refreshes: queue.refreshes,
                repeatedRefreshes: queue.repeatedRefreshes, waitingSum: queue.waitingSum, peakWaiting: queue.peakWaiting,
                lateRefreshes: s.lateRefreshes)
            counters.generatedFrames = s.presentation.generated
            counters.frameGeneration = s.frameGeneration.enabled
            counters.pictures = s.tide.pictures
            counters.vrr = s.vrr
            counters.client = s.client
            counters.gpuBusySkipped = s.gpuBusySkipped
            guard closingWindows else { return counters }
            s.queue.resetPeak()
            counters.onePercentLowFPS = s.frameTimes.onePercentLowFPS
            counters.renderLatency = s.renderLatency.summarize()
            if s.frameGeneration.enabled, s.generation.count > 0 {
                counters.generationMilliseconds = s.generation.seconds * 1000 / Double(s.generation.count)
            }
            s.generation = (0, 0)
            let sharpen = s.sharpen.summarize()
            if let report = s.upscaledOnScreen {
                counters.upscalingMilliseconds = s.upscalerMilliseconds
                counters.upscale = UpscalerSizes(report)
                counters.sharpen = report.mode == .sharpen ? sharpen : nil
            }
            return counters
        }
    }
}
