import DelosData
import SwiftUI

/// The backdrop of the root: the game background shows only behind the library (`ShellBackdrop`'s heroShown). It reads the
/// focused game's background itself, so a new one (140 ms after every step of the library's focus) redraws the backdrop
/// alone, not the root and every screen and bar under it while the row of covers is still moving. [animate]: an animated
/// game background may play (no portal into a PC is up).
struct ShellBackdrop: View {
    let appearance: Appearance
    let showsLibrary: Bool
    var animate = true
    /// What the interface test has switched off (``InterfaceTest/off``).
    var off: InterfaceTestEffect?
    /// See ``Backdrop/inEffect``.
    var inEffect = false
    /// See ``Backdrop/ambient``.
    var ambient = true
    @Environment(HomeArt.self) private var art

    var body: some View {
        Backdrop(appearance: appearance, hero: showsLibrary ? art.hero : nil, animate: animate && off != .artwork,
                 stillHero: off == .artwork || LightLook.on, stillAmbient: off == .ambient, still: LightLook.on, inEffect: inEffect, ambient: ambient)
            .duoBackdrop()
    }
}

/// The game background as the profile shows it behind the library (Settings → Appearance): its blur (stage pixels) and
/// opacity (0...1). The game overview starts from the same blur and deepens it.
struct HeroLook: Equatable {
    let blur: Int
    let opacity: Double

    /// [appearance]'s, nil when the game background is off.
    init?(_ appearance: Appearance) {
        guard appearance.heroBackground, appearance.heroOpacity > 0 else { return nil }
        blur = appearance.heroBlur
        opacity = Double(appearance.heroOpacity) / 100
    }
}

extension EnvironmentValues {
    /// The profile's game background look (the root sets it), nil when it is off.
    @Entry var heroLook: HeroLook? = nil
}

/// The layered background behind every screen, as `Backdrop` in DELOS for Android (`shell/ui/Backdrop.kt`): the theme
/// color, the focused game's background ("hero", blurred, at the game background's opacity, faded into the theme color
/// at the bottom and on the left), and the animated background of `appearance.background` drawn on a 960 × 540 canvas
/// that keeps its proportions and grows along the axis with more room. In the dark theme the animated background is
/// blended with "screen", so it lights the game background up instead of covering it; over a game background its base
/// gradient fades to 12 %, and with "Match the app's colors" it takes on the game's three colors.
///
/// All of it is one picture (``BackdropPicture``), which ``AmbientRenderer`` draws in one pass into one opaque layer.
struct Backdrop: View {
    let appearance: Appearance
    /// The game background to show (the library's focused game), nil elsewhere.
    var hero: GameArt?
    /// An animated game background may play.
    var animate = true
    /// The game background does not tilt, as with reduced motion; the animated background stands still.
    var stillHero = false, stillAmbient = false
    /// The light look (``LightLook``): the DELOS background is one still picture, drawn once and recoloured when what it shows changes
    /// (``AmbientMetalBackground/still``).
    var still = false
    /// The backdrop lies in a layer effect, which cannot draw a view of its own (it shows SwiftUI's yellow placeholder for it): it is then
    /// drawn in SwiftUI, without a game background, as Metal would draw it (``BackdropInEffect``).
    var inEffect = false
    /// The animated background is there; without it something else lies over the game background (the XBOX side's wave).
    var ambient = true
    @Environment(\.delosColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.stage) private var stage
    @Environment(HomeArt.self) private var art
    @State private var start = Date.now
    @State private var tints = BackdropTintClock()
    @State private var scene = HeroScene()

    var body: some View {
        let hero = appearance.heroBackground && appearance.heroOpacity > 0 && !inEffect ? hero : nil
        let reduced = appearance.reducedMotion || systemReduceMotion
        // The theme color is under the layer until its first picture is there, and where the game overview has moved it away (``BackdropDepth``)
        colors.bg.color
            .overlay {
                if inEffect {
                    BackdropInEffect(kind: appearance.background, slow: systemReduceMotion, still: still, start: start, ambient: ambient)
                } else {
                    let background = ambient ? background(hero) : nil
                    RestedBackground(background: background, rests: still && background?.patternShare == nil) { background in
                        BackdropDepth(picture: picture(hero, background, tilts: !reduced && !stillHero), scene: scene, still: reduced)
                    }
                }
            }
            .overlay {
                if let hero {
                    HeroArt(art: hero, blur: appearance.heroBlur, reduced: reduced || stillHero, animate: animate, scene: scene)
                        .id(HeroArt.key(hero))
                        .transition(.identity)
                }
            }
            .clipped()
            .ignoresSafeArea()
    }

    private func background(_ hero: GameArt?) -> AmbientMetalBackground {
        let matching = hero != nil && appearance.matchGameColors && !colors.materialYou
        // A game whose colors are not worked out yet keeps the previous game's, so nothing flashes in between
        let pending = matching && !(hero.map { art.colorsKnown($0.id) } ?? true)
        return AmbientMetalBackground(colors: colors, style: BackgroundStyle(appearance.background),
                                      gameColors: matching ? hero.flatMap { art.gameColors($0.id) } : nil, pending: pending, heroActive: hero != nil,
                                      slow: systemReduceMotion, start: start, tints: tints, paused: stillAmbient, still: still)
    }

    private func picture(_ hero: GameArt?, _ background: AmbientMetalBackground?, tilts: Bool) -> BackdropPicture {
        // The game background is larger than the screen: the tilt swings its margin into view
        let area = HeroArea.of(stageWidth: stage.width, stageHeight: stage.height)
        return BackdropPicture(bg: colors.bg, scrim: colors.scrim, ambient: background, hero: hero.map(HeroArt.key), heroOpacity: Double(appearance.heroOpacity) / 100,
                               heroSize: CGSize(width: stage.px(area.width), height: stage.px(area.height)), tilts: tilts, duo: stage.duo != nil)
    }
}

/// The game overview's depth on the background behind it (`BackdropDepth` of DELOS for Android): as the page scrolls, the
/// whole background zooms by ``OverviewMotion/heroZoom(_:)`` and drifts up by ``OverviewMotion/heroDrift(_:)``; the
/// overview's deeper render of the hero fades in over it with the same motion. Still with reduced motion.
private struct BackdropDepth: View {
    let picture: BackdropPicture
    let scene: HeroScene
    let still: Bool
    @Environment(HomeArt.self) private var art

    var body: some View { Moved(picture: picture, scene: scene, scroll: still ? 0 : art.overviewScroll) }

    /// The picture is told of every step on the way back to 0 too, which SwiftUI animates.
    private struct Moved: View, Animatable {
        let picture: BackdropPicture
        let scene: HeroScene
        nonisolated var scroll: Double
        @Environment(\.stage) private var stage

        nonisolated var animatableData: Double {
            get { scroll }
            set { scroll = newValue }
        }

        var body: some View {
            let zoom = OverviewMotion.heroZoom(scroll), drift = stage.px(OverviewMotion.heroDrift(scroll))
            var picture = picture
            (picture.zoom, picture.drift) = (zoom, drift)
            return BackdropLayer(picture: picture, scene: scene)
                .scaleEffect(zoom)
                .offset(y: drift)
                // Far down the page the drift uncovers a strip at the bottom
                .background { if scroll > 0 { Vignette(scrim: picture.scrim.color) } }
                .allowsHitTesting(false)
        }
    }
}

/// The backdrop without a game background, all drawn by SwiftUI, for a layer effect over it (the welcome film): what Metal draws elsewhere.
private struct BackdropInEffect: View {
    let kind: BackgroundKind
    let slow: Bool
    let still: Bool
    let start: Date
    let ambient: Bool
    @Environment(\.delosColors) private var colors

    var body: some View {
        ZStack {
            if ambient { animated }
            Vignette(scrim: colors.scrim.color)
        }
    }

    private var animated: some View {
        TimelineView(.ambient(paused: still || kind == .still)) { context in
            let _ = BodyCount.note("backdrop")
            // The prototype advances its clock by 0.016 per 60 Hz frame (0.96 per second); reduced motion slows it down
            let t = still ? AmbientMetalBackground.stillTime : context.date.timeIntervalSince(start) * 0.96 * (slow ? 0.15 : 1)
            GeometryReader { proxy in
                let (unit, canvas) = BackgroundParams.canvas(for: proxy.size)
                layer(BackgroundParams(colors: colors, canvas: canvas, t: t), unit: unit, size: proxy.size)
                    .compositingGroup()
                    .blendMode(colors.dark ? .screen : .normal)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func layer(_ p: BackgroundParams, unit: Double, size: CGSize) -> some View {
        switch BackgroundStyle(kind) {
        case .still:
            base(p)
        case .canvas:
            Canvas { context, _ in
                context.scaleBy(x: unit, y: unit)
                context.fill(Path(CGRect(x: 0, y: 0, width: p.w, height: p.h)), with: .linearGradient(
                    Gradient(colors: baseColors(p)), startPoint: .zero, endPoint: CGPoint(x: 0, y: p.h)
                ))
                CanvasBackgrounds.draw(kind, in: &context, p)
            }
        case .contour:
            ZStack {
                base(p)
                contour(p, unit: unit, size: size)
            }
        case let .shader(name):
            let (c1, c2, c3) = p.lights
            ZStack {
                base(p)
                Rectangle()
                    .colorEffect(
                        ShaderLibrary.bundle(.module)[dynamicMember: name](
                            .float(unit), .float2(p.w, p.h), .float(p.t),
                            .color(c1.color), .color(c2.color), .color(c3.color), .float(p.glow)
                        )
                    )
                    .blendMode(p.dark ? .plusLighter : .normal)
            }
        }
    }

    private func baseColors(_ p: BackgroundParams) -> [Color] {
        p.dark
            ? [hsl(p.base, 40, 8).color, hsl(p.base, 38, 5).color]
            : [hsl(p.base, 45, 96).color, hsl(p.base, 38, 90).color]
    }

    private func base(_ p: BackgroundParams) -> some View {
        LinearGradient(colors: baseColors(p), startPoint: .top, endPoint: .bottom)
    }

    private func contour(_ p: BackgroundParams, unit: Double, size: CGSize) -> some View {
        let dark = p.dark
        let lightness = dark ? 68.0 : 40.0
        // The lowest level in the main color, the highest in the secondary one
        let c1 = hsl(p.acc, 80 * p.s(p.acc), lightness)
        let c2 = hsl(p.tint, 80 * p.s(p.tint), lightness)
        let blend: BlendMode = dark ? .plusLighter : .normal
        return ZStack {
            // The glow under the lines
            RadialGradient(
                colors: [hsl(p.acc, 80 * p.sat1, dark ? 50 : 70, dark ? 0.14 : 0.2).color, hsl(p.acc, 80, 50, 0).color],
                center: UnitPoint(x: 0.66, y: 0.5), startRadius: 0, endRadius: size.width * 0.55
            )
            .blendMode(blend)
            Rectangle()
                .colorEffect(
                    ShaderLibrary.bundle(.module).delosContour(
                        .float(unit), .float2(p.w, p.h), .float(p.t),
                        .color(c1.color), .color(c2.color), .float(dark ? 1 : 0)
                    )
                )
                .blendMode(blend)
        }
    }
}

/// The light look's still background whose colours do not come apart into three lights (``AmbientPattern/share(_:dark:)``): it is drawn
/// again for a game, only once the focus has rested on the game (`Backdrop.kt · TvCanvasBackground`).
private struct RestedBackground<Content: View>: View {
    let background: AmbientMetalBackground?
    /// It is such a background; any other is shown as it is.
    let rests: Bool
    let content: (AmbientMetalBackground?) -> Content
    @State private var shown: GameColors?

    private struct Key: Equatable {
        let colors: GameColors?
        let pending: Bool
        let rests: Bool
    }

    init(background: AmbientMetalBackground?, rests: Bool, @ViewBuilder content: @escaping (AmbientMetalBackground?) -> Content) {
        (self.background, self.rests, self.content) = (background, rests, content)
        _shown = State(initialValue: background?.gameColors)
    }

    var body: some View {
        var rested = background
        if rests {
            rested?.gameColors = shown
            rested?.pending = false
        }
        let pending = background?.pending == true, colors = background?.gameColors
        return content(rested).task(id: Key(colors: colors, pending: pending, rests: rests)) {
            guard rests, !pending, shown != colors else { return }
            if shown != nil {
                try? await Task.sleep(for: .milliseconds(AmbientPattern.recolourAfter))
                guard !Task.isCancelled else { return }
            }
            shown = colors
        }
    }
}

/// The smoothed values of the animated background (`BackgroundClock` of DELOS for Android): the focused game's three
/// colors as they follow it, and the base gradient's opacity. Pure, so the tests can step it.
struct BackdropTints: Equatable {
    struct Game: Equatable {
        var hues: [Double]
        var saturations: [Double]
    }

    /// Nil until a game's colors were first seen.
    var game: Game?
    /// Nil until the first step.
    var baseAlpha: Double?

    /// Per-frame smoothing factor [k] (the prototype's per-frame lerps at 60 fps) for [dt] seconds.
    static func smoothing(_ k: Double, _ dt: Double) -> Double { 1 - pow(1 - k, dt * 60) }

    /// One step of [dt] seconds toward [target] (nil: the colors stay where they are) and the base opacity [baseTarget].
    mutating func advance(dt: Double, target: GameColors?, baseTarget: Double) {
        if let target, target.hues.count >= 3, target.saturations.count >= 3 {
            if var game {
                let k = Self.smoothing(0.04, dt)
                for i in 0..<3 {
                    game.hues[i] = lerpHue(game.hues[i], target.hues[i], k)
                    game.saturations[i] += (target.saturations[i] - game.saturations[i]) * k
                }
                self.game = game
            } else {
                // The first game's colors are taken at once; its saturations rise from the palette's
                game = Game(hues: Array(target.hues.prefix(3)), saturations: [1, 1, 1])
                advance(dt: dt, target: target, baseTarget: baseTarget)
                return
            }
        }
        baseAlpha = baseAlpha.map { $0 + (baseTarget - $0) * Self.smoothing(0.05, dt) } ?? baseTarget
    }

    /// Where ``advance(dt:target:baseTarget:)`` ends, at once: a still background has no further frame to get there.
    mutating func settle(target: GameColors?, baseTarget: Double) {
        if let target, target.hues.count >= 3, target.saturations.count >= 3 {
            game = Game(hues: Array(target.hues.prefix(3)), saturations: Array(target.saturations.prefix(3)))
        }
        baseAlpha = baseTarget
    }
}

/// Holds ``BackdropTints`` across the frames of the timeline, outside SwiftUI's state (it changes on every frame).
@MainActor
final class BackdropTintClock {
    private var tints = BackdropTints()
    private var last: Date?

    func advance(to date: Date, target: GameColors?, baseTarget: Double) -> (game: BackdropTints.Game?, baseAlpha: Double) {
        let dt = last.map { min(max(date.timeIntervalSince($0), 0), 0.1) } ?? 0
        last = date
        tints.advance(dt: dt, target: target, baseTarget: baseTarget)
        return (tints.game, tints.baseAlpha ?? baseTarget)
    }

    /// The settled values (``BackdropTints/settle(target:baseTarget:)``).
    func settle(target: GameColors?, baseTarget: Double) -> (game: BackdropTints.Game?, baseAlpha: Double) {
        tints.settle(target: target, baseTarget: baseTarget)
        return (tints.game, baseTarget)
    }

    /// The base gradient's opacity has arrived at [baseTarget].
    func settled(baseTarget: Double) -> Bool { tints.baseAlpha.map { abs($0 - baseTarget) < 0.002 } ?? true }
}

/// The vignette over every background: radial-gradient(120% 90% at 50% 40%, transparent 55%, scrim 100%).
/// Port of Android `ui/Backdrop.kt:286 · drawVignette` (same centre, radii and stops), drawn last as on Android (`Backdrop.kt:175`).
/// The backdrop's pass draws it itself (`delosVignette`).
struct Vignette: View {
    let scrim: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.4)
            let rx = size.width * 1.2
            let ry = size.height * 0.9
            // An ellipse: a circle of radius rx scaled vertically by ry / rx around the centre
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: 1, y: ry / rx)
            let gradient = Gradient(stops: [.init(color: scrim.opacity(0), location: 0.55), .init(color: scrim, location: 1)])
            let r = rx * 2
            context.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                         with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: rx))
        }
        .allowsHitTesting(false)
    }
}

/// The game background fades into the theme color at the bottom (from 42 % of the height) and on the left (to 38 % of
/// the width), at 90 %, behind the texts.
enum HeroFade {
    /// Where the lower fade starts, and how much of the theme color both lay over at most.
    static let lower = 0.42, strength = 0.9
    private static let leading = [(at: 0.0, share: 1.0), (at: 0.38, share: 0.0)]
    /// iPhone Duo's canvas (``Duo/backdrop``) has texts at the leading edge of both halves, the second one's past the middle.
    private static let duoLeading = [(at: 0.0, share: 0.9), (at: 0.3, share: 0.6), (at: 0.51, share: 0.42), (at: 0.85, share: 0.0)]

    /// The fade at the leading edge: how much of the theme color at which place.
    static func stops(duo: Bool) -> [(at: Double, share: Double)] { duo ? duoLeading : leading }

    /// How much of the theme color it lays over the point [x], [y] of the background (0 to 1).
    static func share(_ x: Double, _ y: Double, duo: Bool) -> Double {
        strength * (1 - (1 - min(max((y - lower) / (1 - lower), 0), 1)) * (1 - gradient(stops(duo: duo), x)))
    }

    /// The share of [stops] at [x].
    static func gradient(_ stops: [(at: Double, share: Double)], _ x: Double) -> Double {
        guard let next = stops.firstIndex(where: { $0.at > x }) else { return stops.last?.share ?? 0 }
        guard next > 0 else { return stops[0].share }
        let from = stops[next - 1], to = stops[next]
        return from.share + (to.share - from.share) * (x - from.at) / (to.at - from.at)
    }
}

/// One game's background (`HeroArt`): what of it shows is decided here, and drawn by the backdrop's pass ([scene]). The rendered picture lies
/// over the hero area, centred on the screen and tilted by the slow orbit; a game without an image shows its placeholder art, unblurred and
/// still. An animated hero plays over its
/// still first frame (``HeroLive``) once the game has stayed focused for ``AnimatedPlayback/heroDwell``, while [animate]
/// allows it and motion is not reduced. When it stops while the hero stays (a portal opens, motion is reduced) it is held,
/// paused on the frame it showed, and released after ``AnimatedPlayback/heroHold`` (the still first frame shows again).
struct HeroArt: View {
    let art: GameArt
    let blur: Int
    let reduced: Bool
    let animate: Bool
    let scene: HeroScene
    @Environment(HomeArt.self) private var homeArt
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.displayScale) private var displayScale
    @State private var dwelled = false
    /// The animation is decoded and drawn.
    @State private var live = false
    @State private var released = false

    /// One game with one picture; another picture of the same game cross-fades too.
    static func key(_ art: GameArt) -> String {
        art.id + (art.image.map { "\(ObjectIdentifier($0).hashValue)" } ?? "-") + (art.animation?.key ?? "")
    }

    var body: some View {
        let area = HeroArea.of(stageWidth: stage.width, stageHeight: stage.height), key = Self.key(art)
        let playing = art.image != nil && art.animation != nil && !reduced
            && AnimatedPlayback.heroMayPlay(animate: animate, dwelledMillis: dwelled ? AnimatedPlayback.heroDwell : 0)
        let held = live && !playing && !released && (!animate || reduced)
        // Decided in the update that adds or removes the animation, so the hero is never without both
        let liveOn = playing || held
        Color.clear
            .overlay {
                if liveOn, let image = art.image, let animation = art.animation {
                    HeroLive(still: image, animation: animation, blur: blur, area: area, play: playing, key: key, scene: scene) { live = $0 }
                }
            }
            .allowsHitTesting(false)
            .task(id: PictureKey(blur: art.image == nil ? 0 : blur, area: area, scale: art.image == nil ? stage.scale * displayScale : 0)) {
                let picture: HeroPicture?
                if art.image == nil {
                    picture = await placeholder(area)
                } else if let image = await homeArt.background(art, blur: blur, area: area, behindTexts: true) {
                    picture = await HeroTextures.shared.picture(image)
                } else {
                    picture = nil
                }
                if !Task.isCancelled { scene.show(key, picture) }
            }
            // The animation starts only after the game has stayed in focus for a moment, so holding or tapping the D-pad does not
            // create and drop a decoder per step; losing the focus ends it at once
            .task(id: animate) {
                dwelled = false
                guard animate else { return }
                try? await Task.sleep(for: .milliseconds(AnimatedPlayback.heroDwell))
                guard !Task.isCancelled else { return }
                dwelled = true
            }
            .task(id: HoldKey(playing: playing, live: live)) {
                if playing {
                    released = false
                } else if live {
                    try? await Task.sleep(for: .milliseconds(AnimatedPlayback.heroHold))
                    guard !Task.isCancelled else { return }
                    released = true
                }
            }
            .onChange(of: liveOn) { _, now in
                // Together, so the hero is never without both
                if !now {
                    scene.still(key, shows: true)
                    scene.stop(key)
                }
            }
            // The still hero leaves once the animation has faded in over it (its soft diagonal edge must not show the first frame)
            .task(id: live && liveOn) {
                guard live && liveOn else { return scene.still(key, shows: true) }
                try? await Task.sleep(for: .milliseconds(Motion.fade))
                guard !Task.isCancelled else { return }
                scene.still(key, shows: false)
            }
    }

    private struct PictureKey: Equatable {
        let blur: Int
        let area: HeroArea
        /// Pixels per stage pixel of a placeholder; a rendered picture has a size of its own.
        let scale: Double
    }

    private struct HoldKey: Equatable {
        let playing: Bool
        let live: Bool
    }

    /// The placeholder art as it lies on the screen, fading out diagonally over it (the rendered picture has the fade in it).
    private func placeholder(_ area: HeroArea) async -> HeroPicture? {
        let size = CGSize(width: stage.px(stage.width), height: stage.px(stage.height))
        return await HeroTextures.shared.picture(named: "\(art.hue)/\(art.hue2)/\(art.icon)/\(size.width)x\(size.height)/\(stage.scale)@\(displayScale)") {
            let renderer = ImageRenderer(content: HeroPlaceholder(art: art, area: area).frame(width: size.width, height: size.height)
                .environment(\.stage, stage).environment(\.duo, duo))
            renderer.scale = displayScale
            return renderer.cgImage
        }
    }
}

/// A placeholder background, the size of the screen.
struct HeroPlaceholder: View {
    let art: GameArt
    let area: HeroArea
    @Environment(\.stage) private var stage

    var body: some View {
        Color.clear
            .overlay {
                PlaceholderArt(hue: art.hue, hue2: art.hue2, icon: art.icon, glyphSize: 1050, glyphRight: 84, glyphTop: -0.14, glyphAlpha: 0.14)
                    .frame(width: stage.px(area.width), height: stage.px(area.height))
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3), .init(color: .clear, location: 0.95)],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            .clipped()
    }
}

/// The playing animated game background (`HeroLive`): each frame is decoded and rendered exactly like the still one
/// (``HeroFrameRender``), then drawn over the hero area with the same tilt ([scene]). It loops without a jump (``LoopedAnimation``),
/// fades in over the still once decoded, and exists while composed; [play] false pauses it on the frame it shows (the
/// caller removes it to release it), and it plays its newest pass from the start when [play] or the app's foreground
/// comes back.
private struct HeroLive: View {
    let still: CGImage
    let animation: AnimatedSource
    let blur: Int
    let area: HeroArea
    let play: Bool
    let key: String
    let scene: HeroScene
    let onLive: (Bool) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var looped: LoopedAnimation?

    var body: some View {
        let running = play && scenePhase == .active
        Color.clear
            .task(id: "\(animation.key)/\(blur)/\(area.width)x\(area.height)") {
                looped = nil
                scene.stop(key)
                onLive(false)
                let (still, blur, area) = (still, blur, area)
                let prepare = Task.detached(priority: .userInitiated) { HeroFrameRender(still: still, blur: blur, area: area) }
                guard let render = await prepare.value, !Task.isCancelled,
                      let loaded = await LoopedAnimation.load(animation.data, label: animation.key, maxWidth: render.decodeWidth,
                                                              render: render.frame),
                      !Task.isCancelled else { return }
                looped = loaded
                scene.play(key, loaded)
                onLive(true)
            }
            .onChange(of: running, initial: true) { _, now in
                if now { looped?.restart() }
                scene.hold(key, !now)
            }
            .onDisappear { onLive(false) }
    }
}
