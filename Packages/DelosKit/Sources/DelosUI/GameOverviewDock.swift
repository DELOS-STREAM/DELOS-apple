import CoreText
import DelosData
import DelosInput
import SwiftUI

/// The overview viewer's dock layout (Android `screens/DockFit.kt`; audit P1 #10, owner 2026-12-15: prototype
/// `build/audit-protos/viewer-dock` variant B "title as caption"). ``Layout/today``: the count and the name in the dock's title
/// column. ``Layout/caption``: they move into a glass caption at the top left, in Close's row; the dock keeps its height, the seek
/// row and the centred transport. [muteOnly]: the volume slider folds into Mute (focused, Left / Right change the volume);
/// [bottom]: the dock's lower edge from the stage's bottom; [closeTop]: Close's top from the stage's top (stage px).
struct OverviewDockFit: Equatable, Sendable {
    enum Layout: Equatable, Sendable { case today, caption }

    let layout: Layout
    let muteOnly: Bool
    let bottom: Double
    let closeTop: Double

    /// The least room the name keeps beside the count in the dock (stage px).
    static let nameMin = 120.0

    /// How far a dock button's focus ring reaches past its unscaled bounds: its 1.08 growth and the ring (stage px).
    static func ringReach(_ size: Double) -> Double { size * 0.04 + 4 }

    /// Forward's least distance to the sound controls: two focus rings (4 px band, half outside) and the 8 px of clear space.
    static let forwardGap = 2 * (ringReach(92) + 2) + 8

    /// The distance from Forward (centre + 88, 92 wide) to the sound controls (width − 364) on a stage [width] wide (stage px).
    static func forwardToSound(_ width: Double) -> Double { (width - 364) - (width / 2 + 180) }

    /// Whether the volume folds into Mute: Mute with its slider would come within ``forwardGap`` of Forward.
    static func muteOnly(_ width: Double) -> Bool { forwardToSound(width) < forwardGap }

    /// The dock's title column on a stage [width] wide with [items] page dots' worth of media: it ends before the transport.
    static func titleColumn(_ width: Double, items: Int) -> Double {
        let dots = 74 + 26 * Double(min(items, OverviewDock.pageDots)) + 28
        return max(min((width - 128 - 564) / 2 - 74, width / 2 - dots / 2 - 102 - 24 - 172), 0)
    }

    /// The dock on a stage [stageWidth] wide: today while Forward keeps ``forwardGap`` to the sound ([forwardToSound]) and the name
    /// keeps [nameMin] beside the count ([nameRoom]); else the caption.
    static func fit(stageWidth: Double, bottom: Double, closeTop: Double, forwardToSound: Double, nameRoom: Double,
                    nameMin: Double = nameMin) -> OverviewDockFit {
        let today = forwardToSound >= forwardGap && nameRoom >= nameMin
        return OverviewDockFit(layout: today ? .today : .caption, muteOnly: muteOnly(stageWidth), bottom: bottom, closeTop: closeTop)
    }

    /// The dock's bottom: the content area above the hint bar, Play's ring counted (stage px from the bottom).
    static func bottom(stageHeight: Double, safeTop: Double, safeBottom: Double) -> Double {
        ContentArea(stageHeight: stageHeight, safeTop: safeTop, safeBottom: safeBottom, header: .edge,
                    footer: .hintBar, reach: ringReach(124)).bottom
    }

    /// Close's top: the content area under the top edge, its focus ring counted (stage px from the top).
    static func closeTop(stageHeight: Double, safeTop: Double, safeBottom: Double, closeSize: Double) -> Double {
        ContentArea(stageHeight: stageHeight, safeTop: safeTop, safeBottom: safeBottom, header: .edge,
                    footer: .edge, reach: ringReach(closeSize)).top
    }
}

/// The viewer's dock (variant A): one tall glass panel across the bottom. A video's has the timeline (buffered and played,
/// the elapsed and the remaining time) over a row of the count and title, the transport centred on the screen and the
/// sound; a screenshot's has previous, a page indicator and next instead of the timeline and the transport.
struct OverviewDock: View {
    let session: OverviewSession
    let media: [OverviewContent.Media]
    let index: Int
    /// A video that can play: the timeline, the transport and the sound.
    let playable: Bool
    let title: String
    let go: (Int) -> Void
    /// The viewer's one focus ring: the dock's stops and close share it (``OverviewViewer``).
    let ring: Namespace.ID
    /// The count and the name stand in the caption beside Close instead of the dock (``OverviewDockFit``).
    var caption = false
    /// The volume folds into Mute: Left / Right on Mute change it, a small bar shows above it while it is focused.
    var muteOnly = false
    /// One display of iPhone Duo wide: the transport and Mute stand in the middle as one group (``OverviewViewerDuo/tight(_:)``).
    var tight = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    /// The group is as wide as previous … next (564), a gap and Mute: how far its transport is left of the middle and Mute right of it.
    private static let tightShift = (26.0 + 72) / 2, tightMute = (564.0 + 26) / 2

    private var video: OverviewVideo { session.video }
    private var controls: OverviewViewerControls { video.controls }
    /// The focus ring shows for the controller and the keyboard only.
    static var ringShown: Bool {
        let kind = ControllerGlyphs.shared.kind
        return kind == .controller || kind == .keyboard
    }

    /// How far a video-only part sits below its place while it is hidden (stage pixels; Android `OverviewDock.kt:345`).
    static let hiddenDrop = 49.0
    /// A video-only part's height at rest while it is hidden, from its top edge (Android `OverviewDock.kt:381`:
    /// `scaleY = .6 + .4 * morph`).
    static let hiddenScale = 0.6

    /// The dock morphs between its video and screenshot variants as Android's does (`OverviewDock.kt:239-389`): the
    /// glass takes the new size, the shared parts (the count and title, previous and next) glide to their new places, the
    /// page dots fade between the two places of the lower row, and the video-only parts (the timeline, the transport and the
    /// sound) fade out in place, 49 px lower and squashed to 0.6 of their height from their top edge. One spring
    /// (``OverviewViewerMotion``) drives it all; with reduced motion the parts take their places at once and only fade.
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let panelWidth = playable ? width : max(stage.px(600), width - stage.px(128))
            let panelHeight = stage.px(playable ? 248 : 150)
            // The middle of the lower row, up from the dock's bottom edge: 94 px on a video, 74 px on a screenshot
            let rowY = stage.px(playable ? 94 : 74)
            let videoRowY = stage.px(94)
            let middleWidth = playable ? stage.px(564) : pageWidth + stage.px(204)
            let shift = tight && playable ? stage.px(Self.tightShift) : 0
            let infoWidth = Self.infoWidth(width: width, pageWidth: pageWidth, px: stage.px)
            ZStack(alignment: .bottom) {
                // Only the glass changes its size through the morph (a scaled glass would squash its rounded corners); its
                // children keep their layout and move by layer transforms and opacity.
                DockGlass(radius: stage.px(46))
                    .frame(width: panelWidth, height: panelHeight)
                info
                    .opacity(caption ? 0 : 1)
                    .frame(width: infoWidth, height: stage.px(54), alignment: .leading)
                    .offset(x: -panelWidth / 2 + stage.px(44) + infoWidth / 2, y: -rowY - stage.px(1) + stage.px(27))
                timeline
                    .frame(width: width - stage.px(88), height: stage.px(52))
                    .videoPart(playable, reduced: reduced)
                    .offset(y: -stage.px(172) + (playable ? 0 : stage.px(Self.hiddenDrop)))
                    .shownWhen(playable)
                navigation(.previous, symbol: Symbols.playerPrevious, enabled: index > 0) { go(index - 1) }
                    .offset(x: -(middleWidth - stage.px(76)) / 2 - shift, y: -rowY + stage.px(38))
                transport
                    .opacity(playable ? 1 : 0)
                    .animation(OverviewViewerMotion.animation(reduced: reduced), value: playable)
                    .offset(x: -shift, y: -videoRowY + stage.px(62) + (playable ? 0 : stage.px(Self.hiddenDrop)))
                    .shownWhen(playable)
                pages
                    .opacity(playable ? 0 : 1)
                    .animation(OverviewViewerMotion.animation(reduced: reduced), value: playable)
                    .offset(y: -rowY + stage.px(38))
                    .shownWhen(!playable)
                navigation(.next, symbol: Symbols.playerNext, enabled: index + 1 < media.count) { go(index + 1) }
                    .offset(x: (middleWidth - stage.px(76)) / 2 - shift, y: -rowY + stage.px(38))
                sound
                    .videoPart(playable, reduced: reduced)
                    // Mute alone keeps the sound's right edge (Android `rect(w - 180, …, 72, 72)`)
                    .offset(x: tight ? stage.px(Self.tightMute) : width / 2 - stage.px(44 + (muteOnly ? 36 : 128)), y: -videoRowY + stage.px(36) + (playable ? 0 : stage.px(Self.hiddenDrop)))
                    .shownWhen(playable)
            }
            .frame(width: width, height: stage.px(248), alignment: .bottom)
            .animation(reduced ? nil : OverviewViewerMotion.animation(reduced: false), value: playable)
            .simultaneousGesture(TapGesture().onEnded { controls.onInput() })
        }
        .frame(height: stage.px(248))
    }

    /// The focused control, for its look (the controller and the keyboard only).
    private func focused(_ id: OverviewDockFocus) -> Bool { Self.ringShown && controls.focus == id }

    /// How far the focus ring stands out of [focus]'s frame (stage pixels): the sliders keep a margin, a button's ring
    /// clears its 1.08 focus scale.
    static func ringInflate(_ focus: OverviewDockFocus) -> Double {
        switch focus {
        // The timeline has no dock ring: its knob wears it (``DockTimeline``; owner, 2026-12-15)
        case .timeline: 0
        case .volume: 6
        case .play: OverviewDockFit.ringReach(124)
        case .back, .forward: OverviewDockFit.ringReach(92)
        case .mute: OverviewDockFit.ringReach(72)
        case .close, .previous, .next: OverviewDockFit.ringReach(76)
        }
    }

    private var timeline: some View {
        HStack(spacing: stage.px(22)) {
            Text(OverviewVideo.clock(video.time)).frame(width: stage.px(104), alignment: .trailing)
            // The ring hugs the bar's 24 px middle (Android `OverviewDock.kt:360`: the row inset by 126 and 14 px)
            DockTimeline(video: video, focused: focused(.timeline)).stop(.timeline, in: ring, height: stage.px(24))
            Text("\u{2212}" + OverviewVideo.clock(max(0, video.duration - video.time)))
                .frame(width: stage.px(104), alignment: .leading)
        }
        .font(DelosFonts.figtree(stage.tpx(22), .bold))
        .foregroundStyle(colors.text2.color)
        .monospacedDigit()
    }

    private func navigation(_ focus: OverviewDockFocus, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        DockButton(symbol: symbol, size: 76, label: L(focus == .previous ? "overview_previous" : "overview_next"), enabled: enabled,
                   focused: focused(focus), action: action)
            .stop(focus, in: ring)
    }

    /// The count in gold and "N / M · title", on one line: the count stays put, only a title too long for the column
    /// scrolls. The new item's count and title replace the old ones at once while the row glides (as on Android, no
    /// crossfade of two titles over each other).
    private var info: some View { OverviewDockTitle(index: index, count: media.count, title: title) }

    /// Back, play and forward; each squashes from its own top edge while it is hidden (Android places them as three parts).
    private var transport: some View {
        HStack(spacing: stage.px(26)) {
            DockButton(symbol: Symbols.playerSeekBack, size: 92, label: L("overview_video_back"), ten: true, focused: focused(.back)) {
                video.seek(by: -OverviewViewerControls.seekStep)
                controls.seekFlash(-1)
            }
            .stop(.back, in: ring)
            .squashed(!playable && !reduced)
            DockButton(symbol: video.playing ? Symbols.playerPause : Symbols.playerPlay, size: 124,
                       label: video.playing ? L("overview_hint_pause") : L("overview_hint_play"), primary: true, focused: focused(.play)) { video.toggle() }
                .stop(.play, in: ring)
                .squashed(!playable && !reduced)
            DockButton(symbol: Symbols.playerSeekForward, size: 92, label: L("overview_video_forward"), ten: true, focused: focused(.forward)) {
                video.seek(by: OverviewViewerControls.seekStep)
                controls.seekFlash(1)
            }
            .stop(.forward, in: ring)
            .squashed(!playable && !reduced)
        }
    }

    /// A screenshot: previous, the page dots (videos as rings, the current one a gold pill that widens its own slot; a
    /// window of ``pageDots`` around the current item in a longer gallery) and next. Only L1 and R1 browse with the
    /// controller; a dot is a touch and pointer target.
    private var pages: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.pageWindow(count: media.count, shown: index)), id: \.self) { k in
                let on = k == index
                Capsule()
                    .fill(on ? colors.accent.color : (media[k].kind == .video ? Color.clear : Color.white.opacity(0.4)))
                    .overlay {
                        if !on, media[k].kind == .video { Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: stage.px(2)) }
                    }
                    .frame(width: stage.px(on ? 40 : 12), height: stage.px(12))
                    .frame(width: stage.px(on ? 54 : 26), height: stage.px(76))
                    .contentShape(Rectangle())
                    .onTapGesture { go(k) }
            }
        }
        .animation(reduced ? nil : .spring(response: 0.36, dampingFraction: 0.6), value: index)
        .frame(width: pageWidth, height: stage.px(76))
        .background(Capsule().fill(Color.white.opacity(0.08)).overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: stage.px(1))))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(index + 1) " + L("overview_viewer_count", media.count, title))
    }

    /// The dots' pill: 37 px inside each end, 26 px slots and the current item's 54 px one.
    private var pageWidth: CGFloat { stage.px(Double(min(media.count, Self.pageDots)) * 26 + 28 + 74) }

    /// At most this many page dots: a longer gallery shows a window of them around the current item.
    nonisolated static let pageDots = 9

    /// The items whose dots show: ``pageDots`` around [shown], kept inside the gallery of [count] items.
    static func pageWindow(count: Int, shown: Int) -> Range<Int> {
        guard count > pageDots else { return 0..<max(count, 0) }
        let first = min(max(shown - pageDots / 2, 0), count - pageDots)
        return first..<first + pageDots
    }

    /// The title column's width (points, the dock [width] wide, [px] the stage's pixels): as wide as the video variant
    /// gives it, and ending 24 px before the previous button in the screenshot variant, whose dots ([pageWidth]) sit
    /// between previous and next, so the title never runs under the transport.
    static func infoWidth(width: CGFloat, pageWidth: CGFloat, px: (Double) -> CGFloat) -> CGFloat {
        let panel = max(px(600), width - px(128))
        let video = (panel - px(148) - max(px(564), pageWidth + px(204))) / 2
        let beforePrevious = panel / 2 - px(44) - (pageWidth + px(204)) / 2 - px(24)
        return max(0, min(video, beforePrevious))
    }

    /// Mute (72 px) and the volume slider (170 px), 14 px apart; Mute alone where the volume folds into it ([muteOnly]), with a
    /// small volume bar above it while it is focused.
    private var sound: some View {
        HStack(spacing: stage.px(14)) {
            DockButton(symbol: Self.speaker(muted: video.muted, volume: video.volume), size: 72,
                       label: video.muted ? L("overview_hint_unmute") : L("overview_hint_mute"), focused: focused(.mute)) { video.toggleMute() }
                .stop(.mute, in: ring)
                .overlay(alignment: .top) {
                    if muteOnly && focused(.mute) {
                        DockVolumePop(video: video).offset(y: -stage.px(58)).allowsHitTesting(false)
                    }
                }
            if !muteOnly {
                // The ring hugs the slider's 36 px middle (Android `OverviewDock.kt:362`: the sound's box from 86 px, 18 px in)
                DockVolume(video: video, focused: focused(.volume))
                    .frame(width: stage.px(170), height: stage.px(44))
                    .stop(.volume, in: ring, height: stage.px(36))
            }
        }
    }

    /// The sound's icon: muted, none, low (under half) or high.
    static func speaker(muted: Bool, volume: Double) -> String {
        if muted { return Symbols.playerMuted }
        if volume <= 0 { return Symbols.playerVolumeNone }
        return volume < 50 ? Symbols.playerVolumeLow : Symbols.playerSound
    }
}

extension View {
    /// A stop of the viewer's focus: the ring takes its frame (or the middle [height] of it) while it is focused.
    func stop(_ id: OverviewDockFocus, in ring: Namespace.ID, height: CGFloat? = nil) -> some View {
        background(Color.clear.frame(height: height).matchedGeometryEffect(id: id, in: ring, properties: .frame, isSource: true))
    }
}

private extension View {
    /// A video-only part while [shown] is false: faded out and squashed from its top edge (not with reduced motion).
    func videoPart(_ shown: Bool, reduced: Bool) -> some View {
        squashed(!shown && !reduced)
            .opacity(shown ? 1 : 0)
            .animation(OverviewViewerMotion.animation(reduced: reduced), value: shown)
    }

    /// Squashed to ``OverviewDock/hiddenScale`` of its height from its top edge.
    func squashed(_ on: Bool) -> some View {
        scaleEffect(x: 1, y: on ? OverviewDock.hiddenScale : 1, anchor: .top)
    }

    /// Touch, the pointer and VoiceOver reach the part only while it shows.
    func shownWhen(_ shown: Bool) -> some View {
        allowsHitTesting(shown).accessibilityHidden(!shown)
    }
}

/// The dock's glass: Liquid Glass with the side menu panel's tint, so its text reads over any screenshot or trailer.
struct DockGlass: View {
    let radius: CGFloat
    @Environment(\.delosColors) private var colors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The side menu's panel glass (TopNav SideMenu: regular Liquid Glass with the surface3 token at the panel's share): the dock
        // over a bright screenshot needs a panel's contrast, and a lighter navy tint left its text unreadable (owner's iPhone,
        // 2026-12-16)
        GlassShape(shape, tint: colors.surface3, role: .panel)
            .environment(\.colorScheme, .dark)
    }
}

/// The gold focus ring of the controller and the keyboard: a 4 px ring over a soft 14 px glow, [inflate] outside the
/// focused control's frame.
struct ViewerDockRing: View {
    let inflate: CGFloat
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        ZStack {
            Capsule().stroke(colors.accent.color.opacity(0.28), lineWidth: stage.px(14))
            Capsule().stroke(colors.accent.color, lineWidth: stage.px(4))
        }
        .padding(-inflate)
    }
}

/// A round dock button: [size] stage pixels, its glyph optically centred (``InkSymbol``). The primary one (play) is the
/// gold disc with a gold glow under it; [ten] draws the seek step's seconds inside the seek arrows. [focused] (the controller and the
/// keyboard): it grows to 1.08 on a spring, its fill lightens and its glyph fills.
struct DockButton: View {
    let symbol: String
    let size: Double
    let label: String
    var primary = false
    var ten = false
    var enabled = true
    var focused = false
    let action: () -> Void
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                InkSymbol(symbol: symbol, size: Self.glyph(size, ten: ten), color: primary ? colors.onAccent : colors.text,
                          filled: focused, centroid: symbol == Symbols.playerPlay)
                if ten {
                    Text("\(Int(OverviewViewerControls.seekStep))")
                        .font(DelosFonts.figtree(stage.tpx(size * 0.19), .heavy))
                        .foregroundStyle(colors.text.color)
                        .offset(y: stage.px(size * 0.02))
                }
            }
            .frame(width: stage.px(size), height: stage.px(size))
            .background {
                if primary {
                    Circle().fill(colors.accent.color)
                        .softShadow(color: colors.accent.color.opacity(0.45), radius: stage.px(20 * size / 124), y: stage.px(14))
                } else {
                    Circle().fill(Color.white.opacity(focused ? 0.2 : hovered ? 0.18 : 0.08))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: stage.px(1)))
                }
            }
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.35)
            .scaleEffect(focused && !reduced ? 1.08 : 1)
            .animation(reduced ? nil : .spring(response: 0.42, dampingFraction: 0.6), value: focused)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        #if !os(tvOS)
        .onHover { hovered = $0 }
        #endif
        .accessibilityLabel(label)
    }

    /// The glyph's em for a button [size] wide: about 0.44 of it, 0.62 for the seek arrows around their seconds.
    static func glyph(_ size: Double, ten: Bool = false) -> Double { (size * (ten ? 0.62 : 0.44)).rounded() }
}

/// A Phosphor glyph drawn as its outline, placed so its ink is centred in the frame: the middle of its ink bounds, or with
/// [centroid] the centroid of its area (the play triangle sits a little right of its box, as the eye expects). A glyph of
/// the font's text layout sits by its advance and line metrics instead, which leaves most icons off centre.
struct InkSymbol: View {
    let symbol: String
    let size: Double
    var color: RGBA
    var filled = false
    var centroid = false
    @Environment(\.stage) private var stage

    var body: some View {
        InkShape(path: Path(InkGlyph.path(symbol, size: stage.tpx(size), filled: filled, centroid: centroid)))
            .fill(color.color)
            .accessibilityHidden(true)
    }
}

private struct InkShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }
}

/// Glyph outlines centred on the origin, cached by glyph, em and centring.
@MainActor
enum InkGlyph {
    private struct Key: Hashable {
        let symbol: String
        let size: CGFloat
        let filled: Bool
        let centroid: Bool
    }

    private static var cache: [Key: CGPath] = [:]

    /// [symbol]'s outline at [size] points, y down, its ink centre (or area centroid) on the origin.
    static func path(_ symbol: String, size: CGFloat, filled: Bool, centroid: Bool = false) -> CGPath {
        let key = Key(symbol: symbol, size: size, filled: filled, centroid: centroid)
        if let cached = cache[key] { return cached }
        let font = CTFontCreateWithName((filled ? "Phosphor-Fill" : "Phosphor") as CFString, size, nil)
        let chars = Array(symbol.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        var outline = CGPath(rect: .zero, transform: nil)
        if CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count), let glyph = CTFontCreatePathForGlyph(font, glyphs[0], nil) {
            var flip = CGAffineTransform(scaleX: 1, y: -1)
            outline = glyph.copy(using: &flip) ?? glyph
        }
        let box = outline.boundingBoxOfPath
        let centre = centroid ? Self.centroid(outline) ?? CGPoint(x: box.midX, y: box.midY) : CGPoint(x: box.midX, y: box.midY)
        var move = CGAffineTransform(translationX: -centre.x, y: -centre.y)
        let placed = outline.copy(using: &move) ?? outline
        cache[key] = placed
        return placed
    }

    /// The area centroid of [path]'s closed contours (shoelace over the flattened outline); nil without area.
    static func centroid(_ path: CGPath) -> CGPoint? {
        var area = 0.0, cx = 0.0, cy = 0.0
        var points: [CGPoint] = []
        func close() {
            guard points.count > 2 else { points.removeAll(); return }
            for i in points.indices {
                let p = points[i], q = points[(i + 1) % points.count]
                let cross = Double(p.x * q.y - q.x * p.y)
                area += cross
                cx += Double(p.x + q.x) * cross
                cy += Double(p.y + q.y) * cross
            }
            points.removeAll()
        }
        path.applyWithBlock { element in
            let e = element.pointee
            let last = points.last ?? .zero
            switch e.type {
            case .moveToPoint:
                close()
                points.append(e.points[0])
            case .addLineToPoint:
                points.append(e.points[0])
            case .addQuadCurveToPoint:
                let c = e.points[0], end = e.points[1]
                for s in 1...8 {
                    let t = CGFloat(s) / 8, u = 1 - t
                    points.append(CGPoint(x: u * u * last.x + 2 * u * t * c.x + t * t * end.x, y: u * u * last.y + 2 * u * t * c.y + t * t * end.y))
                }
            case .addCurveToPoint:
                let c1 = e.points[0], c2 = e.points[1], end = e.points[2]
                for s in 1...8 {
                    let t = CGFloat(s) / 8, u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    points.append(CGPoint(x: a * last.x + b * c1.x + c * c2.x + d * end.x, y: a * last.y + b * c1.y + c * c2.y + d * end.y))
                }
            case .closeSubpath:
                close()
            @unknown default: break
            }
        }
        close()
        guard abs(area) > 1e-6 else { return nil }
        return CGPoint(x: cx / (3 * area), y: cy / (3 * area))
    }
}

/// The dock's timeline: the track, the buffered and the played share, and a white knob at the playhead. It thickens from
/// 10 to 16 px while it is [focused], dragged or hovered. Dragging seeks where it is let go (the overlay holds
/// meanwhile); the pointer's hover shows the time under it.
struct DockTimeline: View {
    /// The radius of the knob's focus ring, stage px: the 12 px knob, 4 px of air, then the 4 px ring's middle (Android `KNOB_RING`).
    static let knobRing = 18.0
    let video: OverviewVideo
    var focused = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var scrub: Double?
    @State private var hover: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let played = scrub ?? (video.duration > 0 ? min(max(video.time / video.duration, 0), 1) : 0)
            let active = focused || scrub != nil || hover != nil
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Color.white.opacity(0.32)).frame(width: w * min(max(video.loaded, 0), 1))
                Capsule().fill(colors.accent.color).frame(width: w * played)
            }
            .frame(height: stage.px(active ? 16 : 10))
            .overlay(alignment: .leading) {
                ZStack {
                    Circle().fill(Color.white)
                        .shadow(color: .black.opacity(0.35), radius: stage.px(2), y: stage.px(2))
                        .frame(width: stage.px(24), height: stage.px(24))
                    // Focused, the knob alone wears the dock's gold ring (``ViewerDockRing``'s strokes, ``knobRing`` px round), fading
                    // in over ``Motion/ringIn`` and out over ``Motion/ringOut`` (Android 5454f876e: no ring round the whole bar)
                    ZStack {
                        Circle().stroke(colors.accent.color.opacity(0.28), lineWidth: stage.px(14))
                        Circle().stroke(colors.accent.color, lineWidth: stage.px(4))
                    }
                    .frame(width: stage.px(2 * Self.knobRing), height: stage.px(2 * Self.knobRing))
                    .opacity(focused ? 1 : 0)
                    .animation(Motion.out(focused ? Motion.ringIn : Motion.ringOut), value: focused)
                }
                .frame(width: stage.px(24), height: stage.px(24))
                .offset(x: w * played - stage.px(12))
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.3), value: active)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let x = hover ?? scrub.map({ CGFloat($0) * w }), video.duration > 0 {
                    Text(OverviewVideo.clock(Double(x / w) * video.duration))
                        .font(DelosFonts.figtree(stage.tpx(20), .bold))
                        .monospacedDigit()
                        .foregroundStyle(colors.text.color)
                        .padding(.horizontal, stage.px(12))
                        .frame(height: stage.px(36))
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .fixedSize()
                        .position(x: min(max(x, stage.px(40)), w - stage.px(40)), y: -stage.px(22))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            #if !os(tvOS)
            .sureDrag(minimumDistance: 0, onChanged: { value in
                video.controls.onInput()
                video.controls.dragging = true
                scrub = min(max(value.location.x / w, 0), 1)
            }, onEnded: { value in
                video.controls.dragging = false
                video.controls.onInput()
                video.seek(to: min(max(value.location.x / w, 0), 1))
                scrub = nil
            }, onCancelled: { _ in
                video.controls.dragging = false
                video.controls.onInput()
                scrub = nil
            })
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = min(max(point.x, 0), w)
                case .ended: hover = nil
                }
            }
            #endif
        }
        .accessibilityElement()
        .accessibilityLabel(L("overview_hint_seek"))
        .accessibilityValue(OverviewVideo.clock(video.time))
        .accessibilityAdjustableAction { direction in
            video.seek(by: direction == .increment ? OverviewViewerControls.seekStep : -OverviewViewerControls.seekStep)
        }
    }
}

/// The dock's count in gold and "/ M ·" with the item's name (Android `TitleRow`): in the dock's title column, or in the caption
/// beside Close (``OverviewDockFit``).
struct OverviewDockTitle: View {
    let index: Int
    let count: Int
    let title: String
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
            Text("\(index + 1)").font(DelosFonts.unbounded(stage.tpx(34), .bold)).foregroundStyle(colors.accentText.color).fixedSize()
            Text(Self.count(count)).fixedSize()
            MarqueeLabel(text: title, active: true, bounce: true)
        }
        .font(DelosFonts.figtree(stage.tpx(28), .bold)).foregroundStyle(colors.text.color)
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .animation(nil, value: index)
        .animation(nil, value: title)
    }

    /// "/ M ·": the count stays put; only a title too long for the column scrolls.
    static func count(_ count: Int) -> String { L("overview_viewer_count", count, "").trimmingCharacters(in: .whitespaces) }

    /// The count's width before the name (the number, its 10 px gap and "/ M ·"), stage px, measured as drawn.
    @MainActor static func width(index: Int, count: Int, stage: Stage) -> Double {
        let number = DelosFonts.width("\(index + 1)", DelosFonts.unboundedFont(stage.tpx(34), weight: 700))
        let text = DelosFonts.width(Self.count(count), DelosFonts.figtreeFont(stage.tpx(28), weight: 700))
        return Double(number + text) / stage.scale + 10
    }
}

/// Mute-only sound's volume (Android `VolumePop`): a small bar above Mute while it is focused (Left / Right change it), in the
/// dock's own glass.
struct DockVolumePop: View {
    let video: OverviewVideo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    /// The bar's width, stage px.
    static let width = 150.0

    var body: some View {
        let level = video.muted ? 0 : video.volume / 100
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.18)).frame(height: stage.px(8))
            Capsule().fill(colors.text.color).frame(width: stage.px((Self.width - 36) * level), height: stage.px(8)).opacity(level > 0 ? 1 : 0)
        }
        .padding(.horizontal, stage.px(18))
        .frame(width: stage.px(Self.width), height: stage.px(44))
        .background { DockGlass(radius: stage.px(22)) }
    }
}

/// The dock's volume slider (0…100): an 8 px track, the level in white and a white knob that grows to 1.25 while it is
/// [focused]; dragging it holds the overlay.
struct DockVolume: View {
    let video: OverviewVideo
    var focused = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let level = video.muted ? 0 : video.volume / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(colors.text.color).frame(width: w * level)
            }
            .frame(height: stage.px(8))
            .overlay(alignment: .leading) {
                Circle().fill(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: stage.px(2), y: stage.px(2))
                    .frame(width: stage.px(22), height: stage.px(22))
                    .scaleEffect(focused ? 1.25 : 1)
                    .animation(reduced ? nil : .spring(response: 0.31, dampingFraction: 0.55), value: focused)
                    .offset(x: w * level - stage.px(11))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            #if !os(tvOS)
            .sureDrag(minimumDistance: 0, onChanged: { value in
                video.controls.onInput()
                video.controls.dragging = true
                video.setVolume(min(max(value.location.x / w, 0), 1) * 100)
            }, onEnded: { _ in
                video.controls.dragging = false
                video.controls.onInput()
            }, onCancelled: { _ in
                video.controls.dragging = false
                video.controls.onInput()
            })
            #endif
        }
        .accessibilityElement()
        .accessibilityLabel(L("overview_video_volume"))
        .accessibilityValue("\(Int(video.muted ? 0 : video.volume))")
        .accessibilityAdjustableAction { direction in
            video.setVolume(video.volume + (direction == .increment ? 10 : -10))
        }
    }
}

/// The seek feedback (variant B's arc flash): a gold arc on the side of the seek with the running total of seekStep presses, that
/// nudges outwards on each press and fades after ``OverviewViewerControls/flashHold``.
struct SeekFlashView: View {
    let flash: OverviewViewerControls.SeekFlash
    let onDone: (Int) -> Void
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var nudge = 0.0

    var body: some View {
        let d = Double(flash.direction)
        ZStack {
            // The arc: the side of a ring, the open side towards the middle of the screen
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(colors.accent.color.opacity(0.85), style: StrokeStyle(lineWidth: stage.px(10), lineCap: .round))
                .rotationEffect(.degrees(d > 0 ? -54 : 126))
                .frame(width: stage.px(300), height: stage.px(300))
            Circle()
                .fill(RadialGradient(colors: [colors.accent.color.opacity(0.30), .clear], center: .center, startRadius: 0, endRadius: stage.px(150)))
                .frame(width: stage.px(300), height: stage.px(300))
            VStack(spacing: stage.px(6)) {
                InkSymbol(symbol: d > 0 ? Symbols.playerSeekForward : Symbols.playerSeekBack, size: 48, color: colors.text)
                    .frame(width: stage.px(60), height: stage.px(60))
                // The signed running total ("+5 s", "−10 s"; Android 1c3ebb447): the sign is added in code, the unit stays
                Text((d > 0 ? "+" : "\u{2212}") + "\(flash.total) s")
                    .font(DelosFonts.unbounded(stage.tpx(30), .bold))
                    .monospacedDigit()
                    .foregroundStyle(colors.text.color)
                    .contentTransition(.numericText(value: Double(flash.total)))
            }
        }
        .offset(x: stage.px(nudge * d))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: flash.serial) {
            if !reduced {
                nudge = 26
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42)) { nudge = 0 }
            }
            do { try await Task.sleep(for: OverviewViewerControls.flashHold) } catch { return }
            onDone(flash.serial)
        }
    }
}
