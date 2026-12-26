import SwiftUI

/// How the window's shape relates to the 16:9 the specification is drawn for (`StageShape` in DELOS for Android).
public enum StageShape: Sendable {
    /// Wider than 16:9 (iPhone in landscape).
    case wide
    /// 16:9 within ``Stage/standardTolerance``.
    case standard
    /// Narrower than 16:9, down to 4:3 (iPad).
    case tall
    /// Too few stage pixels across for the standard layout, or squarish.
    case compact
}

/// What sizes the stage besides the window (Android `ui/StagePlanner.kt · StageSizing`): the panel's physical size and
/// Settings → Appearance → Interface scale.
public struct StageSizing: Equatable, Sendable {
    /// Millimetres per point on the window's panel (``PanelSize``); nil where it is unknown or the panel is not held in the
    /// hands (Apple TV, a Mac): the stage then follows points alone, as before.
    public var mmPerPoint: Double?
    /// The interface size: 1 is Automatic, 0.8–1.2 a smaller or larger interface (`InterfaceSize` in DelosData).
    public var size: Double
    /// The share of the window's 1920 × 1080 fit a stage pixel takes where the panel's size is unknown (``mmPerPoint`` nil);
    /// the app passes ``platformFitShare``.
    public var fitShare: Double

    public init(mmPerPoint: Double? = nil, size: Double = 1, fitShare: Double = 1) {
        self.mmPerPoint = mmPerPoint
        self.size = size
        self.fitShare = fitShare
    }

    /// The Mac's screen is a monitor or a TV of unknown size, looked at like an iPad: its stage gets the iPad Pro 13-inch's
    /// density at Automatic, about 2290 stage pixels across a 1920-point-wide window instead of 1920 (owner, 2026-12-20: on a
    /// 55-inch TV the Mac's interface was larger than the iPad's).
    public static let macFitShare = 0.84
    /// Apple TV: a TV is the largest screen DELOS runs on, so every screen takes its tablet layout with all of its information, as on
    /// an iPad (owner, 2026-12-24). Android's TV takes .8 (`StagePlanner.kt · TV_FIT_SHARE`: 2400 × 1350 stage pixels) and draws to the
    /// screen's edges. Apple TV keeps its title-safe area (``Stage/tvTitleSafeArea``, 60 points above and below), so the stage is larger by
    /// it: the same layout stands inside that frame. The one number for it; ``Stage/tvMinimumText`` follows.
    public static let tvFitShare = 0.684
    /// ``macFitShare`` on the Mac, ``tvFitShare`` on Apple TV, the whole fit elsewhere.
    public static var platformFitShare: Double {
        #if os(macOS)
        macFitShare
        #elseif os(tvOS)
        tvFitShare
        #else
        1
        #endif
    }
}

/// The design canvas. Every size of the specification (DELOS for Android) is given in pixels of a 1920 × 1080 stage;
/// ``px(_:)`` turns such a size into points. The port of `StagePlanner` in DELOS for Android (`ui/StagePlanner.kt · plan`):
///
/// - The stage grows with the window: `fit = min(w / 1920, h / 1080)` fits 1920 × 1080 inside it, and the other axis
///   holds more stage pixels (4:3 is 1920 × 1440).
/// - **Legibility floor** where the panel's size is unknown (Apple TV, a Mac): one stage pixel is never smaller than
///   ``minPointsPerPixel`` (0.43). The reference is the AYN Odin 2 Portal, where DELOS was designed: one stage pixel is
///   0.4336 dp there. Points and Android's dp are both about 1/160 inch, so the floor carries over unchanged.
/// - **Physical size** (owner, 2026-12-18; docs/DESIGN_SYSTEM.md L14 of DELOS for Android): where the panel's real size is
///   known (``StageSizing/mmPerPoint``: iPhone, iPad), a stage pixel is as large as on the Odin, ``referenceMmPerPixel``.
///   A window with more room grows the stage up to ``maxPhysical(inches:)`` of that size: a handheld's text at most 120 %
///   (``maxPhysical``), a tablet's, held further away, at most 145 % (``maxPhysicalTablet``; owner, 2026-12-18, #306);
///   beyond it the stage holds more stage pixels. The stage never gets smaller than ``minStageWidth`` × ``minStageHeight``:
///   below it the text gets smaller instead. ``StageSizing/size`` (the interface scale) scales the whole result, the stage
///   reflowing with it.
public struct Stage: Equatable, Sendable {
    public static let designWidth = 1920.0
    public static let designHeight = 1080.0
    /// Minimum points per stage pixel where the panel's size is unknown: 0.43, 0.8 % below the Odin 2 Portal's 832.5 dp /
    /// 1920 = 0.4336 (`StagePlanner.MIN_DP_PER_PX`).
    public static let minPointsPerPixel = 0.43
    /// A stage pixel on the Odin 2 Portal's panel (1920 px across 152.9 mm, xdpi 318.976): millimetres
    /// (`StagePlanner.REFERENCE_MM_PER_PX`).
    public static let referenceMmPerPixel = 25.4 / 318.976
    /// The largest physical size of a stage pixel when the window has room for more, as a share of
    /// ``referenceMmPerPixel``: a handheld's, under ``tabletRampFrom`` inches across (`StagePlanner.MAX_PHYSICAL`).
    public static let maxPhysical = 1.2
    /// ``maxPhysical`` of a tablet (``tabletInches`` across and more): it is held further away than a handheld (owner,
    /// 2026-12-18, #306; `StagePlanner.MAX_PHYSICAL_TABLET`).
    public static let maxPhysicalTablet = 1.45
    /// Between these diagonals (inches) the cap rises linearly from ``maxPhysical`` to ``maxPhysicalTablet``, so no panel
    /// size makes the text jump (`StagePlanner.TABLET_RAMP_FROM`, `TABLET_INCHES`).
    public static let tabletRampFrom = 8.0
    public static let tabletInches = 9.0
    /// How far under ``referenceMmPerPixel`` a stage pixel may be before the stage shrinks: 1 %, so panels within a hair of
    /// the Odin keep the exact 1920 × 1080 fit and its layouts (`StagePlanner.PHYSICAL_TOLERANCE`).
    public static let physicalTolerance = 0.99
    /// The smallest stage, stage pixels: the compact layouts' verified room (the 3:2 Pocket Micro's 1080 × 720). Smaller
    /// windows shrink the text instead (`StagePlanner.MIN_STAGE_WIDTH`, `MIN_STAGE_HEIGHT`).
    public static let minStageWidth = 1080.0
    public static let minStageHeight = 720.0
    /// A stage narrower than this (stage pixels) is ``StageShape/compact``.
    public static let compactWidth = 1500.0
    /// A stage lower than this (stage pixels) is ``StageShape/compact`` too: an iPhone in landscape (owner, 2026-12-18; Android
    /// `StagePlanner.COMPACT_STAGE_HEIGHT`).
    public static let compactHeight = 960.0
    /// Relative tolerance around 16:9 that still counts as standard.
    public static let standardTolerance = 0.03
    /// The narrow end of ``StageShape/tall``: 4:3.
    public static let tallLimit = 4.0 / 3.0

    /// Points per stage pixel.
    public let scale: Double
    /// The stage's size in stage pixels.
    public let width: Double
    public let height: Double
    public let shape: StageShape
    /// The safe area (notch, Dynamic Island, home indicator, TV overscan) in stage pixels on each edge.
    public let safe: EdgeInsets
    /// The smallest text or icon size in points ``tpx(_:)`` gives (0: none). On Apple TV the caption sizes of the design, which was
    /// made for a handheld, are hard to read from the sofa, so they are raised to ``tvMinimumText``; elsewhere to ``smallestText(scale:)``.
    public let minimumText: Double
    /// What the status bar of the screen in this stage can show, for its ``contentArea(_:_:reach:)`` (the shell sets it per
    /// screen, ``ScreenBarReach``; Android `StageMetrics.barReach`).
    public internal(set) var barReach: BarReach = .pills
    /// iPhone Duo's room above and below the content (``Duo/stage(in:rail:)``); nil on every other device.
    public private(set) var duo: DuoInsets?
    /// No hint bar stands on this stage: the half above the fold of iPhone Duo's clamshell, whose hint bar is below it.
    public internal(set) var footerless = false
    /// iPhone Duo's upright or bent inner display (``duoSide``). A flag, not the value: a stored `Double?` made every device's stage larger, and with
    /// it Home on an iPad launched upright kept the 10 pt top inset of its turn to landscape (iPadOS 27.2 simulator).
    var hasDuoSide = false
    /// The content's side on iPhone Duo's upright and bent inner display, the header's own; nil elsewhere. Where a focused element ends, its ring
    /// included.
    public var duoSide: Double? { hasDuoSide ? StatusBarLayout.edge(safe: 0) : nil }

    /// The smallest text size on this platform where it is one size on every stage: ``tvMinimumText`` on tvOS; elsewhere nil, the
    /// stage's own (``smallestText(scale:)``).
    public static let platformMinimumText: Double? = {
        #if os(tvOS)
        tvMinimumText
        #else
        nil
        #endif
    }()
    /// The smallest text and icon size on iPhone, iPad and the Mac: 11 points, the smallest Apple's guidelines name (owner's rule for
    /// small text, 2026-12-24, after a player found it "teeny tiny"; `StagePlanner.MIN_TEXT`).
    public static let smallestPoints = 11.0
    /// ``smallestPoints`` never makes a text larger than this, stage pixels: where a stage pixel is smaller than on the Odin (a small
    /// interface scale) a larger one would break the compact layouts and leave no difference between a note and the row it belongs to
    /// (`StagePlanner.MAX_MIN_TEXT`).
    public static let maxSmallestText = 26.0

    /// The smallest text on a stage of [scale] points per stage pixel, points. A fixed size on the screen, whatever the interface scale.
    public static func smallestText(scale: Double) -> Double { min(smallestPoints, maxSmallestText * scale) }
    /// 24 stage pixels at the Automatic interface scale, whatever the TV's stage is (``StageSizing/tvFitShare``): every layout was made
    /// with that floor. Under the 23 points Apple's tvOS guidelines name as the smallest size, over Android's TV, which has no floor.
    public static let tvMinimumText = 24.0 * StageSizing.tvFitShare

    /// The title-safe area of Apple TV in points (60 above and below, 90 at the sides), which content keeps within: the
    /// system's safe area there is 60 and 80 and falls short of it.
    public static let tvTitleSafeArea = EdgeInsets(top: 60, leading: 90, bottom: 60, trailing: 90)
    public static let platformMinimumSafeArea: EdgeInsets = {
        #if os(tvOS)
        tvTitleSafeArea
        #else
        EdgeInsets()
        #endif
    }()

    /// The system's safe area, at least [minimum] on each edge.
    public static func safeArea(system: EdgeInsets, minimum: EdgeInsets) -> EdgeInsets {
        EdgeInsets(top: max(system.top, minimum.top), leading: max(system.leading, minimum.leading),
                   bottom: max(system.bottom, minimum.bottom), trailing: max(system.trailing, minimum.trailing))
    }

    /// - Parameters:
    ///   - sizing: the panel's physical size and the interface scale (``StageSizing``).
    ///   - minimumText: the smallest text size in points, see ``minimumText``; nil: ``smallestText(scale:)``.
    public init(size: CGSize, safeArea: EdgeInsets = EdgeInsets(), sizing: StageSizing = StageSizing(), minimumText: Double? = Stage.platformMinimumText) {
        guard size.width > 0, size.height > 0 else {
            self.init(scale: 1, width: Self.designWidth, height: Self.designHeight, safe: EdgeInsets(), minimumText: minimumText ?? Self.smallestText(scale: 1))
            return
        }
        let fit = min(size.width / Self.designWidth, size.height / Self.designHeight)
        // The window's diagonal in inches: the panel's, as the app runs in full screen (StagePlanner.kt · plan)
        let inches = sizing.mmPerPoint.map { hypot(size.width, size.height) * $0 / 25.4 } ?? 0
        let share = sizing.mmPerPoint == nil ? sizing.fitShare : 1
        let unit = min(Self.automatic(fit: fit * share, mmPerPoint: sizing.mmPerPoint, inches: inches) * sizing.size,
                       size.width / Self.minStageWidth, size.height / Self.minStageHeight)
        self.init(
            scale: unit,
            width: Self.snap(size.width / unit, Self.designWidth),
            height: Self.snap(size.height / unit, Self.designHeight),
            safe: EdgeInsets(top: safeArea.top / unit, leading: safeArea.leading / unit,
                             bottom: safeArea.bottom / unit, trailing: safeArea.trailing / unit),
            minimumText: minimumText ?? Self.smallestText(scale: unit)
        )
    }

    /// iPhone Duo's stage for a part of its window [size] points large ([unit] points per stage pixel, the same in every pose). No text on
    /// it is under 11 points.
    init(duo: DuoInsets?, size: CGSize, unit: Double, safe: EdgeInsets) {
        self.init(scale: unit, width: size.width / unit, height: size.height / unit, shape: .compact, safe: safe, minimumText: Self.duoMinimumText)
        self.duo = duo
    }

    /// The smallest text on iPhone Duo, points (Apple's guidelines name 11).
    static let duoMinimumText = 11.0

    private init(scale: Double, width: Double, height: Double, shape: StageShape? = nil, safe: EdgeInsets, minimumText: Double) {
        self.scale = scale
        self.width = width
        self.height = height
        self.shape = shape ?? Self.classify(width: width, height: height, sideInsets: safe.leading + safe.trailing)
        self.safe = safe
        self.minimumText = minimumText
    }

    /// Points per stage pixel at the Automatic interface size for a window whose 1920 × 1080 fit is [fit]: on a panel of
    /// known size, [inches] across, the Odin's physical stage pixel, growing with the window up to
    /// ``maxPhysical(inches:)`` of it; otherwise the fit, never under ``minPointsPerPixel`` (`StagePlanner.automatic`).
    public static func automatic(fit: Double, mmPerPoint: Double?, inches: Double) -> Double {
        guard let mmPerPoint, mmPerPoint > 0 else { return max(fit, minPointsPerPixel) }
        let reference = referenceMmPerPixel / mmPerPoint
        return min(max(fit, reference * physicalTolerance), reference * maxPhysical(inches: inches))
    }

    /// How large a stage pixel may grow on a panel [inches] across, as a share of ``referenceMmPerPixel``: ``maxPhysical``
    /// on a handheld, ``maxPhysicalTablet`` from ``tabletInches`` up, a linear ramp between ``tabletRampFrom`` and
    /// ``tabletInches`` (`StagePlanner.maxPhysical`).
    public static func maxPhysical(inches: Double) -> Double {
        let t = min(max((inches - tabletRampFrom) / (tabletInches - tabletRampFrom), 0), 1)
        return maxPhysical + (maxPhysicalTablet - maxPhysical) * t
    }

    /// The limiting axis is exactly 1920 or 1080, not w / (w / 1920) with its rounding error.
    private static func snap(_ value: Double, _ target: Double) -> Double { abs(value - target) < 0.01 ? target : value }

    /// [sideInsets]: the safe area at the left and right together. Content keeps clear of it, so a stage whose width
    /// without it is under ``compactWidth`` is compact: iPhone Duo's outer display keeps 84 points beside its camera on one
    /// side only (195 of its 1573 stage pixels). Every other iPhone stays as wide as before (the 13 mini: 1656 of 1888),
    /// and DELOS for Android, whose devices had no such inset yet, counts the whole stage.
    public static func classify(width: Double, height: Double, sideInsets: Double = 0) -> StageShape {
        let aspect = width / height
        let standard = 16.0 / 9.0
        if width - sideInsets < compactWidth || height < compactHeight { return .compact }
        if abs(aspect - standard) <= standard * standardTolerance { return .standard }
        if aspect > standard { return .wide }
        if aspect >= tallLimit * (1 - standardTolerance) { return .tall }
        return .compact
    }

    public var compact: Bool { shape == .compact }

    /// The shorter side in points from which a window is large (``largeWindow``): every iPhone's window is at most 440 points
    /// on its shorter side (outer display of iPhone Duo: 466 × 678), an iPad's at least 744 (iPad mini), the inner display
    /// of iPhone Duo 669.
    public static let largeWindowSide = 600.0

    /// The window is large enough for the iPad's layouts (the floating side menu): its shorter side has at least
    /// ``largeWindowSide`` points. Decided by size, never by the device, so iPhone Duo gets them on its inner display and
    /// an iPad in a small window does not.
    public var largeWindow: Bool { min(width, height) * scale >= Self.largeWindowSide }

    /// The lowest ``compactScale`` (`Compact.MIN_SCALE` of DELOS for Android).
    public static let minCompactScale = 0.62

    /// The one scale of the non-text elements on a compact stage (covers, discs, avatars, gaps): the stage's height against
    /// the 1080 of the design, never under ``minCompactScale``; exactly 1 on every other shape. Text keeps its size.
    public var compactScale: Double {
        compact && duo == nil ? min(max(height / Self.designHeight, Self.minCompactScale), 1) : 1
    }

    /// A size in stage pixels, in points.
    public func px(_ value: Double) -> CGFloat { CGFloat(value * scale) }

    /// A text or icon size in stage pixels, in points (Android's `tpx`): it follows the stage (its physical sizing and the
    /// interface scale), never the system's text size, so the layout stays identical to the prototype.
    public func tpx(_ value: Double) -> CGFloat { CGFloat(max(value * scale, minimumText)) }

    /// A text size in stage pixels as ``tpx(_:)`` draws it (the platform's smallest text size included): what a fit counts
    /// for a line of that text.
    public func textStagePx(_ value: Double) -> Double { max(value, minimumText / scale) }

    /// The stage of a bar zoomed as a whole by [zoom] (Android's `ZoomedBar`, the prototype's CSS zoom): a stage pixel is
    /// [zoom] times larger, so the bar has as many stage pixels across as the zoomed bar really has room for. The layout
    /// family stays the window's.
    public func zoomed(by zoom: Double) -> Stage {
        var zoomed = Stage(
            scale: scale * zoom, width: width / zoom, height: height / zoom, shape: shape,
            safe: EdgeInsets(top: safe.top / zoom, leading: safe.leading / zoom,
                             bottom: safe.bottom / zoom, trailing: safe.trailing / zoom),
            minimumText: minimumText)
        zoomed.barReach = barReach
        zoomed.duo = duo
        zoomed.footerless = footerless
        return zoomed
    }
}

extension EnvironmentValues {
    @Entry public var stage = Stage(size: CGSize(width: Stage.designWidth, height: Stage.designHeight))
}

/// Measures the whole window and its safe area and provides the matching ``Stage`` to its content, which fills the
/// window (edge-anchored content keeps clear of ``Stage/safe`` itself, as on Android).
public struct StageReader<Content: View>: View {
    private let content: Content
    private let size: Double
    @State private var safeArea = EdgeInsets()
    @Environment(\.displayScale) private var displayScale

    /// - Parameter size: the interface scale's factor, `Appearance.stageSize` (1: Automatic).
    public init(size: Double = 1, @ViewBuilder content: () -> Content) {
        self.size = size
        self.content = content()
    }

    /// Debug builds: `-DelosStage <width>x<height>` lays the interface out in a window of that size in points, centered in
    /// the real one, to look at a compact or tall stage on a screen that has none (without the real screen's safe area).
    /// The panel's physical size stays the real one's.
    private static func debugSize(in size: CGSize) -> CGSize {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "DelosStage") {
            let parts = text.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { return CGSize(width: min(parts[0], size.width), height: min(parts[1], size.height)) }
        }
        #endif
        return size
    }

    public var body: some View {
        ZStack {
            // Measures the safe area: this layer respects it, the content below ignores it. Not the keyboard's: the stage and
            // every screen keep their layout while typing (a stage that shrank under the keyboard laid the whole interface out
            // again, moved the hint bar up and squeezed an open dialog down to its buttons, iPhone landscape); whatever holds a
            // text field stands above the keyboard itself (DialogLayer, RowPopover)
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
            GeometryReader { proxy in
                let size = Self.debugSize(in: proxy.size)
                content
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    // A debug window (`-DelosStage`) is not at the screen's edges: the real cutout is not its safe area
                    .environment(\.stage, Stage(
                        size: size, safeArea: size == proxy.size ? Stage.safeArea(system: safeArea, minimum: Stage.platformMinimumSafeArea) : EdgeInsets(),
                        sizing: StageSizing(mmPerPoint: PanelSize.current(displayScale: displayScale), size: self.size,
                                           fitShare: StageSizing.platformFitShare)))
            }
            .ignoresSafeArea()
        }
        // The stage itself is not shortened by the keyboard either (its parent's keyboard avoidance would)
        .ignoresSafeArea(.keyboard)
    }
}

/// The status bar and the hint bars are drawn larger than the rest of the stage (owner, 2026-12-18; Android
/// `ui/BarZoom.kt`): at the reference size the rows and the layouts read well, but the bars (the logo, the top navigation,
/// the status icons, the button hints) were too small. The whole bar is zoomed by ``factor``, the prototype's CSS zoom:
/// its stage has as many stage pixels across as the zoomed bar really has room for, and the content area
/// (``ScreenInsets``) counts the zoomed height, so every layout keeps its gaps to the bars.
enum BarZoom {
    /// The bars' zoom at every interface scale (`BarZoom.DEFAULT`).
    static let defaultFactor = 1.15

    /// Debug builds only: `-DelosBarZoom <f>` (0.8 to 1.6) sets it for a launch (Android's `preview_bar_zoom`); otherwise
    /// ``defaultFactor``.
    static let factor: Double = {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "DelosBarZoom")
        if (0.8...1.6).contains(value) { return value }
        #endif
        return defaultFactor
    }()
}

/// Draws its content (a status bar or a hint bar) zoomed by ``BarZoom/factor`` (Android's `ZoomedBar`).
struct ZoomedBar: ViewModifier {
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content.environment(\.stage, stage.zoomed(by: BarZoom.factor))
    }
}
