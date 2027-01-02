import DelosData
import SwiftUI

/// Edge dissolve (owner, 2026-12-15; `EdgeDissolve`, EdgeDissolve.kt:50-109 of DELOS for Android; prototype F1 "ideal"): an
/// edge of an element inside the screen (a row, list, panel, card, menu or box) that fades because content goes on behind it
/// (``EdgeFadeMask``) also blurs that content, the blur growing pixel by pixel from nothing where the fade starts to the
/// ``EnvironmentValues/edgeBlur`` stage pixels (Gaussian σ; Settings → Appearance → Edge blur) where it ends. Inside elements
/// yes, whole-screen scroll no: a fade of the whole screen or content area (the game overview's page, a centred content
/// column) and a picture fading into the page pass `dissolve: false`. Only the faded strips are blurred: the element's own
/// pixels, never the rest of it and never what lies behind it.
///
/// How it is drawn: SwiftUI's `layerEffect` with the stitchable Metal shader `delosEdgeDissolve` (EdgeDissolve.metal), twice,
/// across and then along the fade: Android's `DissolveBackend.SHADER` on every Apple system (iOS, iPadOS and macOS alike, not
/// the system's own scroll edge effect, which differs by version), Apple TV included: Android's TV draws the plain fade because
/// its boxes are slow, an Apple TV is not (owner, 2026-12-16). The plain fade in Low Power Mode and with reduced motion (the
/// profile's Animations or the system's Reduce Motion), as Android's Battery Saver and reduced motion.
/// A row at rest is not drawn again: the effect runs when its content changes (a scroll, an animation).
enum EdgeDissolve {
    /// The kernel's reach: 3 σ on each side (`EdgeDissolve.REACH`).
    static let reach = 3.0
    /// The shader's most taps on each side of a pixel (`EdgeDissolve.TAPS`, the loop bound in EdgeDissolve.metal).
    static let taps = 16
    /// The layer a dissolving ``FocusItem`` keeps around itself, stage pixels: its focus ring, glow and scale-up.
    static let focusRoom = 60.0

    /// The blur this interface draws at a fade's outer end, stage pixels (0: the plain fade): the profile's [setting], unless
    /// Low Power Mode is on or motion is reduced (`EdgeFadeNode.sigma`, EdgeDissolve.kt:308-319, and `dissolveDeviceBlock`,
    /// EdgeDissolveEffects.android.kt:37-44; Android's TV block is not ported).
    /// [light]: Apple TV (``LightLook/on``), where the edges only fade: with them and the glass off its
    /// library row went from 28 to 50 fps (DELOS-apple#93).
    static func sigma(_ setting: EdgeBlur, lowPower: Bool, reducedMotion: Bool, light: Bool = LightLook.on) -> Double {
        guard !lowPower, !reducedMotion, !light else { return 0 }
        return setting.sigma
    }

    /// One pass of `delosEdgeDissolve` (EdgeDissolve.metal), its arguments in the shader's order: the one place they are listed,
    /// so a pass and the idle shader never disagree with the function.
    static func shader(dir: CGPoint, horizontal: Bool, origin: Double, start: Shader.Argument, end: Shader.Argument,
                       startSigma: Double, endSigma: Double, pixel: Double) -> Shader
    {
        ShaderLibrary.bundle(.module).delosEdgeDissolve(
            .float2(dir), .float(horizontal ? 0 : 1), .float(origin), start, end, .float(startSigma), .float(endSigma), .float(pixel))
    }
}

extension EnvironmentValues {
    /// The edge blur of this interface in stage pixels at a fade's outer end, 0 for the plain fade (`LocalEdgeBlur`,
    /// EdgeDissolve.kt:116): ``EdgeDissolve/sigma(_:lowPower:reducedMotion:)`` of the profile's appearance, set by
    /// ``DelosRoot``.
    @Entry var edgeBlur = EdgeBlur.soft.sigma
}

/// The fade's zones in points from each edge (`FadeZones`, EdgeDissolve.kt:163).
struct FadeZones: Equatable {
    var startClear: Double
    var startSolid: Double
    var endSolid: Double
    var endClear: Double
}

/// One strip of a dissolving edge along the fade's axis, points from the element's start (`DissolveStrip`, EdgeDissolve.kt:165-170):
/// the content it needs covers [layerFrom] to [layerTo] (the zone and the kernel's reach inwards), its output is drawn from
/// [drawFrom] to [drawTo] (the zone, never the reach), and from [layerFrom] the effect starts at [inner] (σ 0) and is whole at
/// [outer].
struct DissolveStrip: Equatable {
    var layerFrom: Int
    var layerTo: Int
    var drawFrom: Double
    var drawTo: Double
    var inner: Double
    var outer: Double

    /// The strip for the shader, in points from the element's start: (drawFrom, drawTo, inner, outer).
    var shaderValue: Shader.Argument {
        .float4(drawFrom, drawTo, Double(layerFrom) + inner, Double(layerFrom) + outer)
    }

    /// No strip: the shader draws nothing of its own there.
    static let none = Shader.Argument.float4(0, 0, 0, 1)
}

extension EdgeDissolve {
    /// The strip of one edge ([start] or end) of an element [length] long whose effect runs from [rampFrom] from that edge (σ 0)
    /// to [rampTo] (whole), drawn from [clear] to [rampFrom] from the edge, with [reach] of content inwards for the kernel. Nil
    /// when there is less than a pixel to dissolve (`dissolveStrip`, EdgeDissolve.kt:177-186).
    static func strip(start: Bool, rampFrom: Double, rampTo: Double, clear: Double, length: Double, reach: Double) -> DissolveStrip? {
        if rampFrom - clear < 1 || length < 1 { return nil }
        let end = Int(length.rounded(.up))
        if start {
            return DissolveStrip(layerFrom: 0, layerTo: min(end, Int((rampFrom + reach).rounded(.up))), drawFrom: clear, drawTo: rampFrom,
                                 inner: rampFrom, outer: rampTo)
        }
        let from = max(0, Int((length - rampFrom - reach).rounded(.down)))
        return DissolveStrip(layerFrom: from, layerTo: end, drawFrom: length - rampFrom, drawTo: length - clear,
                             inner: length - rampFrom - Double(from), outer: length - rampTo - Double(from))
    }

    /// The fade's zones as the dissolve uses them: each edge's opaque end at most half of [length] (the two never overlap), its
    /// clear end inside that (`dissolveZones`, EdgeDissolve.kt:192-198).
    static func zones(_ z: FadeZones, length: Double) -> FadeZones {
        let half = length / 2
        let ss = max(min(z.startSolid, half), 0), es = max(min(z.endSolid, half), 0)
        return FadeZones(startClear: min(max(z.startClear, 0), ss), startSolid: ss, endSolid: es, endClear: min(max(z.endClear, 0), es))
    }

    /// The two strips of an element [length] long whose fades lie at [zones], for a blur of [sigma] (points): the start's and the
    /// end's, each nil when it has less than a pixel to dissolve (`drawDissolved`, EdgeDissolve.kt:321-334).
    static func strips(_ zones: FadeZones, length: Double, sigma: Double) -> (start: DissolveStrip?, end: DissolveStrip?) {
        let z = Self.zones(zones, length: length)
        let reach = (Self.reach * sigma).rounded(.up)
        return (strip(start: true, rampFrom: z.startSolid, rampTo: z.startClear, clear: z.startClear, length: length, reach: reach),
                strip(start: false, rampFrom: z.endSolid, rampTo: z.endClear, clear: z.endClear, length: length, reach: reach))
    }
}

/// A fade that dissolves: its edges at full length ([start], [end], points), how far each has grown ([strength], 0 to 1), the room
/// its mask has beyond the element along the axis ([bleed], points) and the blur at the outer end ([sigma], points).
struct FadeDissolve: Equatable {
    var axis: Axis
    var start: FadeEdge
    var end: FadeEdge
    var strengthStart: Double
    var strengthEnd: Double
    var bleed = 0.0
    var sigma: Double

    /// A fade that is always whole ([start], [end] in points; `fadeMask`'s fixed zones), dissolving by the interface's
    /// [edgeBlur] (stage pixels); nil for the plain fade.
    static func fixed(_ axis: Axis, start: FadeEdge, end: FadeEdge, edgeBlur: Double, stage: Stage) -> FadeDissolve? {
        edgeBlur > 0 ? FadeDissolve(axis: axis, start: start, end: end, strengthStart: 1, strengthEnd: 1, sigma: stage.px(edgeBlur)) : nil
    }

    /// The fade's zones from the element's ends, where ``EdgeFadeMath/stops(length:bleed:start:end:strength:)`` puts its mask:
    /// an edge grows out of the bleed with its strength.
    var zones: FadeZones {
        FadeZones(startClear: (bleed + start.clear) * strengthStart - bleed, startSolid: (bleed + start.solid) * strengthStart - bleed,
                  endSolid: (bleed + end.solid) * strengthEnd - bleed, endClear: (bleed + end.clear) * strengthEnd - bleed)
    }

    /// Whether something from [from] to [to] (points of a viewport [length] long) lies in a strip: what ``passes(length:origin:pixel:overlaps:)``
    /// would draw, without making its shaders.
    func dissolves(length: Double, from: Double, to: Double) -> Bool {
        guard let (start, end, _) = strips(length: length) else { return false }
        return [start, end].contains { $0.map { to > $0.drawFrom && from < $0.drawTo } ?? false }
    }

    /// Each edge's blur scales with its strength, as its zones do (`EdgeFadeNode.draw`, EdgeDissolve.kt): the dissolve leaves and returns with the
    /// fade, animated, never with a jump. [sigma]: the larger one; nil: neither blurs.
    private func strips(length: Double) -> (start: DissolveStrip?, end: DissolveStrip?, sigma: Double)? {
        let reachSigma = max(startSigma, endSigma)
        guard reachSigma > 0 else { return nil }
        let both = EdgeDissolve.strips(zones, length: length, sigma: reachSigma)
        return (startSigma > 0 ? both.start : nil, endSigma > 0 ? both.end : nil, reachSigma)
    }

    /// Where one edge's blur grows: from [from] to [to] (points from the element's start), by [slope] points of σ a point, starting at the inner end.
    struct Ramp: Equatable {
        let from: Double
        let to: Double
        let slope: Double
    }

    /// Both edges' ramps in an element [length] long, as the shader draws them; nil: that edge does not blur.
    func ramps(length: Double) -> (start: Ramp?, end: Ramp?) {
        guard let (start, end, _) = strips(length: length) else { return (nil, nil) }
        func ramp(_ strip: DissolveStrip?, _ sigma: Double) -> Ramp? {
            strip.map { Ramp(from: $0.drawFrom, to: $0.drawTo, slope: sigma / max(abs($0.outer - $0.inner), 0.001)) }
        }
        return (ramp(start, startSigma), ramp(end, endSigma))
    }

    private var startSigma: Double { sigma * min(max(strengthStart, 0), 1) }
    private var endSigma: Double { sigma * min(max(strengthEnd, 0), 1) }

    /// The two passes over a layer that starts [origin] points before the element along the axis, an element [length] long, at
    /// [pixel] points per device pixel; nil when neither edge has a strip (``EdgeDissolve/strips(_:length:sigma:)``) or
    /// [overlaps] says the layer lies outside both.
    func passes(length: Double, origin: Double, pixel: Double, overlaps: (DissolveStrip) -> Bool = { _ in true })
        -> (across: Shader, along: Shader, reach: Double)?
    {
        guard let strips = strips(length: length), strips.start.map(overlaps) == true || strips.end.map(overlaps) == true else { return nil }
        let horizontal = axis == .horizontal
        func pass(_ dir: CGPoint) -> Shader {
            EdgeDissolve.shader(dir: dir, horizontal: horizontal, origin: origin, start: strips.start?.shaderValue ?? DissolveStrip.none,
                                end: strips.end?.shaderValue ?? DissolveStrip.none, startSigma: startSigma, endSigma: endSigma, pixel: pixel)
        }
        return (pass(horizontal ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 0)), pass(horizontal ? CGPoint(x: 1, y: 0) : CGPoint(x: 0, y: 1)),
                (EdgeDissolve.reach * strips.sigma).rounded(.up))
    }
}

/// A scroll view's fade for its items (``EnvironmentValues/scrollDissolve``, ``ScrollSpot/fade``): always the same object, whose [dissolve] changes
/// with every frame near the ends. As a value in the surroundings it drew every item again, from here it does what reads it: the items in or beside
/// a strip. Nil [dissolve]: nothing dissolves. Equatable: SwiftUI takes an object that is not for a changed one each time it is handed on.
@MainActor @Observable
final class SpotFade: Equatable {
    /// The axis the scroll view fades along.
    @ObservationIgnored let axis: Axis
    var dissolve: FadeDissolve? { didSet { if dissolve != oldValue { changed() } } }
    /// Tells the row, whose items in the strips follow outside SwiftUI (``RowSpots``).
    @ObservationIgnored var changed: () -> Void = {}
    /// The screen's focus, by which the tests tell its drawings from another's (``BodyCount``).
    @ObservationIgnored weak var focus: FocusModel?

    init(_ axis: Axis = .horizontal) { self.axis = axis }

    nonisolated static func == (a: SpotFade, b: SpotFade) -> Bool { a === b }
}

/// Where a row shows an item, for its items that work out their place in the viewport themselves (``MirroredDissolveItem``) instead of reading
/// it from SwiftUI's scroll geometry on every frame: each has its own (Home's row, ``RowSpots``).
///
/// While the row moves, and as it begins to, nothing SwiftUI reads here changes (but ``mirrored``, for the one item in a strip that has the focus):
/// an item in a strip is moved by ``move``, and what came into view or a strip is told once the row rests.
@MainActor @Observable
final class ScrollSpot {
    /// The row's fade.
    @ObservationIgnored let fade: SpotFade
    /// The item is made (``CoverBuild``).
    private(set) var built: Bool
    /// The content offset the item was last shown at (points along the axis) and the viewport's length.
    @ObservationIgnored private(set) var offset = 0.0
    @ObservationIgnored private(set) var viewport = 0.0
    /// The item lies in an edge's faded strip, its focus look counted: only then does it follow the offset.
    @ObservationIgnored private(set) var near = false
    /// Some of the item is in view.
    @ObservationIgnored private(set) var visible = false
    /// ``visible`` where the row rested last. Read only by what needs it: after a fling it changes for a screenful of items.
    private(set) var seen = false
    /// A menu is open over the item, which is in view, and the overview the items in view leave for: nothing else of a row that comes to rest
    /// draws them.
    private(set) var dimmed = false
    private(set) var descent = OverviewDescent()
    /// The row rests with the item in a strip: one that no picture stands for dissolves there by the shader (``SpottedMirror``).
    private(set) var mirrored = false
    /// How much further on than its place in the content the item is shown (points), and how much where the row comes to rest (``CoverRow``).
    private(set) var shift = 0.0
    private(set) var restShift = 0.0
    /// How many places the item is from the first or the last one in view, whichever is nearer.
    @ObservationIgnored var away = Int.max
    /// The item comes within ``ahead`` places of them, so it may be in a strip soon, or leaves. Not in a fast scroll.
    @ObservationIgnored var nears: ((Bool) -> Void)?
    /// Moves what Core Animation shows of the item to where it is now.
    @ObservationIgnored var move: (() -> Void)?
    /// Plays the item's art (``AnimatedFramesDriver``), which stands while the row moves.
    @ObservationIgnored weak var player: AnimatedFramesDriver? { didSet { player?.held = stirred } }
    /// Takes the frames of the item's art while a picture stands for the item, nil when the art stops (``DissolveArt``).
    @ObservationIgnored var sink: ((CGImage?) -> Void)? { didSet { player?.again() } }
    static let ahead = 2

    init(fade: SpotFade = SpotFade(), built: Bool = false) { (self.fade, self.built) = (fade, built) }

    func build() { if !built { built = true } }

    var isAhead: Bool { away <= Self.ahead }

    func show(shift: Double, restShift: Double) {
        if self.shift != shift { self.shift = shift }
        if self.restShift != restShift { self.restShift = restShift }
    }

    func show(offset: Double, viewport: Double, near: Bool, visible: Bool) {
        (self.offset, self.viewport, self.near, self.visible) = (offset, viewport, near, visible)
        move?()
    }

    /// The item's picture, and its own glass over that.
    @ObservationIgnored weak var slices: DissolveSlices? { didSet { glaze() } }
    @ObservationIgnored weak var lid: GlassLidView? { didSet { glaze() } }

    /// At rest outside the strips the glass shows, else the plate it has on the picture: glass is never moved, and cannot dissolve.
    func glaze() {
        let glass = !stirred && lid?.drawn == true && slices.map { $0.strips == nil } == true
        if let lid, lid.isHidden == glass { lid.isHidden = !glass }
        slices?.glazed = glass
    }

    /// The row rests with the item in a strip. ``mirrored`` tells only an item without a picture of it: the others need not be drawn for it.
    @ObservationIgnored private(set) var strip = false
    /// A picture stands for the item now, or none any more: then it dissolves by the shader where the row rests.
    func pictured(_ pictured: Bool) {
        let bare = strip && !pictured
        if mirrored != bare { mirrored = bare }
    }

    /// The row moves: art stands, and no picture is taken.
    @ObservationIgnored private(set) var stirred = false

    /// The row begins to move. Nothing SwiftUI reads changes but for an item that dissolves by the shader.
    func stir() {
        stirred = true
        player?.held = true
        strip = false
        glaze()
        if mirrored { mirrored = false }
    }

    /// The row rests with the item where it is now; [strip]: it overlaps one.
    func settle(strip: Bool, dims: Bool, descent: OverviewDescent) {
        stirred = false
        player?.held = false
        if seen != visible { seen = visible }
        self.strip = strip
        glaze()
        let bare = strip && move == nil
        if mirrored != bare { mirrored = bare }
        tell(dims: dims, descent: descent)
    }

    func tell(dims: Bool, descent: OverviewDescent) {
        let dims = dims && visible, descent = visible || near ? descent : OverviewDescent()
        if dimmed != dims { dimmed = dims }
        if self.descent != descent { self.descent = descent }
    }
}

extension EnvironmentValues {
    /// The item's ``ScrollSpot`` in its row, when the row gives one.
    @Entry var scrollSpot: ScrollSpot?
    /// The dissolving fade of the scroll view these items lie in (``View/scrollEdgeFade(_:_:growth:bleed:outset:dissolve:)``),
    /// which each item applies to itself (``View/edgeDissolveItem(room:)``): a layer effect cannot draw a scroll view itself
    /// (AppKit and UIKit draw it) nor its whole content (a long row exceeds a GPU texture). Nil outside such a scroll view and
    /// inside an item that dissolves already.
    @Entry var scrollDissolve: SpotFade?
    /// The item dissolves through a static mirror of its own (``View/edgeDissolveMirrored(room:mirror:)``) or part by part
    /// (``DissolveScope/parts``): the ``FocusItem`` around it leaves it alone.
    @Entry var dissolveMirrored = false
    /// This view is drawn into a layer of the dissolve, where Liquid Glass sees no backdrop: no glass may be drawn there (``GlassProbe``).
    @Entry var inDissolveLayer = false
    /// The items keep their layer while nothing of them dissolves. iPhone Duo's picture moves to the inner display as the device opens, and an
    /// item whose effect was switched off was not drawn there until it moved (iOS 27.2).
    @Entry var dissolveStays = false
}

/// What of a dissolving scroll view goes into a layer (``FocusScroll``).
enum DissolveScope {
    /// The content as one (a menu, a dialog, a short row: its dividers and texts too). For content without glass.
    case whole
    /// Every focusable item on its own, for content that may be longer than a GPU texture (a grid of many tiles). For items without glass.
    case items
    /// What lies on each item's glass (its icon, text or picture), marked by ``SwiftUI/View/edgeDissolvePart()``; the glass itself stays
    /// out of every layer and only fades. For a row of glass: Liquid Glass in a layer sees no backdrop and turns into a grey plate, which
    /// the start screen's circles did, all of them, once their row was long enough to scroll.
    case parts
}

/// The dissolve of an element's faded strips drawn on the element itself (``EdgeDissolve``): its content blurred by
/// `delosEdgeDissolve` across and then along the axis. The layer reaches [along] beyond the element along the axis and [across]
/// beyond its sides, so a ring, glow or scale-up there is kept. Nothing is drawn again, and no layer is made, without a strip.
private struct EdgeDissolveEffect: ViewModifier {
    let fade: FadeDissolve?
    var along = 0.0
    var across = 0.0
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let horizontal = fade?.axis == .horizontal
        content
            .padding(horizontal ? .horizontal : .vertical, along)
            .padding(horizontal ? .vertical : .horizontal, across)
            .visualEffect { [fade, along, displayScale] effect, proxy in
                let length = Double(horizontal ? proxy.size.width : proxy.size.height) - 2 * along
                let passes = fade?.passes(length: length, origin: along, pixel: 1 / max(displayScale, 1))
                return effect.dissolved(passes)
            }
            .padding(horizontal ? .horizontal : .vertical, -along)
            .padding(horizontal ? .vertical : .horizontal, -across)
    }
}

/// Whether an item of a settings list lies in or beside a faded strip, where alone its dissolve follows the scroll: told by the list
/// (``SettingsRowFrames/look()``) when that changes, not at every frame of a scroll. True until the list knows.
@MainActor @Observable
final class DissolveSight {
    private(set) var near = true

    func show(_ near: Bool) { if self.near != near { self.near = near } }
}

/// One item of a dissolving scroll view (``EnvironmentValues/scrollDissolve``): where it overlaps a faded strip of the scroll view
/// it is blurred as that part of the scroll view would be, its position in the scroll view read while it scrolls (no layout).
/// [room] stage pixels of layer around it keep its ring and glow.
private struct EdgeDissolveItem: ViewModifier {
    let room: Double
    /// False: this view does not dissolve, its focusable items do (fixed for each use).
    let whole: Bool
    /// Nil: it always follows the scroll.
    let sight: DissolveSight?
    @Environment(\.scrollDissolve) private var fade
    @Environment(\.dissolveMirrored) private var mirrored
    @Environment(\.stage) private var stage

    @ViewBuilder
    func body(content: Content) -> some View {
        // Outside a dissolving scroll view, no layer at all: a layer effect, even disabled, draws the item into a layer of its
        // own, and Liquid Glass inside it sees no backdrop and draws a flat grey plate (every focusable glass card and chip,
        // owner 2026-12-15). Turning the setting on or off makes the items anew (their state goes), a rare change. An item that
        // dissolves through its own mirror is left alone.
        if whole, !mirrored, let fade { content.modifier(DissolvingItem(fade: fade, room: stage.px(room), sight: sight)) } else { content }
    }
}

/// An item's dissolve itself: the one part of it that reads the scroll view's fade, and only while it is near a strip.
private struct DissolvingItem: ViewModifier {
    let fade: SpotFade
    /// Points of layer around the item.
    let room: Double
    var sight: DissolveSight?
    @Environment(\.dissolveStays) private var stays
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content.dissolvedItem(stays || sight?.near ?? true ? fade.dissolve : nil, room: room, displayScale: displayScale, stays: stays)
    }
}

/// What an item of a row looks like while nothing of it moves, for the picture that stands for it (``DissolvePictures``).
struct DissolveLook<Picture: View> {
    /// All that its picture is drawn from; nil: there is no picture of it now (it loads).
    let key: AnyHashable?
    /// The item looks like that now: it has no focus and nothing dims it.
    let plain: Bool
    /// How its art is shown, when that plays.
    var art: ArtTone?
    /// What lies on its art and may be glass, when something does.
    var signs: (() -> Picture)?
    /// The rest of it.
    let picture: () -> Picture
    /// Returns once its picture can be drawn as it is to stay.
    var ready: () async -> Void = {}

    /// The look at [scale] pixels a point: a picture is of one scale.
    func key(at scale: Double) -> AnyHashable? { key.map { Scaled(look: $0, scale: scale) } }

    private struct Scaled: Hashable {
        let look: AnyHashable
        let scale: Double
    }
}

/// An item of a dissolving scroll view whose live content is never inside an effect layer (``View/edgeDissolveMirrored(room:look:mirror:)``).
///
/// In a row with spots a picture of the item stands for it (``DissolveSlices``), which Core Animation moves and blurs in the strips: coming to a
/// strip and leaving it changes nothing in SwiftUI, and art that plays goes onto the picture (``DissolveArt``). Only what no picture can show is the
/// item itself: one with the focus, or under an open menu. Resting in a strip that dissolves by the shader: a second instance of it drawn from the same
/// values ([mirror]) in its place. While the row moves no item uses the shader: one without a picture passes the strip sharp, under the fade alone.
///
/// A view under a layer effect is drawn into one texture in the app's process again on every frame anything in it moves (the focus look's scale,
/// ring, glow and sweep), enabled or not: the stutter of the Home row on the iPad (55–90 hitches per 2 s of a held D-pad; Fable's analysis,
/// 2026-12-19).
private struct MirroredDissolveItem<Mirror: View, Picture: View>: ViewModifier {
    let room: Double
    let look: DissolveLook<Picture>?
    let mirror: () -> Mirror
    /// Where the row shows its content, and where the item lies in it: the item works out its place in the viewport itself.
    @Environment(\.scrollSpot) private var spot
    @Environment(\.focusPlace) private var place

    /// The moving border lies over both the live item and its mirror: the live one's, drawn outside its own hiding.
    func body(content: Content) -> some View {
        let live = content.environment(\.liftsBorders, true)
        let mirror = { mirror().environment(\.liftsBorders, true).transformPreference(LiftedBorders.self) { $0 = [] } }
        Group {
            if let spot, let place {
                live.modifier(SpottedDissolveItem(room: room, look: look, spot: spot, place: place, mirror: mirror))
            } else {
                live.modifier(MeasuredDissolveItem(room: room, mirror: mirror()))
            }
        }
        .modifier(LiftsBorders())
    }
}

/// From the row's spot (``ScrollSpot``): no geometry read, and a layered glide's frames are followed.
private struct SpottedDissolveItem<Mirror: View, Picture: View>: ViewModifier {
    let room: Double
    let look: DissolveLook<Picture>?
    let spot: ScrollSpot
    let place: CGRect
    let mirror: () -> Mirror
    @Environment(\.displayScale) private var displayScale
    @Environment(\.stage) private var stage
    @State private var taken = TakenPictures()
    /// The pictures in use.
    @State private var used: DissolvePictures?
    /// The pictures a mirror fades in over, and how far it has.
    @State private var leaving: DissolvePictures?
    @State private var mirrorShare = 1.0

    private struct Use: Equatable {
        let pictures: ObjectIdentifier?
        let plain: Bool
    }

    func body(content: Content) -> some View {
        let _ = BodyCount.note("strip", of: spot.fade.focus)
        let pictures = taken.pictures(look?.key(at: displayScale)), plain = look?.plain == true && pictures != nil
        // What of the spot is not asked for here does not draw the item again
        let pictured = plain && pictures === used, mirrored = !pictured && (spot.mirrored || spot.strip)
        content
            .environment(\.dissolveMirrored, false)
            .opacity(pictured || mirrored ? 0 : 1)
            .overlay {
                Group {
                    if let pictures = pictured ? pictures : leaving { DissolveSlicesView(pictures: pictures, art: look?.art, spot: spot, place: place) }
                    if pictured, let signs = look?.signs { GlassLid(spot: spot, content: signs().environment(\.dissolveMirrored, false)) }
                    if mirrored {
                        mirror().environment(\.dissolveMirrored, false).environment(\.scrollDissolve, nil)
                            .modifier(SpottedMirror(dissolve: SpottedDissolve(spot: spot, place: place, room: stage.px(room), pixel: 1 / max(displayScale, 1))))
                            .opacity(mirrorShare)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background { if let look { DissolveCamera(look: look, spot: spot, taken: taken, size: place.size) } }
            .onChange(of: pictured) { _, pictured in
                if pictured { taken.last = pictures }
                spot.pictured(pictured)
                // Something of the item changes in a strip: its mirror fades in over what was there
                guard !pictured, spot.strip, let last = taken.last else { return }
                leaving = last
                mirrorShare = 0
                withAnimation(Motion.fadeIn) { mirrorShare = 1 } completion: { leaving = nil }
            }
            .task(id: Use(pictures: pictures.map(ObjectIdentifier.init), plain: plain)) {
                // The focus' look or a menu's shade leaves first
                if plain, taken.last != nil {
                    try? await Task.sleep(for: .milliseconds(Motion.focus))
                    guard !Task.isCancelled else { return }
                }
                used = plain ? pictures : nil
            }
    }
}

/// Has the picture of an item taken (``DissolveStudio``), and its blurs made. Draws nothing.
private struct DissolveCamera<Picture: View>: View {
    let look: DissolveLook<Picture>
    let spot: ScrollSpot
    let taken: TakenPictures
    let size: CGSize
    /// What the item is drawn with, its models too: a picture is made outside the interface.
    @Environment(\.self) private var surroundings
    @Environment(Navigator.self) private var navigator: Navigator?

    private struct Key: Equatable {
        let look: AnyHashable?
        /// σ at the strips' outer ends, pixels; 0: the edges do not blur.
        let sigma: Double
        /// The screen is out of sight (``KeptScreen``): nothing is made for it until it is back.
        let covered: Bool
    }

    var body: some View {
        let scale = Double(surroundings.displayScale), sigma = surroundings.stage.px(surroundings.edgeBlur) * scale
        Color.clear
            .onChange(of: Key(look: look.key(at: scale), sigma: sigma, covered: surroundings.covered), initial: true) { _, now in
                DissolveStudio.shared.withdraw(taken)
                taken.wanted = nil
                spot.nears = now.sigma > 0 && !now.covered ? { near in
                    if taken.show(near: near, upTo: now.sigma) { BodyCount.note("blurs", of: spot.fade.focus) }
                } : nil
                guard let key = now.look, now.sigma > 0, !now.covered else { return }
                if taken.pictures(key) != nil { return spot.nears?(spot.isAhead) ?? () }
                taken.wanted = key
                DissolveStudio.shared.request(taken, rest: navigator?.playerRest, away: { spot.stirred ? nil : spot.away }) {
                    @MainActor func image(_ picture: Picture) -> CGImage? {
                        // Glass in a picture has no backdrop: the plate it is elsewhere without one
                        let renderer = ImageRenderer(content: picture.frame(width: size.width, height: size.height)
                            .environment(\.dissolveMirrored, false).environment(\.glassFlat, true).environment(\.self, surroundings))
                        renderer.scale = scale
                        return renderer.cgImage
                    }
                    await look.ready()
                    while spot.stirred { try? await Task.sleep(for: RowSpots.stand) }
                    // It is gone by now, or looks different
                    guard taken.wanted == key else { return }
                    taken.take(key, image(look.picture()), over: look.signs.flatMap { image($0()) })
                    await taken.make(upTo: now.sigma)
                    spot.nears?(spot.isAhead)
                }
            }
            .onDisappear {
                DissolveStudio.shared.withdraw(taken)
                spot.nears?(false)
                spot.nears = nil
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The pictures that stand for an item (``DissolveSlices``), moved with the row outside SwiftUI.
private struct DissolveSlicesView {
    let pictures: DissolvePictures
    /// The item's art plays.
    let art: ArtTone?
    let spot: ScrollSpot
    let place: CGRect
    @Environment(\.displayScale) private var displayScale

    @MainActor final class Coordinator {
        var end: () -> Void = {}
        var art: (tone: ArtTone, pictures: DissolvePictures)?
    }
    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func update(_ slices: DissolveSlices, _ coordinator: Coordinator) {
        let pixel = 1 / max(Double(displayScale), 1), width = Double(place.width), start = Double(place.minX)
        if slices.pictures !== pictures { slices.pictures = pictures }
        let move = { [weak slices, unowned spot] in
            guard let slices else { return }
            // Clear of the strips it is its picture, wherever the row shows it
            guard spot.near, let fade = spot.fade.dissolve else { return slices.show(.init(fade: nil, from: 0, length: width, width: width, pixel: pixel)) }
            slices.show(.init(fade: fade, from: start + spot.shift - spot.offset, length: spot.viewport, width: width, pixel: pixel))
        }
        spot.move = move
        move()
        if spot.slices !== slices { spot.slices = slices }
        if coordinator.art?.tone != art || coordinator.art?.pictures !== pictures {
            coordinator.art = art.map { ($0, pictures) }
            slices.show(art: nil)
            let feed = art.map { DissolveArt(pictures, tone: $0, slices: slices, spot: spot) }
            spot.sink = feed.map { feed in { feed.show($0) } }
        }
        coordinator.end = { [weak spot] in
            spot?.move = nil
            spot?.slices = nil
            if spot?.sink != nil { spot?.sink = nil }
        }
    }
}

#if os(macOS)
extension DissolveSlicesView: NSViewRepresentable {
    final class SlicesView: NSView {
        let slices = DissolveSlices()

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(slices.layer)
            layer?.masksToBounds = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            // The bands' y points down, as the view's
            let down = layer?.contentsAreFlipped() ?? false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            slices.layer.frame = bounds
            slices.layer.isGeometryFlipped = !down
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> SlicesView { SlicesView() }
    func updateNSView(_ view: SlicesView, context: Context) { update(view.slices, context.coordinator) }
    static func dismantleNSView(_ view: SlicesView, coordinator: Coordinator) { coordinator.end() }
}
#else
extension DissolveSlicesView: UIViewRepresentable {
    final class SlicesView: UIView {
        let slices = DissolveSlices()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            layer.addSublayer(slices.layer)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    func makeUIView(context: Context) -> SlicesView { SlicesView() }
    func updateUIView(_ view: SlicesView, context: Context) { update(view.slices, context.coordinator) }
    static func dismantleUIView(_ view: SlicesView, coordinator: Coordinator) { coordinator.end() }
}
#endif

/// What lies on an item's art, drawn as it is over the picture that stands for the item (``ScrollSpot/glaze()``): glass needs the real thing under
/// it. In a graph of its own, so that the row hides and shows it on its layer.
private struct GlassLid<Content: View> {
    let spot: ScrollSpot
    let content: Content

    @MainActor final class Coordinator { var holder: GraphHolder<Content>? }
    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func make(_ coordinator: Coordinator, _ environment: EnvironmentValues) -> GlassLidView {
        let holder = GraphHolder(content, environment, fills: true), view = GlassLidView()
        coordinator.holder = holder
        #if os(macOS)
        let inner = holder.controller.view
        inner.autoresizingMask = [.width, .height]
        #else
        let inner: UIView = holder.controller.view
        inner.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        inner.frame = view.bounds
        view.addSubview(inner)
        view.isHidden = true
        return view
    }

    @MainActor private func update(_ view: GlassLidView, _ holder: GraphHolder<Content>?, _ environment: EnvironmentValues, _ transaction: Transaction) {
        holder?.take(content, environment, transaction)
        guard view.spot !== spot else { return }
        view.spot = spot
        spot.lid = view
    }
}

#if os(macOS)
final class GlassLidView: NSView {
    weak var spot: ScrollSpot?
    /// It has been in the window for a turn: until then the plate on the picture stands there.
    private(set) var drawn = false { didSet { spot?.glaze() } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        drawn = false
        if window != nil { Task { [weak self] in self?.drawn = self?.window != nil } }
    }
}

extension GlassLid: NSViewRepresentable {
    func makeNSView(context: Context) -> GlassLidView { make(context.coordinator, context.environment) }
    func updateNSView(_ view: GlassLidView, context: Context) { update(view, context.coordinator.holder, context.environment, context.transaction) }
}
#else
final class GlassLidView: UIView {
    weak var spot: ScrollSpot?
    /// It has been in the window for a turn: until then the plate on the picture stands there.
    private(set) var drawn = false { didSet { spot?.glaze() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        drawn = false
        if window != nil { Task { [weak self] in self?.drawn = self?.window != nil } }
    }
}

extension GlassLid: UIViewRepresentable {
    func makeUIView(context: Context) -> GlassLidView { make(context.coordinator, context.environment) }
    func updateUIView(_ view: GlassLidView, context: Context) { update(view, context.coordinator.holder, context.environment, context.transaction) }
}
#endif

/// An item whose row has no spots: where it lies is read while it scrolls.
private struct MeasuredDissolveItem<Mirror: View>: ViewModifier {
    let room: Double
    let mirror: Mirror
    @Environment(\.scrollDissolve) private var fade
    @Environment(\.displayScale) private var displayScale
    @Environment(\.stage) private var stage
    @State private var inStrip = false

    @ViewBuilder func body(content: Content) -> some View {
        if let fade {
            let dissolve = fade.dissolve, room = stage.px(room)
            content
                .environment(\.dissolveMirrored, false)
                .opacity(inStrip ? 0 : 1)
                .overlay {
                    if inStrip {
                        mirror.environment(\.dissolveMirrored, false)
                                            .dissolvedItem(dissolve, room: room, displayScale: displayScale)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // Read while it scrolls, no layout: true only while the item with its room overlaps a strip
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let dissolve else { return false }
                    let horizontal = dissolve.axis == .horizontal
                    let frame = proxy.frame(in: .scrollView(axis: dissolve.axis)).insetBy(dx: -room, dy: -room)
                    let viewport = proxy.bounds(of: .scrollView(axis: dissolve.axis))?.size ?? .zero
                    let from = Double(horizontal ? frame.minX : frame.minY), to = Double(horizontal ? frame.maxX : frame.maxY)
                    return dissolve.passes(length: Double(horizontal ? viewport.width : viewport.height), origin: -from, pixel: 1) { strip in
                        to > strip.drawFrom && from < strip.drawTo
                    } != nil
                } action: { inStrip = $0 }
        } else {
            content.environment(\.dissolveMirrored, false)
        }
    }
}

/// An item's dissolve from its row's spot (``ScrollSpot``): its place in the row's content and where the row shows it.
private struct SpottedDissolve {
    let spot: ScrollSpot
    let place: CGRect
    /// Points of layer around the item, and points per device pixel.
    let room: Double
    let pixel: Double

    /// The row's fade and where the item, its layer's room counted, lies in the viewport now; nil outside the strips.
    @MainActor private var now: (dissolve: FadeDissolve, from: Double, to: Double)? {
        guard spot.near, let dissolve = spot.fade.dissolve else { return nil }
        let horizontal = dissolve.axis == .horizontal
        let offset = spot.offset - spot.shift
        return (dissolve, Double(horizontal ? place.minX : place.minY) - room - offset, Double(horizontal ? place.maxX : place.maxY) + room - offset)
    }

    /// The dissolve's passes where the item lies now (``ScrollSpot/offset``), nil outside the strips.
    @MainActor var passes: (across: Shader, along: Shader, reach: Double)? {
        guard let (dissolve, from, to) = now else { return nil }
        return dissolve.passes(length: spot.viewport, origin: -from, pixel: pixel) { strip in to > strip.drawFrom && from < strip.drawTo }
    }
}

/// The mirror, dissolved where the item lies in the strips.
private struct SpottedMirror: ViewModifier {
    let dissolve: SpottedDissolve

    func body(content: Content) -> some View {
        let _ = BodyCount.note("strip-shader", of: dissolve.spot.fade.focus)
        let passes = dissolve.passes
        content
            .padding(dissolve.room)
            .visualEffect { effect, _ in effect.dissolved(passes) }
            .padding(-dissolve.room)
    }
}

/// The content of a scroll view nested across a dissolving one (a row of chips in a list): it dissolves by the outer scroll view's
/// [fade] as an item of it would (``EdgeDissolveItem``), the nested scroll view's own fade applied apart. Nothing without [fade].
private struct NestedDissolveItem: ViewModifier {
    let fade: SpotFade?
    let room: Double
    @Environment(\.stage) private var stage

    @ViewBuilder
    func body(content: Content) -> some View {
        if let fade { content.modifier(DissolvingItem(fade: fade, room: stage.px(room))) } else { content }
    }
}

private extension View {
    /// This item blurred where it lies in the faded strips of the nearest scroll view along [dissolve]'s axis, with [room] points
    /// of layer around it; the items inside it do not dissolve again. Nil: it does not, and its place is not read.
    func dissolvedItem(_ dissolve: FadeDissolve?, room: Double, displayScale: Double, stays: Bool = false) -> some View {
        environment(\.scrollDissolve, nil)
            .environment(\.inDissolveLayer, true)
            .padding(room)
            .visualEffect { [dissolve, displayScale] effect, proxy in
                guard let dissolve else { return effect.dissolved(nil) }
                let axis = dissolve.axis, horizontal = axis == .horizontal
                let frame = proxy.frame(in: .scrollView(axis: axis))
                let viewport = proxy.bounds(of: .scrollView(axis: axis))?.size ?? .zero
                let from = Double(horizontal ? frame.minX : frame.minY), to = Double(horizontal ? frame.maxX : frame.maxY)
                let length = Double(horizontal ? viewport.width : viewport.height)
                let passes = dissolve.passes(length: length, origin: -from, pixel: 1 / max(displayScale, 1)) { strip in
                    to > strip.drawFrom && from < strip.drawTo
                }
                return effect.dissolved(passes, stays: stays && to > 0 && from < length)
            }
            .padding(-room)
            .modifier(LiftsBorders())
    }
}

extension VisualEffect {
    /// The two passes of the dissolve, or nothing ([passes] nil: no layer; [stays]: one that draws the view as it is).
    func dissolved(_ passes: (across: Shader, along: Shader, reach: Double)?, stays: Bool = false) -> some VisualEffect {
        let reach = passes?.reach ?? 0, offset = CGSize(width: reach, height: reach)
        let idle = EdgeDissolve.shader(dir: .zero, horizontal: true, origin: 0, start: DissolveStrip.none, end: DissolveStrip.none,
                                       startSigma: 0, endSigma: 0, pixel: 1)
        return layerEffect(passes?.across ?? idle, maxSampleOffset: offset, isEnabled: passes != nil || stays)
            .layerEffect(passes?.along ?? idle, maxSampleOffset: offset, isEnabled: passes != nil || stays)
    }
}

extension View {
    /// Dissolves the faded strips of this element (``EdgeDissolve``) with [fade], the layer reaching [along] and [across] points
    /// beyond it; nil: the plain fade, the same view (its state kept).
    func edgeDissolve(_ fade: FadeDissolve?, along: Double = 0, across: Double = 0) -> some View {
        modifier(EdgeDissolveEffect(fade: fade, along: along, across: across))
    }

    /// This item of a dissolving scroll view blurs where it lies in the scroll view's faded strips (``EnvironmentValues/scrollDissolve``;
    /// nothing elsewhere), with [room] stage pixels of layer around it for its ring and glow. ``FocusItem`` does it for every focusable
    /// item (``EdgeDissolve/focusRoom``; [sight]: whether it is near a strip, where its list tells it); content that is not one (a help text, a dialog's note) does it on its own. [whole] false leaves it to the focusable items
    /// inside.
    func edgeDissolveItem(room: Double = 0, whole: Bool = true, sight: DissolveSight? = nil) -> some View {
        modifier(EdgeDissolveItem(room: room, whole: whole, sight: sight))
    }

    /// This part of an item with glass dissolves on its own where the scroll view's edges fade (``DissolveScope/parts``): what lies on the
    /// glass, never the glass. Nothing in any other scroll view, whose items dissolve whole.
    func edgeDissolvePart() -> some View {
        edgeDissolveItem(room: EdgeDissolve.focusRoom).environment(\.dissolveMirrored, false)
    }

    /// This item of a dissolving scroll view dissolves in the faded strips as its picture ([look]) or through [mirror], a second instance of it made
    /// from its own values, no state that loads by itself (``MirroredDissolveItem``), with [room] stage pixels of layer around it.
    /// The ``FocusItem`` around it must carry `.environment(\.dissolveMirrored, true)` so it does not dissolve the item itself.
    func edgeDissolveMirrored<Mirror: View, Picture: View>(room: Double, look: DissolveLook<Picture>, @ViewBuilder mirror: @escaping () -> Mirror) -> some View {
        modifier(MirroredDissolveItem(room: room, look: look, mirror: mirror))
    }

    /// The content of a scroll view nested in a dissolving one along the other axis blurs in the outer scroll view's faded strips
    /// ([outer], read outside the nested scroll view; nil: nothing), with [room] stage pixels of layer around it. A layer effect
    /// draws no scroll view (UIKit and AppKit draw it, the layer shows nothing there: the filter's chips were gone on the iPhone,
    /// 2026-12-18), so an item of the outer scroll view that holds a nested one must not dissolve as a whole; its nested content
    /// does it here (``FocusScroll`` for its rows).
    func edgeDissolveItem(across outer: SpotFade?, room: Double) -> some View {
        modifier(NestedDissolveItem(fade: outer, room: room))
    }
}
