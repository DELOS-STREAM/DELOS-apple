import AVFoundation
import CoreMedia
import QuartzCore
import Synchronization

/// Shows decoded video. Two renderers exist: `AVSampleBufferDisplayLayer`, where the system decodes, paces and handles
/// HDR (decision L4, the default), and ``MetalRenderer``, which decodes with VideoToolbox and presents from a display
/// link (``RendererChoice``). Called on the core's video thread.
public protocol VideoRenderer: Sendable {
    /// What the statistics overlay names as the decoder.
    var name: String { get }
    /// Shows a frame complete at `completeAt` (seconds on the host clock, when the frame's last packet arrived; nil:
    /// unknown), the start of the total latency's client part (``ClientTime``); returns false when the renderer failed
    /// and needs a key frame to start over.
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool
    /// Shows a picture another decoder made (PyroWave's, ``PyroWaveStream``), on that decoder's thread. [sourceTime] is the
    /// frame's host time in seconds, [decodeSeconds] how long its decoding took, [completeAt] when the frame was complete
    /// (host clock seconds; nil: unknown). False when the renderer did not take it.
    func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool
    /// The stream carries (or no longer carries) 10-bit HDR video: the display layer asks for extended dynamic range.
    /// Called from the core's video thread before the first frame.
    func setHDR(_ active: Bool)
    /// Drops the frames waiting to be shown (before a new stream or after an error).
    func flush()
    /// The renderer's cumulative frame counters; nil when it has none yet.
    func presentationCounters() async -> VideoPresentationCounters?
    /// The cumulative counters alone, without closing the windows ``presentationCounters()`` closes for the statistics
    /// overlay (the Release log's readings, ``StreamVideoLog``).
    func cumulativeCounters() async -> VideoPresentationCounters?
    /// A decoded game picture at its native size, without overlays or view scaling.
    func screenshotBuffer() -> CVPixelBuffer?

    /// The layer the video view hosts.
    @MainActor var hostLayer: CALayer { get }
    /// The view's size changed: `bounds` in points, `scale` pixels per point.
    @MainActor func resize(to bounds: CGRect, scale: CGFloat)
    /// The view is in a window on `display`: the renderer plans the refresh rate (``DisplayRefreshPlanner``) and starts
    /// presenting. The view keeps the display at the plan's frame rate range, applies its mode switch, and tells the stream
    /// the plan's refresh rate.
    @MainActor func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan
    /// The view left its window.
    @MainActor func detached()
    /// The launch scene's exit begins: the picture arrives (``LaunchArrival``) over `duration` seconds, timed by the
    /// renderer's own clock from now. The display layer draws no effects and shows the picture as it is, as when the
    /// arrival cannot run on the GPU.
    /// [hidden]: a tunnel covers the picture until it opens, so the effect may rest until then; else it is seen from the start.
    func startArrival(duration: Double, hidden: Bool)
    /// The launch scene went away before its exit ended: the picture is shown plainly from the next refresh on.
    func cancelArrival()

    /// How the picture fills the view, from the next drawing on.
    func setScaleMode(_ mode: VideoScaleMode)
    /// Ambient mode in the bars of a fitted picture, from the next drawing on (the stream menu's Visuals page). Only the
    /// Metal renderer draws it.
    func setAmbient(_ settings: AmbientSettings)
    /// The upscaler's switch, mode, sharpness and supersampling, from the next drawing on (the stream menu's Upscaler
    /// page; Android `StreamSurfaceController.setUpscaling*`).
    func setUpscaler(_ settings: UpscalerSettings)
    /// The stream's bit-rate measurement that DELOS Pearl's net follows (``PearlQuality``), from the next drawing on; set by
    /// ``VideoOutput`` when a stream is set up. Only the Metal renderer runs Pearl.
    func setPearlQuality(_ quality: PearlQuality?)
    /// The picture lies blurred behind the stream menu: the upscaler rests, whose work nobody could see, until it is sharp again.
    func setBlurred(_ blurred: Bool)
    /// What the stream asks of the upscaler now.
    var upscalerSettings: UpscalerSettings { get }
    /// What the upscaler is doing (the stream menu's status pill).
    var upscalerStatus: UpscalerStatus { get }
    /// Whether the upscaler supersamples (the stream has the view's size): the menu then names its tile Supersampling.
    var isSupersampling: Bool { get }
    /// Tide is available only on a renderer that owns a Metal presentation pipeline.
    var supportsFrameGeneration: Bool { get }
    var frameGenerationSettings: FrameGenerationSettings { get }
    func setFrameGeneration(_ settings: FrameGenerationSettings)
    /// This stream's frame budget per combination of settings so far (``FrameBudget``, Android `MediaCodecDecoderRenderer.frameBudget`):
    /// the stream's end stores its verdicts for the Settings note. Nothing is shown during the stream.
    var frameBudget: FrameBudgetTally { get }
    /// The per-frame figures of the statistics overlay, the A/B measurement (``StreamAb``) and the stream test; nil for a
    /// renderer whose system pipeline decodes and presents out of sight (the display layer).
    var abFrames: AbFrames? { get }
    /// Whether ``abFrames`` has the display's real presentation times, not estimates (the video layer's) or none.
    var reportsPresentation: Bool { get }
}

extension VideoRenderer {
    public func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        false
    }
    public func setHDR(_ active: Bool) {}
    public func screenshotBuffer() -> CVPixelBuffer? { nil }
    @MainActor public func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan {
        VideoRenderOptions().refreshPlan(for: display, pacing: .phaseLock, fps: Int(display.currentMode.refreshRate.rounded()))
    }
    @MainActor public func detached() {}
    public func startArrival(duration: Double, hidden: Bool) {}
    public func cancelArrival() {}
    public func setScaleMode(_ mode: VideoScaleMode) {}
    public func setAmbient(_ settings: AmbientSettings) {}
    public func setUpscaler(_ settings: UpscalerSettings) {}
    public func setPearlQuality(_ quality: PearlQuality?) {}
    public func setBlurred(_ blurred: Bool) {}
    public var upscalerSettings: UpscalerSettings { UpscalerSettings() }
    public var upscalerStatus: UpscalerStatus { .off }
    public var isSupersampling: Bool { false }
    public var supportsFrameGeneration: Bool { false }
    public var frameGenerationSettings: FrameGenerationSettings { FrameGenerationSettings() }
    public func setFrameGeneration(_ settings: FrameGenerationSettings) {}
    public var frameBudget: FrameBudgetTally { FrameBudgetTally() }
    public var abFrames: AbFrames? { nil }
    public var reportsPresentation: Bool { false }
}

extension VideoRenderer {
    /// A renderer whose counters close no windows reads them as they are.
    public func cumulativeCounters() async -> VideoPresentationCounters? { await presentationCounters() }
}

/// Renders through an `AVSampleBufferDisplayLayer`; a view hosts ``layer`` (on the main actor), while frames go to its
/// `sampleBufferRenderer`, which accepts them from any thread. With pacing (``FramePacer``) each frame gets the time it is
/// shown at on a timebase that follows the host clock; without it, frames are shown as soon as they are decoded. Phase
/// lock needs the display link's refreshes (``MetalRenderer``): the layer shows its frames as soon as they are decoded.
public final class DisplayLayerRenderer: VideoRenderer {
    public nonisolated(unsafe) let layer: AVSampleBufferDisplayLayer
    private nonisolated(unsafe) let renderer: AVSampleBufferVideoRenderer
    private let pacer: Mutex<FramePacer>
    private let pacing: FramePacing
    private let fps: Int
    private let options: Mutex<VideoRenderOptions>
    private let frameTimes = Mutex(FrameTimes())
    /// The total latency's client part: each frame complete until it was enqueued to the layer's renderer (``ClientTime``).
    private let client = Mutex(ClientTime())
    private let vrr = Mutex(false)
    /// The description of the decoded pictures ``show(decoded:)`` was given last.
    private let decodedFormat = Mutex<CMVideoFormatDescription?>(nil)
    /// The stream test's records of the frames; nil for every other stream.
    private let probe: StreamTestProbe?

    public var name: String { "AVSampleBufferDisplayLayer" }

    @MainActor public var hostLayer: CALayer { layer }

    public func screenshotBuffer() -> CVPixelBuffer? { renderer.displayedPixelBuffer() }

    @MainActor
    public convenience init(pacing: FramePacing = .phaseLock, fps: Int = 60, options: VideoRenderOptions = VideoRenderOptions()) {
        self.init(pacing: pacing, fps: fps, options: options, probe: nil)
    }

    @MainActor
    init(pacing: FramePacing, fps: Int, options: VideoRenderOptions, probe: StreamTestProbe?) {
        self.probe = probe
        layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = Self.gravity(options.scaleMode)
        renderer = layer.sampleBufferRenderer
        pacer = Mutex(FramePacer(pacing: pacing, fps: fps))
        self.pacing = pacing
        self.fps = fps
        self.options = Mutex(options)
        if pacing != .phaseLock {
            var timebase: CMTimebase?
            CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
            if let timebase {
                CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
                CMTimebaseSetRate(timebase, rate: 1)
                layer.controlTimebase = timebase
            }
        }
    }

    /// The layer's gravity for a scale mode.
    static func gravity(_ mode: VideoScaleMode) -> AVLayerVideoGravity {
        switch mode {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    public func setScaleMode(_ mode: VideoScaleMode) {
        options.withLock { $0.scaleMode = mode }
        DispatchQueue.main.async { [self] in
            layer.videoGravity = Self.gravity(mode)
            if let bounds { placeLayer(in: bounds) }
        }
    }

    /// The view's bounds the layer was last placed in (main thread only).
    private nonisolated(unsafe) var bounds: CGRect?

    /// The layer's frame in [bounds]: the whole view, or with `checkbox_enable_view_top_center` the picture's own
    /// rectangle at the top (the layer's gravity can only center), so Fit leaves its bars below and Fill cuts off the bottom.
    static func frame(in bounds: CGRect, options: VideoRenderOptions) -> CGRect {
        guard options.topAligned, options.scaleMode != .stretch, options.streamWidth > 0, options.streamHeight > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let scaleX = bounds.width / CGFloat(options.streamWidth), scaleY = bounds.height / CGFloat(options.streamHeight)
        let scale = options.scaleMode == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        let width = (CGFloat(options.streamWidth) * scale).rounded(), height = (CGFloat(options.streamHeight) * scale).rounded()
        #if os(macOS)
        // An AppKit view's layer counts from the bottom
        let top = bounds.maxY - height
        #else
        let top = bounds.minY
        #endif
        return CGRect(x: bounds.minX + ((bounds.width - width) / 2).rounded(), y: top, width: width, height: height)
    }

    @MainActor private func placeLayer(in bounds: CGRect) {
        self.bounds = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = Self.frame(in: bounds, options: options.withLock { $0 })
        CATransaction.commit()
    }

    /// The display layer draws no shader: a requested upscaler is unavailable here.
    public func setUpscaler(_ settings: UpscalerSettings) {
        options.withLock { $0.upscaler = settings }
    }

    public var upscalerSettings: UpscalerSettings { options.withLock { $0.upscaler } }

    public var upscalerStatus: UpscalerStatus { upscalerSettings.enabled ? .unavailable : .off }

    @MainActor public func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan {
        let plan = options.withLock { $0 }.refreshPlan(for: display, pacing: pacing, fps: fps)
        vrr.withLock { $0 = plan.vrr }
        // The host streams the plan's rate (Cap FPS at the refresh rate the display really runs): pace at it
        pacer.withLock { $0.retime(fps: Int(plan.streamFrameRate.rounded())) }
        return plan
    }

    @MainActor public func resize(to bounds: CGRect, scale: CGFloat) {
        placeLayer(in: bounds)
    }

    public func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool {
        if renderer.status == .failed {
            renderer.flush()
            pacer.withLock { $0.reset() }
            return false
        }
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let time = pacer.withLock({ $0.presentationTime(arrival: now) })
        if let time { Self.schedule(sample, at: time) }
        renderer.enqueue(sample)
        // The frame is handed to the display now, or for its scheduled time (Android stamps the release)
        frameTimes.withLock { $0.add(time ?? now) }
        // The system decodes and presents out of sight: the client's part ends at the hand-over to it
        let handedOver = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        client.withLock { $0.record(complete: completeAt, handedOver: handedOver) }
        if let probe {
            let stamp = CMSampleBufferGetPresentationTimeStamp(sample)
            probe.displayed(sourceTime: stamp.isNumeric ? stamp.seconds : nil, at: handedOver)
        }
        return true
    }

    /// Takes the "display immediately" mark off and gives the sample its time on the host clock.
    static func schedule(_ sample: CMSampleBuffer, at seconds: Double) {
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionaryRemoveValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque())
        }
        CMSampleBufferSetOutputPresentationTimeStamp(sample, newValue: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000))
    }

    /// The system shows a layer's HDR pictures above standard white only when the layer asks for extended range; the
    /// pictures themselves carry the transfer function and the metadata (``VideoSamples``). tvOS has no such switch:
    /// its output is HDR when the TV is in an HDR mode.
    public func setHDR(_ active: Bool) {
        #if !os(tvOS)
        DispatchQueue.main.async { [self] in layer.wantsExtendedDynamicRangeContent = active }
        #endif
    }

    public func flush() {
        renderer.flush()
        pacer.withLock { $0.reset() }
    }

    /// Drops the frames waiting to be shown but keeps the picture on screen until the next one: Picture in Picture's
    /// window does not go black while its source changes (``PictureInPictureVideo``).
    public func flushKeepingPicture() {
        renderer.flush(removingDisplayedImage: false, completionHandler: nil)
        pacer.withLock { $0.reset() }
    }

    /// A picture decoded outside the system's decoder (PyroWave's) is shown at once.
    public func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        frameTimes.withLock { $0.add(CMClockGetTime(CMClockGetHostTimeClock()).seconds) }
        show(decoded: pixelBuffer)
        let handedOver = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        client.withLock { $0.record(complete: completeAt, handedOver: handedOver) }
        probe?.displayed(sourceTime: sourceTime, at: handedOver)
        return true
    }

    /// Shows a picture another renderer decoded (VideoToolbox's, from ``MetalRenderer``) at once, without decoding it again.
    /// Called on the decoder's thread.
    public func show(decoded pixelBuffer: CVPixelBuffer) {
        let format = decodedFormat.withLock { Self.format(of: pixelBuffer, last: &$0) }
        guard let format, let sample = Self.immediateSample(pixelBuffer, format: format) else { return }
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    /// The description of a decoded picture: `last`, the one made for the picture before, while it matches.
    static func format(of pixelBuffer: CVPixelBuffer, last: inout CMVideoFormatDescription?) -> CMVideoFormatDescription? {
        if last.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: pixelBuffer) }) ?? true {
            last = try? CMVideoFormatDescription(imageBuffer: pixelBuffer)
        }
        return last
    }

    /// A sample of a decoded picture that the layer shows at once (``VideoLayerSink`` hands its pictures over the same way).
    static func immediateSample(_ pixelBuffer: CVPixelBuffer, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        guard let sample = try? CMSampleBuffer(imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: timing) else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    /// The system's own counters: frames it handled (shown and dropped), the dropped ones, and how late the shown ones
    /// were against their time. It does not report decoding or the queue, nor when a frame reached the display. The 1 %
    /// low comes from the frames handed to it, the total latency's client part from their hand-over.
    public func presentationCounters() async -> VideoPresentationCounters? {
        let low = frameTimes.withLock { $0.onePercentLowFPS }
        let vrrActive = vrr.withLock { $0 }
        let clientTime = client.withLock { $0 }
        return await withCheckedContinuation { continuation in
            renderer.loadVideoPerformanceMetrics { metrics in
                continuation.resume(returning: metrics.map {
                    var counters = VideoPresentationCounters(
                        totalFrames: $0.totalNumberOfFrames, droppedFrames: $0.numberOfDroppedFrames,
                        accumulatedDelaySeconds: $0.totalAccumulatedFrameDelay)
                    counters.onePercentLowFPS = low
                    counters.vrr = vrrActive
                    counters.client = clientTime
                    return counters
                })
            }
        }
    }
}
