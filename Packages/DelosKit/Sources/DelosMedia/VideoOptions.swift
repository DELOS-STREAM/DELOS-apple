import Foundation

/// How the picture fills the view (`list_video_scale_mode` of DELOS for Android, `PreferenceConfiguration.ScaleMode`).
public enum VideoScaleMode: String, CaseIterable, Sendable {
    /// The whole picture, as large as fits, black bars where the aspect ratios differ.
    case fit
    /// The whole view, as small as covers it: the picture's edges beyond the view are cut off.
    case fill
    /// The whole view, the picture's aspect ratio ignored.
    case stretch

    /// The stored value's mode; anything unknown is Fit, Android's default.
    public init(value: String) {
        self = Self(rawValue: value) ?? .fit
    }
}

/// The upscaler's methods (DELOS for Android's `UpscalerMode.java`). Declaration order is the stream menu's Mode row
/// order, and ``index`` the renderer's mode number.
public enum UpscalerMode: String, CaseIterable, Sendable {
    /// DELOS Pearl: deblocking, edge-adaptive upscale and gated sharpening (``MetalPearl``).
    case pearl
    /// No scaling: one contrast-adaptive sharpen pass at the stream's own resolution.
    case sharpen

    /// The stored value's mode: `pearl` and `sharpen` as they are; `standard` (MetalFX Spatial, removed on 2026-12-12
    /// once DELOS Pearl was final), the older MetalFX modes and unknown values are DELOS Pearl.
    public init(value: String) {
        self = Self(rawValue: value) ?? .pearl
    }

    /// The mode at a stream menu position, clamped into the list.
    public init(index: Int) {
        let all = Self.allCases
        self = all[max(0, min(all.count - 1, index))]
    }

    /// The position in the stream menu's Mode row; also the bit of the once-per-stream overload notice.
    public var index: Int { Self.allCases.firstIndex(of: self)! }

    /// Whether the mode changes the picture's size (upscaling, or supersampling when the stream already matches the
    /// view). Sharpen only does not: the supersampling quality means nothing to it.
    public var scales: Bool { self != .sharpen }
}

/// DELOS Pearl's neural models (`list_pearl_net`, the Neural model row in Settings and on the stream menu's Upscaler page;
/// DELOS for Android's `PearlNet.java`). Declaration order is the rows' order; a new model (a beta, say) is one more case
/// with its own weights resource.
public enum PearlNet: String, CaseIterable, Sendable {
    /// Nacre 1.2 (owner, 2026-12-13): the net since 2026-12-13.
    case nacre12 = "nacre-1.2"

    /// The model a stream runs when nothing (or a model this build no longer has) is stored.
    public static let `default`: PearlNet = .nacre12

    /// The stored value's model; anything else is ``default``.
    public init(value: String) {
        self = Self(rawValue: value) ?? .default
    }

    /// The model at a row position, clamped into the list.
    public init(index: Int) {
        let all = Self.allCases
        self = all[max(0, min(all.count - 1, index))]
    }

    /// The position in the Neural model rows.
    public var index: Int { Self.allCases.firstIndex(of: self)! }

    /// The model's name, a product name, the same in every language.
    public var label: String {
        switch self {
        case .nacre12: "Nacre 1.2"
        }
    }

    /// The weights resource of DelosMedia (Android `PearlNet.weights`, `delos/nacre.json`).
    var weights: String {
        switch self {
        case .nacre12: "nacre"
        }
    }
}

/// What the stream asks of the upscaler: the rows of Settings → Display (`checkbox_sgsr`, `list_sgsr_quality`,
/// `list_pearl_net`, `seekbar_sgsr_sharpness`, `list_sgsr_supersampling_level`) and of the stream menu's Upscaler page.
public struct UpscalerSettings: Sendable, Equatable {
    public var enabled: Bool
    public var mode: UpscalerMode
    /// The neural model DELOS Pearl runs.
    public var net: PearlNet
    /// 0–100, extra sharpening on top of what the mode does itself (``effectiveSharpness``); the shaders take it as 0–1. The
    /// current mode's: each mode keeps its own (owner, 2026-12-14).
    public var sharpness: Int { didSet { sharpness = Self.clampSharpness(sharpness) } }
    /// The Sharpness each mode had when it was left (Android `PreferenceConfiguration.parkedSharpness`); a mode never left has
    /// none, so it takes over the current value.
    public var parkedSharpness: [UpscalerMode: Int] = [:]
    /// 1 (4/3 of the view, the "1.33×" choice) or 2 (twice the view).
    public var supersamplingLevel: Int { didSet { supersamplingLevel = Self.clampLevel(supersamplingLevel) } }

    public init(
        enabled: Bool = false, mode: UpscalerMode = .pearl, net: PearlNet = .default, sharpness: Int = 0, supersamplingLevel: Int = 1
    ) {
        self.enabled = enabled
        self.mode = mode
        self.net = net
        self.sharpness = Self.clampSharpness(sharpness)
        self.supersamplingLevel = Self.clampLevel(supersamplingLevel)
    }

    /// Switches to [next] (Android `switchUpscalerMode`): the current Sharpness is parked as the old mode's and the new mode's
    /// parked one becomes current.
    public mutating func switchMode(to next: UpscalerMode) {
        guard next != mode else { return }
        parkedSharpness[mode] = sharpness
        if let parked = parkedSharpness[next] { sharpness = parked }
        mode = next
    }

    /// The sharpening the drawing does, 0–100 (Android `MediaCodecDecoderRenderer.effectiveSharpness`; owner,
    /// 2026-12-06): DELOS Pearl always sharpens on its own and draws the setting as more of its detail step
    /// (``NacreNet/sharpnessDetail``, ``NacreNet/sharpnessClarity`` on top of the net's maps); Sharpen only starts from
    /// 50 %, the setting adding up to the other half.
    public var effectiveSharpness: Int { mode == .pearl ? sharpness : 50 + sharpness / 2 }

    /// Clamped into 0–100.
    static func clampSharpness(_ value: Int) -> Int { max(0, min(100, value)) }
    /// 2 and above is 2, anything else 1.
    static func clampLevel(_ value: Int) -> Int { value >= 2 ? 2 : 1 }
}

/// Ambient mode (DELOS-android #174): the black bars of a fitted picture filled with a soft background made from the game
/// itself (`checkbox_ambient_mode`, `list_ambient_style`, `seekbar_ambient_opacity`, `seekbar_ambient_blur`,
/// `checkbox_ambient_remove_letterbox`). Only Fit has bars; Fill and Stretch draw nothing extra.
public struct AmbientSettings: Sendable, Equatable {
    public enum Style: String, CaseIterable, Sendable {
        /// The live picture enlarged to fill the screen, blurred.
        case blur
        /// Light where bright, colourful content touches the picture's edges (``AmbientGlow``).
        case glow

        /// The stored value's style; anything unknown is Blur, the default.
        public init(value: String) {
            self = Self(rawValue: value) ?? .blur
        }
    }

    public static let opacityRange = 5...100
    public static let blurRange = 20...100
    /// The sliders' step, in percent and in pixels.
    public static let step = 5
    /// Blur lifts the colour of its fill a little (the prototype's CSS `saturate(1.15)`).
    public static let blurSaturation: Float = 1.15

    public var enabled: Bool
    public var style: Style
    /// 5–100 %.
    public var opacity: Int { didSet { opacity = Self.clamp(opacity, Self.opacityRange) } }
    /// 20–100 px of a 1920-pixel-wide screen (the prototype's stage): the fill's blur, or how soft Glow's beams are.
    public var blur: Int { didSet { blur = Self.clamp(blur, Self.blurRange) } }
    /// Remove letterboxing (DELOS-android #289): black bars the game draws inside its own picture (a film-like cutscene's,
    /// a 4:3 game's) are cut off and the fill takes their place (``LetterboxDetector``).
    public var removeLetterbox: Bool

    public init(enabled: Bool = false, style: Style = .blur, opacity: Int = 60, blur: Int = 40, removeLetterbox: Bool = false) {
        self.enabled = enabled
        self.style = style
        self.opacity = Self.clamp(opacity, Self.opacityRange)
        self.blur = Self.clamp(blur, Self.blurRange)
        self.removeLetterbox = removeLetterbox
    }

    static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int { max(range.lowerBound, min(range.upperBound, value)) }
}

/// What the upscaler is doing right now, for the stream menu's status pill.
public enum UpscalerStatus: Sendable, Equatable {
    /// Not requested and not running.
    case off
    /// Requested; no picture has been drawn through it yet.
    case starting
    /// Switched off; the picture on screen is still the upscaled one.
    case stopping
    /// Running with this method.
    case on(UpscalerMode)
    /// Requested but impossible here: the display layer renderer has no upscaler, or the upscaler failed (the picture is
    /// drawn directly).
    case unavailable

    /// Starting or stopping: the on/off switch waits.
    public var isChanging: Bool { self == .starting || self == .stopping }
}

/// Android's Variable refresh rate setting (`list_vrr`, `VrrMode.java`).
public enum VariableRefreshRate: String, CaseIterable, Sendable {
    case auto
    case on
    case off

    /// An unknown stored value behaves as Auto, the default.
    public init(value: String) {
        self = Self(rawValue: value) ?? .auto
    }

    /// Whether VRR is active: Auto follows the display's report, On forces it, Off disables it (`VrrMode.resolve`).
    public func resolve(reported: Bool) -> Bool {
        switch self {
        case .on: true
        case .off: false
        case .auto: reported
        }
    }
}

/// Everything about the picture a renderer needs from the settings besides the pacing and the frame rate.
public struct VideoRenderOptions: Sendable, Equatable {
    public var scaleMode: VideoScaleMode
    public var upscaler: UpscalerSettings
    public var frameGeneration: FrameGenerationSettings
    public var vrr: VariableRefreshRate
    /// `checkbox_reduce_refresh_rate`: Balanced prefers the lowest refresh rate that matches the stream.
    public var reduceRefreshRate: Bool
    /// `checkbox_enforce_display_mode`: a display mode that only differs in refresh rate is switched to as a mode.
    public var enforceDisplayMode: Bool
    /// The stream's resolution and frame rate as the settings ask for them (before Cap FPS and the warp factor), for the
    /// refresh rate plan (``DisplayRefreshPlanner``); zero when unknown (the display's own size is used then).
    public var streamWidth: Int
    public var streamHeight: Int
    public var frameRate: Int
    /// The stream asks the host for HDR (a 10-bit format and an HDR display).
    public var hdr: Bool
    /// `checkbox_enable_view_top_center`: a picture that does not fill the view sits at its top, not in its middle.
    public var topAligned: Bool
    /// `checkbox_async_decode`: the Metal renderer's decoder thread runs VideoToolbox asynchronously
    /// (`kVTDecodeFrame_EnableAsynchronousDecompression`), so it hands the next frame on without waiting for the picture;
    /// off, it decodes each frame before the next. Either way the core's receive thread only hands the frame over.
    public var asyncDecode: Bool
    /// Ambient mode in the bars of a fitted picture.
    public var ambient: AmbientSettings
    /// Reduced motion (Settings → Appearance): the renderer's own movements (the letterbox trim) jump instead of easing.
    public var reducedMotion = false
    /// A console's stream: it is paced at the rate its frames really arrive at, which may be 30 under a setting of 60 (``ArrivalRate``).
    public var followsArrivalRate = false

    public init(
        scaleMode: VideoScaleMode = .fit, upscaler: UpscalerSettings = UpscalerSettings(), vrr: VariableRefreshRate = .auto,
        reduceRefreshRate: Bool = false, enforceDisplayMode: Bool = false, streamWidth: Int = 0, streamHeight: Int = 0,
        frameRate: Int = 0, hdr: Bool = false, topAligned: Bool = false, asyncDecode: Bool = false,
        frameGeneration: FrameGenerationSettings = FrameGenerationSettings(), ambient: AmbientSettings = AmbientSettings()
    ) {
        self.scaleMode = scaleMode
        self.upscaler = upscaler
        self.frameGeneration = frameGeneration
        self.vrr = vrr
        self.reduceRefreshRate = reduceRefreshRate
        self.enforceDisplayMode = enforceDisplayMode
        self.streamWidth = streamWidth
        self.streamHeight = streamHeight
        self.frameRate = frameRate
        self.hdr = hdr
        self.topAligned = topAligned
        self.asyncDecode = asyncDecode
        self.ambient = ambient
    }

    /// The refresh rate plan for `display`: `pacing` and `fps` are the renderer's (fps is used when no configured frame
    /// rate is set).
    public func refreshPlan(for display: VideoDisplay, pacing: FramePacing, fps: Int) -> DisplayRefreshPlanner.Plan {
        let configured = frameRate > 0 ? frameRate : fps
        var plan = DisplayRefreshPlanner.plan(DisplayRefreshPlanner.Input(
            display: display, streamWidth: streamWidth > 0 ? streamWidth : display.currentMode.width,
            streamHeight: streamHeight > 0 ? streamHeight : display.currentMode.height, fps: Double(configured), pacing: pacing,
            reduceRefreshRate: reduceRefreshRate, enforceDisplayMode: enforceDisplayMode,
            refreshRateCeiling: display.refreshRateCeiling, vrr: vrr.resolve(reported: display.reportsVariableRefreshRate)))
        plan.hdr = hdr
        return plan
    }
}
