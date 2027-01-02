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
    var dissolve: FadeDissolve? { didSet { moved() } }
    /// What follows the row frame by frame outside SwiftUI (``DissolveSlices``).
    @ObservationIgnored private var followers: [ObjectIdentifier: () -> Void] = [:]

    init(_ axis: Axis = .horizontal) { self.axis = axis }

    nonisolated static func == (a: SpotFade, b: SpotFade) -> Bool { a === b }

    func follow(_ follower: AnyObject, _ move: (() -> Void)?) { followers[ObjectIdentifier(follower)] = move }

    /// The row shows its content elsewhere, or its fade changed.
    func moved() { for move in followers.values { move() } }
}

/// Where a row shows its content, for its items that work out their place in the viewport themselves (``MirroredDissolveItem``)
/// instead of reading it from SwiftUI's scroll geometry on every frame: each item has its own, and the row writes it only while
/// the item is near an edge (Home's row, ``RowSpots``), so a scroll updates the few items in the faded strips.
@MainActor @Observable
final class ScrollSpot {
    /// The row's fade.
    @ObservationIgnored let fade: SpotFade
    /// The item is made (``CoverBuild``).
    private(set) var built: Bool
    /// The content offset the item was last shown at (points along the axis) and the viewport's length.
    private(set) var offset = 0.0
    private(set) var viewport = 0.0
    /// The item lies in an edge's faded strip, its focus look counted: only then does it follow the offset.
    private(set) var near = false
    /// Some of the item is in view.
    private(set) var visible = false
    /// How much further on than its place in the content the item is shown (points), and how much where the row comes to rest (``CoverRow``).
    private(set) var shift = 0.0
    private(set) var restShift = 0.0
    /// How many places the item is from the first or the last one in view, whichever is nearer.
    @ObservationIgnored private(set) var away = Int.max
    /// Called at every frame of a scroll while the item is within ``ahead`` places of them: it may be in a strip soon.
    @ObservationIgnored var nears: (() -> Void)?
    static let ahead = 2

    init(fade: SpotFade = SpotFade(), built: Bool = false) { (self.fade, self.built) = (fade, built) }

    func build() { if !built { built = true } }

    func show(shift: Double, restShift: Double) {
        if self.shift != shift { self.shift = shift }
        if self.restShift != restShift { self.restShift = restShift }
    }

    func show(away: Int) {
        self.away = away
        if away <= Self.ahead { nears?() }
    }

    func show(offset: Double, viewport: Double, near: Bool, visible: Bool) {
        if self.offset != offset { self.offset = offset }
        if self.viewport != viewport { self.viewport = viewport }
        if self.near != near { self.near = near }
        if self.visible != visible { self.visible = visible }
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

/// An item of a dissolving scroll view whose live content is never inside an effect layer (``View/edgeDissolveMirrored(room:mirror:)``):
/// while it overlaps a faded strip, a second instance of it drawn from the same values ([mirror]) dissolves in its place and the live
/// one is hidden; elsewhere the mirror does not exist. A view under a layer effect is drawn into one texture in the app's process
/// again on every frame anything in it moves (the focus look's scale, ring, glow and sweep), enabled or not: the stutter of the Home
/// row on the iPad (55–90 hitches per 2 s of a held D-pad; Fable's analysis, 2026-12-19). The switch is seamless: the dissolve is
/// zero where a strip begins, so the mirror looks exactly like the live item when it appears.
///
/// A mirror that always looks the same ([look]) needs no effect: in a row with spots Core Animation moves pictures of it blurred before
/// (``DissolveSlices``), and the effect is left to a cover with the focus, one whose art plays, and one whose pictures are not taken yet.
private struct MirroredDissolveItem<Mirror: View>: ViewModifier {
    let room: Double
    let look: AnyHashable?
    let mirror: Mirror
    /// Where the row shows its content, and where the item lies in it: the item works out its place in the viewport itself.
    @Environment(\.scrollSpot) private var spot
    @Environment(\.focusPlace) private var place

    /// The moving border lies over both the live item and its mirror: the live one's, drawn outside its own hiding.
    func body(content: Content) -> some View {
        let live = content.environment(\.liftsBorders, true)
        let mirror = mirror.environment(\.liftsBorders, true).transformPreference(LiftedBorders.self) { $0 = [] }
        Group {
            if let spot, let place {
                live.modifier(SpottedDissolveItem(room: room, look: look, spot: spot, place: place, mirror: mirror))
            } else {
                live.modifier(MeasuredDissolveItem(room: room, mirror: mirror))
            }
        }
        .modifier(LiftsBorders())
    }
}

/// From the row's spot (``ScrollSpot``): no geometry read, and a layered glide's frames are followed. Only an item in a strip has its mirror;
/// what changes on every frame (where it lies in the strip, the row's fade) is read by the two leaf modifiers alone, so a frame of a scroll never
/// rebuilds the item or its mirror.
private struct SpottedDissolveItem<Mirror: View>: ViewModifier {
    let room: Double
    let look: AnyHashable?
    let spot: ScrollSpot
    let place: CGRect
    let mirror: Mirror
    @Environment(\.displayScale) private var displayScale
    @Environment(\.stage) private var stage
    @State private var inStrip = false
    @State private var taken = TakenPictures()
    /// The pictures in use; a mirror that is there finishes what it animates first.
    @State private var used: DissolvePictures?
    /// The pictures a mirror fades in over, and how far it has.
    @State private var leaving: DissolvePictures?
    @State private var mirrorShare = 1.0

    func body(content: Content) -> some View {
        let spotted = SpottedDissolve(spot: spot, place: place, room: stage.px(room), pixel: 1 / max(displayScale, 1))
        let mirror = mirror.environment(\.dissolveMirrored, false).environment(\.scrollDissolve, nil)
        let pictures = taken.pictures(look), sliced = pictures != nil && pictures === used
        content
            .environment(\.dissolveMirrored, false)
            .modifier(SpottedLive(dissolve: spotted, inStrip: $inStrip))
            .overlay {
                if inStrip {
                    Group {
                        #if os(iOS)
                        if let pictures = sliced ? pictures : leaving { DissolveSlicesView(pictures: pictures, spot: spot, place: place) }
                        #endif
                        if !sliced { mirror.modifier(SpottedMirror(dissolve: spotted)).opacity(mirrorShare) }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            #if os(iOS)
            .background { DissolveCamera(look: look, spot: spot, taken: taken, size: place.size, mirror: mirror) }
            .onChange(of: sliced) { _, sliced in
                if sliced { taken.last = pictures }
                // Something of the cover changes in sight: its mirror fades in over what was there
                guard !sliced, inStrip, let last = taken.last else { return }
                leaving = last
                mirrorShare = 0
                withAnimation(Motion.fadeIn) { mirrorShare = 1 } completion: { leaving = nil }
            }
            .task(id: pictures.map(ObjectIdentifier.init)) {
                if inStrip, pictures != nil, used !== pictures {
                    try? await Task.sleep(for: .milliseconds(Motion.focus))
                    guard !Task.isCancelled else { return }
                }
                used = pictures
            }
            #endif
    }
}

#if os(iOS)
/// Has the pictures of an item taken for the strips, and their blurs made once it is near one. Draws nothing.
private struct DissolveCamera<Mirror: View>: View {
    let look: AnyHashable?
    let spot: ScrollSpot
    let taken: TakenPictures
    let size: CGSize
    let mirror: Mirror
    /// What the item is drawn with, its models too: a picture is made outside the interface.
    @Environment(\.self) private var surroundings
    @Environment(Navigator.self) private var navigator: Navigator?

    private struct Key: Equatable {
        let look: AnyHashable?
        let on: Bool
        let scale: Double
    }

    var body: some View {
        let scale = Double(surroundings.displayScale), sigma = surroundings.stage.px(surroundings.edgeBlur) * scale
        Color.clear
            .onChange(of: Key(look: look, on: sigma > 0, scale: scale), initial: true) { old, now in
                DissolveStudio.shared.withdraw(taken)
                guard let look, now.on, taken.pictures(look) == nil || old.scale != now.scale else { return }
                DissolveStudio.shared.request(taken, rest: navigator?.playerRest, away: { spot.away }) {
                    // Glass in a picture has no backdrop: the plate it is elsewhere without one
                    let renderer = ImageRenderer(content: mirror.frame(width: size.width, height: size.height)
                        .environment(\.glassFlat, true).environment(\.self, surroundings))
                    renderer.scale = scale
                    taken.take(look, renderer.cgImage)
                    if spot.away <= ScrollSpot.ahead { spot.nears?() }
                }
            }
            .onChange(of: sigma, initial: true) { _, sigma in
                spot.nears = sigma > 0 ? { taken.make(upTo: sigma) } : nil
            }
            .onDisappear {
                DissolveStudio.shared.withdraw(taken)
                spot.nears = nil
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// An item's pictures in the strips (``DissolveSlices``), moved with the row outside SwiftUI.
private struct DissolveSlicesView: UIViewRepresentable {
    let pictures: DissolvePictures
    let spot: ScrollSpot
    let place: CGRect
    @Environment(\.displayScale) private var displayScale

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

    func updateUIView(_ view: SlicesView, context: Context) {
        let slices = view.slices, pixel = 1 / max(displayScale, 1)
        if slices.pictures !== pictures { slices.pictures = pictures }
        let move = { [weak slices, spot, place] in
            guard let slices else { return }
            slices.show(.init(fade: spot.fade.dissolve, from: Double(place.minX) + spot.shift - spot.offset, length: spot.viewport, width: Double(place.width), pixel: pixel))
        }
        spot.fade.follow(slices, move)
        move()
        context.coordinator.end = { [weak fade = spot.fade] in fade?.follow(slices, nil) }
    }

    final class Coordinator { var end: () -> Void = {} }
    func makeCoordinator() -> Coordinator { Coordinator() }
    static func dismantleUIView(_ view: SlicesView, coordinator: Coordinator) { coordinator.end() }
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

    @MainActor var inStrip: Bool { now.map { $0.dissolve.dissolves(length: spot.viewport, from: $0.from, to: $0.to) } ?? false }

    /// The dissolve's passes where the item lies now (``ScrollSpot/offset``), nil outside the strips.
    @MainActor var passes: (across: Shader, along: Shader, reach: Double)? {
        guard let (dissolve, from, to) = now else { return nil }
        return dissolve.passes(length: spot.viewport, origin: -from, pixel: pixel) { strip in to > strip.drawFrom && from < strip.drawTo }
    }
}

/// The live item, hidden while its mirror dissolves in its place; it tells the item when it enters or leaves a strip, so the item's
/// own body runs only then.
private struct SpottedLive: ViewModifier {
    let dissolve: SpottedDissolve
    @Binding var inStrip: Bool

    func body(content: Content) -> some View {
        let _ = BodyCount.note("strip")
        // Hidden and mirrored on the same state, so the switch is one frame for both (the dissolve is zero where a strip begins)
        content
            .opacity(inStrip ? 0 : 1)
            .onChange(of: dissolve.inStrip, initial: true) { _, now in inStrip = now }
    }
}

/// The mirror, dissolved where the item lies in the strips.
private struct SpottedMirror: ViewModifier {
    let dissolve: SpottedDissolve

    func body(content: Content) -> some View {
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

    /// This item of a dissolving scroll view dissolves through [mirror], a second instance of it made from its own values (no state
    /// that loads by itself), while it overlaps a faded strip (``MirroredDissolveItem``), with [room] stage pixels of layer around it.
    /// The ``FocusItem`` around it must carry `.environment(\.dissolveMirrored, true)` so it does not dissolve the item itself.
    /// [look]: what a mirror that does not move by itself looks like, all that it is drawn from; nil: it moves (``DissolveSlices``).
    func edgeDissolveMirrored<Mirror: View>(room: Double, look: AnyHashable? = nil, @ViewBuilder mirror: () -> Mirror) -> some View {
        modifier(MirroredDissolveItem(room: room, look: look, mirror: mirror()))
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
