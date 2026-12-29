import CoreMedia
import DelosCore
import Foundation
import Metal
import QuartzCore
import Synchronization
#if os(iOS)
import UIKit
#endif

/// Decodes with VideoToolbox and presents from the display's own clock: decoded pictures wait in a bounded queue,
/// and `CAMetalDisplayLink` supplies a drawable, CPU submission deadline and estimated presentation time.
/// Actual presentation can still be late or skipped; shown-frame counters use the drawable's presented feedback,
/// not queue selection or command-buffer submission.
///
/// The second path of decision L4 and the default (``RendererChoice``). It is where the launch scene's arrival
/// (``LaunchArrival``), the upscalers (DELOS Pearl and Sharpen only: ``MetalUpscaler``), the scale
/// modes, HDR tone mapping (issue #11) and PyroWave (issue #13) draw.
///
/// `CAMetalDisplayLink` exists on iOS and tvOS 17, and on macOS 14 (the app's minimum is 15), so the Mac needs no second
/// display-link kind.
///
/// On Apple TV the pictures go to the system's video layer instead (``Output/videoLayer``, ``VideoLayerSink``): the same
/// pacing and effects, with plain pictures shown as decoded.
public final class MetalRenderer: VideoRenderer {
    /// Where the pictures go.
    public enum Output: Sendable {
        /// A `CAMetalLayer` and its display link.
        case metalLayer
        /// The system's video layer (``VideoLayerSink``, DELOS-apple#103).
        case videoLayer

        /// The video layer on Apple TV, where a Metal layer cannot ask for HDR before tvOS 26; a Metal layer elsewhere.
        public static var platformDefault: Output {
            #if os(tvOS)
            .videoLayer
            #else
            .metalLayer
            #endif
        }
    }

    public var name: String { sink == nil ? "VideoToolbox + Metal" : "VideoToolbox + Metal + AVSampleBufferDisplayLayer" }

    private nonisolated(unsafe) let layer: CAMetalLayer
    /// The video layer the pictures go to instead of ``layer`` (``Output/videoLayer``).
    private let sink: VideoLayerSink?
    private let pipeline: MetalPipeline
    private let fps: Int
    private let pacing: FramePacing
    private let options: VideoRenderOptions
    /// Replaced on the main actor; stopped there or by `deinit`, which may run on any thread.
    private let ticker = RefreshTickerSlot()
    /// The display the link runs on, so a live DELOS Tide change can pick the link's rate again.
    private nonisolated(unsafe) var display: VideoDisplay?

    @MainActor public var hostLayer: CALayer { sink?.layer ?? layer }

    /// Nil when the device has no Metal GPU or the shader library is missing.
    @MainActor
    public convenience init?(
        pacing: FramePacing, fps: Int, options: VideoRenderOptions = VideoRenderOptions(), output: Output = .platformDefault
    ) {
        self.init(pacing: pacing, fps: fps, options: options, output: output, probe: nil)
    }

    /// `probe`: the stream test's records of this renderer's frames (nil: none).
    @MainActor
    init?(pacing: FramePacing, fps: Int, options: VideoRenderOptions, output: Output, probe: StreamTestProbe?) {
        guard let pipeline = MetalPipeline(pacing: pacing, fps: fps, options: options, probe: probe) else { return nil }
        #if os(macOS)
        // The Mac keeps the Metal layer: the video layer's refreshes need a CADisplayLink of their own (VideoLayerTicker)
        sink = nil
        #else
        if output == .videoLayer {
            guard let sink = VideoLayerSink(device: pipeline.drawer.device, library: pipeline.drawer.cache.library) else {
                return nil
            }
            sink.setScaleMode(options.scaleMode)
            self.sink = sink
        } else {
            sink = nil
        }
        #endif
        self.pipeline = pipeline
        self.fps = fps
        self.pacing = pacing
        self.options = options
        layer = CAMetalLayer()
        layer.device = pipeline.drawer.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
        layer.presentsWithTransaction = false
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.colorspace = CGColorSpace(name: ColorConversion().layerColorSpaceName)
        if let sink {
            // The video layer shows the decoded format: the Release log says which one, once per change
            let name = name
            pipeline.observeConversion { conversion, _ in
                DispatchQueue.main.async {
                    StreamVideoLog.standard.layer(
                        renderer: name, pixelFormat: "decoded \(conversion.bitDepth)-bit",
                        drawableSize: sink.pixelSize.map { CGSize(width: $0.width, height: $0.height) } ?? .zero,
                        colorSpace: conversion.layerColorSpaceName as String)
                }
            }
        } else {
            // A stream whose colours differ from the default (BT.2020, HDR) retags the layer at its first picture
            let retag = LayerRetagger(layer)
            pipeline.observeConversion { conversion, hdr in retag.apply(conversion, hdr: hdr) }
        }
    }

    deinit {
        ticker.replace(with: nil)
        pipeline.invalidate()
    }

    public func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool {
        pipeline.enqueue(sample, completeAt: completeAt)
    }

    public func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        pipeline.enqueue(decoded: pixelBuffer, sourceTime: sourceTime, decodeSeconds: decodeSeconds, completeAt: completeAt)
    }

    public func screenshotBuffer() -> CVPixelBuffer? { pipeline.screenshotBuffer() }

    public func flush() {
        pipeline.flush()
        sink?.flush()
    }

    public func startArrival(duration: Double, hidden: Bool) {
        pipeline.startArrival(duration: duration, hidden: hidden)
    }

    public func cancelArrival() {
        pipeline.cancelArrival()
    }

    public func presentationCounters() async -> VideoPresentationCounters? {
        pipeline.counters()
    }

    public func cumulativeCounters() async -> VideoPresentationCounters? {
        pipeline.counters(closingWindows: false)
    }

    public var abFrames: AbFrames? { pipeline.abFrames }

    /// Only a Metal layer's drawables say when they were shown, and the simulator's do not.
    public var reportsPresentation: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        sink == nil
        #endif
    }

    public func setScaleMode(_ mode: VideoScaleMode) {
        pipeline.setScaleMode(mode)
        sink?.setScaleMode(mode)
    }
    public func setAmbient(_ settings: AmbientSettings) { pipeline.setAmbient(settings) }
    public func setUpscaler(_ settings: UpscalerSettings) { pipeline.setUpscaler(settings) }
    public func setPearlQuality(_ quality: PearlQuality?) { pipeline.setPearlQuality(quality) }
    public var upscalerSettings: UpscalerSettings { pipeline.upscaler }
    public var upscalerStatus: UpscalerStatus { pipeline.upscalerStatus }
    public var isSupersampling: Bool { pipeline.isSupersampling }
    public var supportsFrameGeneration: Bool { true }
    public var frameGenerationSettings: FrameGenerationSettings { pipeline.frameGeneration }
    public func setFrameGeneration(_ settings: FrameGenerationSettings) {
        let changed = settings.enabled != pipeline.frameGeneration.enabled
        pipeline.setFrameGeneration(settings)
        // Generated frames need the display's fastest refresh; without them the plan's own rate saves power again.
        guard changed else { return }
        Task { @MainActor [self] in
            if let display { _ = attached(to: display) }
        }
    }
    public var frameBudget: FrameBudgetTally { pipeline.frameBudget }

    /// Called with every decoded picture, on the decoder's or VideoToolbox's thread (``PictureInPictureVideo`` shows them in
    /// its layer).
    public func observeDecoded(_ body: (@Sendable (CVPixelBuffer) -> Void)?) {
        pipeline.observeDecoded(body)
    }

    /// iPhone Duo: until the next picture comes, the last one keeps its shape on a surface that changed with the pose, and on one as wide as before
    /// (the upright device bends, Ambient mode's bars around the picture) its size too. Elsewhere it fills the surface, as it always has (a
    /// window dragged by its edge).
    @MainActor public static var keepsShape = false

    @MainActor public func resize(to bounds: CGRect, scale: CGFloat) {
        if let sink {
            sink.resize(to: bounds, scale: scale)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let width = layer.bounds.width
        layer.frame = bounds
        layer.contentsScale = scale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if size.width > 0, size.height > 0 {
            if Self.keepsShape, layer.drawableSize.width > 0, layer.drawableSize != size {
                layer.contentsGravity = width == bounds.width ? .center : .resizeAspect
                // A picture is presented at once, the layer's frame with the layout: a picture in the new size must not come before its frame. The main
                // queue may be served before the layout is committed, so this waits for the commit itself (Core Animation's, at 2 000 000)
                let committed = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 2_000_001) { [layer] _, _ in
                    layer.drawableSize = CGSize(width: (layer.bounds.width * layer.contentsScale).rounded(), height: (layer.bounds.height * layer.contentsScale).rounded())
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), committed, .commonModes)
            } else {
                if layer.drawableSize.width > 0, layer.drawableSize != size { layer.contentsGravity = .resize }
                layer.drawableSize = size
            }
        }
        CATransaction.commit()
    }

    /// Starts the display link at the plan's frame rate (Android's `Surface.setFrameRate`): the highest refresh rate the
    /// stream divides, the stream's own rate when the refresh rate may be reduced, or with VRR. ProMotion screens slow down
    /// when nothing asks for more.
    @MainActor public func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan {
        self.display = display
        var plan = options.refreshPlan(for: display, pacing: pacing, fps: fps)
        // DELOS Tide shows generated frames between the stream's: the link runs at the display's fastest refresh.
        if pipeline.frameGeneration.enabled {
            let fastest = display.supportedModes.filter {
                $0.width == display.currentMode.width && $0.height == display.currentMode.height
            }.map(\.refreshRate).max() ?? display.currentMode.refreshRate
            plan.surfaceFrameRate = min(max(plan.surfaceFrameRate, fastest), display.refreshRateCeiling)
        }
        pipeline.setVRR(plan.vrr)
        // The host streams the plan's rate (Cap FPS at the refresh rate the display really runs): pace at it
        pipeline.retime(fps: Int(plan.streamFrameRate.rounded()))
        pipeline.setLinkFrameRate(plan.surfaceFrameRate)
        ticker.replace(with: refreshes(at: plan.surfaceFrameRate, on: display))
        // The refresh that waits for its frame belongs to the display link that just stopped: it gives its drawable back
        pipeline.endWaitingRefresh()
        return plan
    }

    @MainActor public func detached() {
        display = nil
        ticker.replace(with: nil)
        pipeline.endWaitingRefresh()
    }

    /// The refreshes of `display` at `frameRate`, not started yet.
    @MainActor private func refreshes(at frameRate: Double, on display: VideoDisplay) -> any RefreshTicking {
        let tick: @Sendable (RefreshTick) -> Void = { [pipeline] in pipeline.tick($0) }
        #if os(macOS)
        let presentation = MacPresentation.choose(
            pacing: pacing, frameGeneration: pipeline.frameGeneration.enabled, asksForDrawables: MacPresentation.asksForDrawables)
        if presentation == .drawable, let link = DrawableTicker(layer: layer, display: display, frameRate: frameRate, handler: tick) {
            DiagLog.i("Video", "Mac presentation: drawables")
            return link
        }
        DiagLog.i("Video", "Mac presentation: display link")
        #else
        if let sink { return VideoLayerTicker(sink: sink, frameRate: frameRate, handler: tick) }
        #endif
        return MetalDisplayLinkTicker(layer: layer, frameRate: frameRate, handler: tick)
    }
}

/// Calls back at every refresh of the display, from a thread of its own (the main thread is busy with the interface and
/// would add its jitter to the pictures).
///
/// Requests two frames of rendering latency; the system may grant more. `targetTimestamp` is the CPU deadline for
/// requesting presentation, not the GPU's completion deadline. `targetPresentationTimestamp` estimates when the
/// picture will appear. Crossing either estimate does not by itself prove why callbacks were missed.
/// Timed-present variants are not supported for display-link drawables.
final class MetalDisplayLinkTicker: NSObject, CAMetalDisplayLinkDelegate, RefreshTicking, @unchecked Sendable {
    private let handler: @Sendable (RefreshTick) -> Void
    private let nominal: Double
    private let frameRate: Float
    private nonisolated(unsafe) let layer: CAMetalLayer
    private let thread = RefreshThread()
    private var lastPresentation: Double?
    private var refresh: Double

    init(layer: CAMetalLayer, frameRate: Double, handler: @escaping @Sendable (RefreshTick) -> Void) {
        self.layer = layer
        self.handler = handler
        self.frameRate = Float(max(frameRate, 1))
        nominal = 1 / max(frameRate, 1)
        refresh = nominal
    }

    func start() {
        thread.start { [self] runLoop in
            #if os(macOS)
            // ``DrawableTicker`` may have run on this layer before
            layer.maximumDrawableCount = 3
            #endif
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self
            link.preferredFrameRateRange = CAFrameRateRange(minimum: frameRate, maximum: frameRate, preferred: frameRate)
            link.preferredFrameLatency = 2
            link.add(to: runLoop, forMode: .default)
            return { link.invalidate() }
        }
    }

    func stop(then: @escaping @Sendable () -> Void) { thread.stop(then: then) }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        thread.callback {
            let presentation = update.targetPresentationTimestamp
            if let last = lastPresentation {
                let delta = presentation - last
                // A missing callback multiplies the delta; retain the nominal refresh in that case.
                if delta > 0.5 * nominal, delta < 1.5 * nominal { refresh = delta }
            }
            lastPresentation = presentation
            handler(RefreshTick(
                presentation: presentation, refresh: refresh, drawable: update.drawable, deadline: update.targetTimestamp))
        }
    }
}

/// Retags the layer's colour space from the render thread: the layer is touched on the main queue only.
final class LayerRetagger: @unchecked Sendable {
    private weak var layer: CAMetalLayer?

    init(_ layer: CAMetalLayer) {
        self.layer = layer
    }

    func apply(_ conversion: ColorConversion, hdr: HDRPictureInfo?) {
        DispatchQueue.main.async { [self] in
            guard let layer else { return }
            Self.configure(layer, conversion: conversion, hdr: hdr)
            StreamVideoLog.standard.layer(
                renderer: "VideoToolbox + Metal", pixelFormat: Self.formatName(layer.pixelFormat), drawableSize: layer.drawableSize,
                colorSpace: layer.colorspace?.name as String?)
        }
    }

    /// The drawable formats' names for the Release log.
    static func formatName(_ format: MTLPixelFormat) -> String {
        switch format {
        case .bgra8Unorm: "bgra8Unorm"
        case .bgr10a2Unorm: "bgr10a2Unorm"
        case .rgba16Float: "rgba16Float"
        default: "\(format.rawValue)"
        }
    }

    /// The drawable format for `conversion`'s pictures. PQ/HLG stay encoded in the shader (every value is a code value in
    /// 0...1), so a 10-bit unsigned-normalised drawable holds a 10-bit stream exactly, at half the bandwidth and memory of
    /// half float (4 instead of 8 bytes a pixel, 33 instead of 66 MB per 4K drawable): Apple's pairing for PQ-encoded
    /// output (game-porting-toolkit, presenting-metal-drawables/references/hdr-colorspace.md: `bgr10a2Unorm` with
    /// `itur_2100_PQ`), as moonlight-qt's vt_metal.mm does. SDR stays 8-bit.
    static func drawableFormat(_ conversion: ColorConversion) -> MTLPixelFormat {
        conversion.isHDR ? .bgr10a2Unorm : .bgra8Unorm
    }

    /// Not on an iPhone in HDR: iOS 27.2 mirrors a layer with HDR10 metadata top to bottom in a screenshot made with the buttons when its
    /// drawables are framebuffer only, and leaves it right when they are not (DELOS-apple#111, a probe app on an iPhone 14 Pro Max).
    static func framebufferOnly(isHDR: Bool, phone: Bool) -> Bool { !(isHDR && phone) }

    @MainActor
    private static func framebufferOnly(isHDR: Bool) -> Bool {
        #if os(iOS)
        framebufferOnly(isHDR: isHDR, phone: UIDevice.current.userInterfaceIdiom == .phone)
        #else
        framebufferOnly(isHDR: isHDR, phone: false)
        #endif
    }

    /// PQ/HLG stay encoded in the shader; Core Animation interprets the matching color-space tag exactly once.
    @MainActor
    static func configure(_ layer: CAMetalLayer, conversion: ColorConversion, hdr: HDRPictureInfo? = nil) {
        layer.pixelFormat = drawableFormat(conversion)
        layer.framebufferOnly = framebufferOnly(isHDR: conversion.isHDR)
        #if !os(tvOS)
        // tvOS has no such switch: its output is HDR when the TV is in an HDR mode
        layer.wantsExtendedDynamicRangeContent = conversion.isHDR
        layer.edrMetadata = edrMetadata(conversion, hdr: hdr)
        #endif
        layer.colorspace = CGColorSpace(name: conversion.layerColorSpaceName)
    }

    #if !os(tvOS)
    /// What the display needs to map the pictures: the host's mastering volume and content light level for HDR10 (PQ;
    /// PQ stays encoded in the shader, so one unit of the layer is 10,000 nits), the HLG description for HLG, nothing for
    /// SDR. A PQ picture without mastering info (a PlayStation console sends none) gets HDR10 metadata for a 1,000-nit
    /// master, so the system tone-maps it to the panel: without any, PQ went to the panel unmapped and everything above the
    /// panel's headroom was blown out (Android: `setHdrMode(true, null)`, where the system's HDR10 mapping applies).
    static func edrMetadata(_ conversion: ColorConversion, hdr: HDRPictureInfo?) -> CAEDRMetadata? {
        switch conversion.transfer {
        case .sdr: nil
        case .hlg: CAEDRMetadata.hlg
        case .pq:
            hdr.map {
                CAEDRMetadata.hdr10(
                    displayInfo: $0.masteringDisplayColorVolume, contentInfo: $0.contentLightLevelInfo, opticalOutputScale: 10_000)
            } ?? CAEDRMetadata.hdr10(minLuminance: defaultMinNits, maxLuminance: defaultMaxNits, opticalOutputScale: 10_000)
        }
    }

    /// The mastering range assumed for a PQ picture that came without one (an HDR10 game master's usual 0.005 to 1,000 nits).
    static let defaultMinNits: Float = 0.005, defaultMaxNits: Float = 1_000
    #endif
}
