import CoreText
import DelosInput
import SwiftUI

/// The success green of the tutorial ("Nice!"), the stream menu's good values (`TutorialGreen`, `TutorialParts.kt:85`).
let tutorialGreen = RGBA(red: 0x6E / 255, green: 0xE7 / 255, blue: 0xA0 / 255)
/// The same for a text in the light theme.
let tutorialDeepGreen = RGBA(red: 0x14 / 255, green: 0x66 / 255, blue: 0x36 / 255)

/// A page's entrance, 0 to 1 over its first 1.1 s (`rememberEntrance`): each part reads it with its own delay
/// (``TutorialStagger``), so the kicker, the title, the text, the try pill and the stage arrive one after another.
struct TutorialEntrance: ViewModifier {
    @Binding var value: Double
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        content.onAppear {
            if reduced { value = 1; return }
            value = 0
            withAnimation(.linear(duration: 1.1)) { value = 1 }
        }
    }
}

/// Fades and lifts a part of the page in, [delay] ms of the entrance's 1.1 s later than the page (`stagger`).
struct TutorialStagger: ViewModifier, Animatable {
    var entrance: Double
    let delay: Double
    var rise = 34.0
    @Environment(\.stage) private var stage

    nonisolated var animatableData: Double {
        get { entrance }
        set { entrance = newValue }
    }

    func body(content: Content) -> some View {
        let p = Motion.easeOut(min(max((entrance * 1100 - delay) / 620, 0), 1))
        content.opacity(p).offset(y: stage.px((1 - p) * rise))
    }
}

extension View {
    func tutorialStagger(_ entrance: Double, _ delay: Double, rise: Double = 34) -> some View {
        modifier(TutorialStagger(entrance: entrance, delay: delay, rise: rise))
    }
}

struct TutorialKicker: View {
    let text: String
    var color: RGBA?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(text.uppercased())
            .font(DelosFonts.figtree(stage.tpx(22), .semibold))
            .tracking(stage.tpx(22) * 0.24)
            .foregroundStyle((color ?? colors.accentText).color)
    }
}

/// One lesson (`TutorialParts.kt · TutorialLessonPage`): what it teaches (kicker, title, text, the try pill with the step "1 / 2" of a
/// two-step lesson, the reserved Continue line), the real element on its lit stage, the progress dots. The layout comes from the
/// content area (L1-L2) by the variant chain (L6): a standard stage puts the text column (700, wider while the text is taller than the
/// area: ``standardLessonFit(width:height:textAt:scene:compactChain:)``) left of the lit stage; a compact stage, or a standard one whose
/// text fits no column, stacks them (``lessonFit(compact:width:height:text:textNoPill:progress:sideText:scene:)``: the try pill goes
/// where it leaves the element no room, the hint bar names the action and "Nice!" shows on the stage; else the text stands left of the
/// stage). Text never shrinks (L5).
struct TutorialLessonPage<Content: View>: View {
    let kicker: String
    let title: String
    /// The lesson's text, its buttons as `{TOKEN}`s and its bold words in `**` (``GlyphText``).
    let text: String
    let action: String
    let glyphs: [[HintButton]]
    /// "1 / 2" of a lesson of two steps; nil for one step.
    let step: String?
    let success: Bool
    let position: Int
    let count: Int
    /// What the lesson's element needs on the lit stage (``LessonSize/need(_:)``).
    var scene: SceneNeed?
    /// Glass inside the scene must see the covers below it rather than the stage's clip.
    var sceneHasGlass = false
    /// Continue shows under the text (rule 1, no dead end).
    var continueShown = false
    /// Every step's glyphs, action and step label: the try pill of each is measured, so the page never moves between steps.
    var fitActions: [(glyphs: [[HintButton]], action: String, step: String?)] = []
    /// A lesson about iPhone Duo's poses: the page uses both halves of the display (``PoseLessonPlace``).
    var pose = false
    /// Whether the try pill shows (else the hint bar names the action).
    var onTryPill: (Bool) -> Void = { _ in }
    @ViewBuilder let content: () -> Content
    @State private var entrance = 0.0
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if pose { posePage } else { page }
    }

    /// One arrangement of the same views for every pose, so the small phone goes on with its movement as the device takes the next one.
    private var posePage: some View {
        let place = PoseLessonPlace(stage: stage, duo: duo) { textHeight($0, pill: $1) }
        return ZStack(alignment: .topLeading) {
            lit(LessonFit(layout: place.pill ? .today : .c))
                .frame(width: stage.px(place.lit.width), height: stage.px(place.lit.height))
                .offset(x: stage.px(place.lit.minX), y: stage.px(place.lit.minY))
            VStack(alignment: .leading, spacing: 0) {
                if place.centred { Spacer(minLength: 0) }
                words(pill: place.pill)
                Spacer(minLength: 0)
                TutorialProgress(index: position, count: count).tutorialStagger(entrance, 300, rise: 0)
            }
            .frame(width: stage.px(place.words.width), height: stage.px(place.words.height), alignment: .leading)
            .offset(x: stage.px(place.words.minX), y: stage.px(place.words.minY))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(TutorialEntrance(value: $entrance))
        .onChange(of: place.pill, initial: true) { _, pill in onTryPill(pill) }
    }

    @ViewBuilder private var page: some View {
        // The content area (L1–L2): no status bar above, the page's own hint bar below
        let area = stage.contentArea(.edge, .pageHintBar)
        let margin = stage.compact ? stage.compactMargin : 0
        let width = stage.width - 2 * margin - stage.safe.leading - stage.safe.trailing
        let fit = fit(width: width, height: area.height)
        // The compact chain in a column [stacked] wide (a standard stage's fallback keeps Compact.margin at its sides)
        let stacked = stage.compact ? width : width - 2 * stage.compactMargin
        let inset = stage.compact || fit.layout == .side ? 0 : Compact.margin
        Group {
            switch fit.layout {
            case .side:
                // A standard stage: the text column and the lit stage side by side, the progress at the area's bottom
                ZStack(alignment: .bottomLeading) {
                    HStack(spacing: stage.px(LessonSize.sideBetween)) {
                        words(pill: fit.pill).frame(width: stage.px(fit.textWidth), alignment: .leading)
                        lit(fit).frame(maxWidth: .infinity).frame(height: stage.px(min(LessonSize.litHeight, area.height - LessonSize.progressRoom)))
                    }
                    .padding(.leading, stage.px(LessonSize.sideStart))
                    .padding(.trailing, stage.px(LessonSize.sideEnd))
                    .padding(.bottom, stage.px(LessonSize.progressRoom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    TutorialProgress(index: position, count: count)
                        .tutorialStagger(entrance, 300, rise: 0)
                        .padding(.leading, stage.px(LessonSize.sideStart))
                }
            case .today, .c:
                VStack(alignment: .leading, spacing: stage.px(LessonSize.gap)) {
                    words(pill: fit.pill)
                    lit(fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                    TutorialProgress(index: position, count: count).tutorialStagger(entrance, 300, rise: 0)
                }
                .padding(.horizontal, stage.px(inset))
            case .a2:
                // Side by side (A2): the text and the progress left, the lit stage right
                HStack(spacing: stage.px(LessonSize.sideGap)) {
                    VStack(alignment: .leading, spacing: 0) {
                        words(pill: false)
                        Spacer(minLength: 0)
                        TutorialProgress(index: position, count: count).tutorialStagger(entrance, 300, rise: 0)
                    }
                    .frame(width: stage.px(stacked * fit.textFraction), alignment: .leading)
                    .frame(maxHeight: .infinity)
                    lit(fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, stage.px(inset))
            }
        }
        .padding(.leading, stage.px(margin + stage.safe.leading))
        .padding(.trailing, stage.px(margin + stage.safe.trailing))
        .padding(.top, stage.px(area.top))
        .padding(.bottom, stage.px(area.bottom))
        .modifier(TutorialEntrance(value: $entrance))
        .onChange(of: fit.pill, initial: true) { _, pill in onTryPill(pill) }
    }

    // MARK: Fit

    /// The text column's height at [width] (stage px), with the try pill ([pill]: the tallest of every step's) or without it, as drawn:
    /// kicker, title, text 16 apart on a compact stage (24 on a standard one), the try pill 18 under them, the Continue line.
    private func textHeight(_ width: Double, pill: Bool) -> Double {
        let compact = stage.compact
        let kickerFont = DelosFonts.figtreeFont(stage.tpx(22), weight: 600)
        let titleFont = DelosFonts.unboundedFont(stage.tpx(compact ? 50 : 68), weight: 700)
        let bodySize = compact ? 28.0 : 31.0
        let bodyFont = DelosFonts.figtreeFont(stage.tpx(bodySize))
        let gap = compact ? 16.0 : 24.0
        func h(_ text: String, _ font: CTFont, line: Double? = nil) -> Double {
            let raw = Double(DelosFonts.height(text, font, width: CGFloat(width * stage.scale))) / stage.scale
            guard let line else { return raw }
            // Lines of [line] em: the drawn text's line spacing on top of the font's own (≈ 1.2 em)
            let single = Double(DelosFonts.height("Hg", font, width: .greatestFiniteMagnitude)) / stage.scale
            let lines = max((raw / max(single, 1)).rounded(), 1)
            return lines * single + (lines - 1) * stage.tpx(bodySize) / stage.scale * max(line - 1.2, 0)
        }
        // A glyph token counts as the inline glyph's width: about two capitals
        let body = GlyphText.plain(text) { _ in "MM" }
        let actions = fitActions.isEmpty ? [(glyphs: glyphs, action: action, step: step)] : fitActions
        let pillHeight = pill ? gap + 18 + (actions.map { TutorialTryPill.height(stage, glyphs: $0.glyphs, action: $0.action, step: $0.step, width: width) }.max() ?? 0) : 0
        return h(kicker.uppercased(), kickerFont) + gap + h(title, titleFont) + gap + h(body, bodyFont, line: 1.45) + pillHeight
            + gap + TutorialText.continueGap + max(TutorialText.continueGlyph, TutorialText.continueSize * 1.2)
    }

    /// The page's layout (TutorialParts.kt · TutorialLessonPage's SubcomposeLayout): the standard chain, else the compact chain.
    private func fit(width: Double, height: Double) -> LessonFit {
        let stacked = stage.compact ? width : width - 2 * stage.compactMargin
        let kickerWidth = Double(DelosFonts.width(kicker.uppercased(), DelosFonts.figtreeFont(stage.tpx(22), weight: 600))) / stage.scale * 1.24
        let titleFont = DelosFonts.unboundedFont(stage.tpx(stage.compact ? 50 : 68), weight: 700)
        let longest = title.components(separatedBy: " ").max { $0.count < $1.count } ?? ""
        let wordWidth = Double(DelosFonts.width(longest, titleFont)) / stage.scale
        func compactChain() -> LessonFit {
            lessonFit(compact: true, width: stacked, height: height, text: textHeight(stacked, pill: true), textNoPill: textHeight(stacked, pill: false),
                      progress: TutorialProgress.height, sideText: { fraction in
                let column = stacked * fraction
                return kickerWidth > column || wordWidth > column ? nil : textHeight(column, pill: false)
            }, scene: scene ?? LessonSize.covers)
        }
        if stage.compact { return compactChain() }
        return standardLessonFit(width: width, height: height, textAt: { textHeight($0, pill: $1) }, scene: scene, compactChain: compactChain)
    }

    // MARK: Parts

    private func words(pill: Bool) -> some View {
        VStack(alignment: .leading, spacing: stage.px(stage.compact ? 16 : 24)) {
            TutorialKicker(text: kicker).duoTravel("kicker", wraps: true).tutorialStagger(entrance, 0)
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 50 : 68), .bold))
                .foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel("title", size: stage.compact ? 50 : 68, wraps: true)
                .tutorialStagger(entrance, 70)
            GlyphTextView(text: text, size: stage.compact ? 28 : 31, color: colors.text2, lineHeight: 1.45)
                .duoTravel("text", size: stage.compact ? 28 : 31, wraps: true)
                .tutorialStagger(entrance, 140)
            if pill {
                TutorialTryPill(glyphs: glyphs, action: action, step: step, success: success)
                    .duoTravel("try", wraps: true)
                    .padding(.top, stage.px(18))
                    .tutorialStagger(entrance, 220)
            }
            // Its room is kept from the start, so the page never moves when Continue appears (L1: the text stays in the content area)
            TutorialContinueLine(shown: continueShown && !success).duoTravel("continue")
        }
    }

    /// The lit stage; its element takes [fit]'s scale itself (``EnvironmentValues/lessonFit``); without the try pill the success shows on the stage.
    private func lit(_ fit: LessonFit) -> some View {
        let p = Motion.easeSpring(min(max((entrance * 1100 - 120) / 760, 0), 1))
        return TutorialStageCard(success: success, clipsContent: !sceneHasGlass) {
            ZStack(alignment: .bottom) {
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
                if !fit.pill && success {
                    TutorialChip(icon: Symbols.checkCircle, text: L("tutorial_success"), tint: tutorialGreen)
                        .padding(.bottom, stage.px(20))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.out(300), value: success)
            .environment(\.lessonFit, fit)
        }
            .opacity(min(max(p, 0), 1))
            .scaleEffect(0.9 + 0.1 * p)
    }
}

/// The lesson text's sizes, also measured by the fit: the Continue line under it (TutorialParts.kt `TutorialText`).
enum TutorialText {
    static let continueGap = 14.0
    static let continueGlyph = 26.0
    static let continueSize = 22.0
}

/// "A Continue" under the text once a step offers it (rule 1, no dead end; TutorialParts.kt `TutorialContinueLine`); the hint bar names
/// it too. Its room is always there.
private struct TutorialContinueLine: View {
    let shown: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let kind = ControllerGlyphs.shared.kind
        HStack(spacing: stage.px(14)) {
            GlyphButton(button: kind == .touch ? .tap : kind == .pointer ? .click : .pad(.south), size: TutorialText.continueGlyph)
            Text(L("tutorial_continue"))
                .font(DelosFonts.figtree(stage.tpx(TutorialText.continueSize), .medium))
                .foregroundStyle(colors.text3.color)
        }
        .padding(.top, stage.px(TutorialText.continueGap))
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: Motion.fade / 1000), value: shown)
        .accessibilityHidden(!shown)
    }
}

/// The lit stage a lesson's element stands on (`TutorialStageCard`): dark glass with a hairline and a slow breathing pool of
/// the main color under the element, green for a moment once the lesson is done.
private struct TutorialStageCard<Content: View>: View {
    let success: Bool
    let clipsContent: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.duoScene) private var scene
    @Environment(\.duoPlace) private var place

    /// Its surface among what travels between iPhone Duo's layouts; what stands on it steps back with it.
    static var element: String { "stage" }

    var body: some View {
        ZStack {
            DuoSurface { surface }.duoTravel(Self.element)
            if clipsContent {
                GeometryReader { proxy in
                    content().frame(width: proxy.size.width, height: proxy.size.height).clipShape(edge(proxy))
                }
            } else {
                // The Game info card sits over the covers; their row already clips itself.
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.4), value: success)
    }

    /// Its content ends where the surface does, also on the way.
    private func edge(_ proxy: GeometryProxy) -> StageEdge {
        let rest = proxy.frame(in: .named(DuoRoom.space)), now = place.flatMap { scene?.drawn(Self.element, rest: rest, place: $0).rect } ?? rest
        return StageEdge(rect: now.offsetBy(dx: -rest.minX, dy: -rest.minY), corner: stage.px(44))
    }

    private struct StageEdge: Shape {
        let rect: CGRect
        let corner: CGFloat
        nonisolated func path(in _: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: corner, style: .continuous) }
    }

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(44), style: .continuous)
        return ZStack {
            // Liquid Glass under an ancestor clip cannot sample its backdrop.
            GlassShape(shape, tint: colors.surface.opacity(0.55), role: .panel)
            let breathes = LightLook.loops(reduced: reduced)
            TimelineView(.animation(minimumInterval: AmbientSchedule.interval, paused: !breathes)) { timeline in
                let period = StreamDockLayout.breathe * 2 / 1000
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period * 2) / period
                let breathe = breathes ? (1 - cos(min(phase, 2 - phase) * .pi)) / 2 : 0.5
                Canvas { context, size in
                    let pool = success ? tutorialGreen : colors.accent
                    let radius = min(size.width, size.height) * (0.62 + 0.06 * breathe)
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                        Gradient(colors: [pool.opacity(0.14 + 0.08 * breathe).color, .clear]),
                        center: CGPoint(x: size.width / 2, y: size.height * 0.55), startRadius: 0, endRadius: radius))
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                        Gradient(colors: [colors.accent2.opacity(0.07).color, .clear]),
                        center: CGPoint(x: size.width * 0.85, y: size.height * 0.1), startRadius: 0,
                        endRadius: min(size.width, size.height) * 0.55))
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
    }
}

/// What to try now (`TutorialParts.kt · TutorialTryPill`): the controls to press, pulsing ("/" between alternatives, "+" inside a
/// chord), the action and, in a lesson of two steps, which one ([step]). The glyphs and the label on one line where they fit; else the
/// glyphs over the label, which takes at most two balanced lines (never a lone last word, ``TryPill/balancedWidth(_:max:lines:)``).
/// When the step is done it turns into a green "Nice!" with a check, and a ring of sparks bursts from it.
struct TutorialTryPill: View {
    let glyphs: [[HintButton]]
    let action: String
    var step: String?
    let success: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    /// The label's font, the glyphs' size and the signs' width (stage px), also measured by the page's fit.
    static func labelFont(_ stage: Stage) -> CTFont { DelosFonts.figtreeFont(stage.tpx(30), weight: 600) }
    static func stepFont(_ stage: Stage) -> CTFont { DelosFonts.figtreeFont(stage.tpx(20), weight: 600) }
    static let glyph = 48.0

    /// The glyph row's width: 48 px a glyph, a sign between them, 16 apart.
    static func glyphsWidth(_ glyphs: [[HintButton]], _ stage: Stage) -> Double {
        let count = glyphs.reduce(0) { $0 + $1.count }
        let signs = glyphs.reduce(0) { $0 + max($1.count - 1, 0) } + max(glyphs.count - 1, 0)
        let sign = Double(DelosFonts.width("/", DelosFonts.figtreeFont(stage.tpx(30)))) / stage.scale
        return Double(count) * glyph + Double(signs) * sign + Double(max(count + signs - 1, 0)) * 16
    }

    /// The pill's height in a text column [width] wide (stage px): its 16 px paddings round one line, or round the glyphs over the label.
    static func height(_ stage: Stage, glyphs: [[HintButton]], action: String, step: String?, width: Double) -> Double {
        let inner = min(TryPill.maxWidth, width) - 52
        let font = labelFont(stage)
        let oneLine = Double(DelosFonts.width(action, font)) / stage.scale
        let stepWidth = step.map { Double(DelosFonts.width($0, stepFont(stage))) / stage.scale + 16 } ?? 0
        let row = glyphsWidth(glyphs, stage)
        let line = Double(DelosFonts.height("Hg", font, width: .greatestFiniteMagnitude)) / stage.scale
        if row + 16 + oneLine + stepWidth <= inner { return 32 + max(glyph, line) }
        let label = Double(DelosFonts.height(action, font, width: CGFloat((inner - stepWidth) * stage.scale))) / stage.scale
        return 32 + glyph + 8 + min(label, 2 * line)
    }

    var body: some View {
        let tint = success ? tutorialGreen : colors.accent
        let shape = Capsule()
        let label = success ? L("tutorial_success") : action
        let font = Self.labelFont(stage)
        let inner = TryPill.maxWidth - 52
        let stepWidth = !success ? step.map { Double(DelosFonts.width($0, Self.stepFont(stage))) / stage.scale + 16 } ?? 0 : 0
        let oneLine = Double(DelosFonts.width(label, font)) / stage.scale
        let row = success ? 56 : Self.glyphsWidth(glyphs, stage)
        let inline = row + 16 + oneLine + stepWidth <= inner
        let textWidth = inline ? oneLine : TryPill.balancedWidth(label, max: inner - stepWidth) { w in
            let lineHeight = Double(DelosFonts.height("Hg", font, width: .greatestFiniteMagnitude))
            return Int((Double(DelosFonts.height(label, font, width: CGFloat(w * stage.scale))) / max(lineHeight, 1)).rounded())
        }
        let text = HStack(spacing: stage.px(16)) {
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(30), .semibold))
                .foregroundStyle((success ? tint : colors.text).color)
                .lineLimit(2)
                .frame(width: stage.px(textWidth + 1), alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !success, let step {
                Text(step).font(DelosFonts.figtree(stage.tpx(20), .semibold)).foregroundStyle(colors.text3.color).lineLimit(1).fixedSize()
            }
        }
        let layout = inline ? AnyLayout(HStackLayout(spacing: stage.px(16))) : AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(8)))
        layout {
            HStack(spacing: stage.px(16)) {
                if success {
                    SymbolView(symbol: Symbols.checkCircle, size: 56, color: tint, filled: true)
                } else {
                    ForEach(Array(glyphs.enumerated()), id: \.offset) { i, chord in
                        if i > 0 { sign("/") }
                        ForEach(Array(chord.enumerated()), id: \.offset) { j, glyph in
                            if j > 0 { sign("+") }
                            TutorialPulsingGlyph(glyph: glyph, offset: Double(i) * 300)
                        }
                    }
                }
            }
            text
        }
        .padding(.leading, stage.px(20))
        .padding(.trailing, stage.px(32))
        .padding(.vertical, stage.px(16))
        .background(GlassShape(shape, tint: tint.opacity(0.12), role: .badge))
        .overlay(shape.strokeBorder(tint.opacity(0.45).color, lineWidth: stage.px(1.5)))
        .fixedSize()
        .id(success)
        .transition(reduced ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
        .animation(reduced ? nil : Motion.spring(420), value: success)
        .overlay(alignment: .leading) { if success && !reduced { TutorialBurst() } }
    }

    private func sign(_ text: String) -> some View {
        Text(verbatim: text).font(DelosFonts.figtree(stage.tpx(30))).foregroundStyle(colors.text3.color)
    }
}

/// The try pill's sizes and its label's balanced break (TutorialParts.kt `TryPill`).
enum TryPill {
    static let maxWidth = 700.0

    /// The narrowest width up to [max] at which [label] still takes no more lines than at [max] ([lines] measures it), so two lines
    /// come out balanced and no word stands alone on the last one.
    static func balancedWidth(_ label: String, max: Double, lines: (Double) -> Int) -> Double {
        let target = lines(max)
        if target <= 1 { return max }
        var low = 1.0, high = max
        while high - low > 1 {
            let mid = ((low + high) / 2).rounded(.down)
            if lines(mid) <= target { high = mid } else { low = mid }
        }
        return high
    }
}

/// A button glyph that breathes, as if pressed again and again (`PulsingGlyph`): down in 120 ms, back in 260 ms, then rest.
private struct TutorialPulsingGlyph: View {
    let glyph: HintButton
    let offset: Double
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let breathes = LightLook.loops(reduced: reduced)
        TimelineView(.animation(minimumInterval: AmbientSchedule.interval, paused: !breathes)) { timeline in
            let ms = timeline.date.timeIntervalSinceReferenceDate * 1000 - offset
            let press = breathes ? ms.truncatingRemainder(dividingBy: 1400) / 1400 : 1
            let down = press < 0.1 ? press / 0.1 : press < 0.3 ? 1 - (press - 0.1) / 0.2 : 0
            GlyphButton(button: glyph, size: TutorialTryPill.glyph).scaleEffect(1 - 0.14 * down)
        }
    }
}

/// Sparks flying off in a ring, once (`Burst`).
private struct TutorialBurst: View {
    @State private var start = Date()
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TimelineView(.animation) { timeline in
            let p = Motion.easeOut(min(timeline.date.timeIntervalSince(start) / 0.9, 1))
            Canvas { context, size in
                guard p < 1 else { return }
                let c = CGPoint(x: stage.px(48), y: size.height / 2)
                let ring = stage.px(30 + 120 * p)
                context.stroke(Path(ellipseIn: CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2)),
                               with: .color(tutorialGreen.opacity((1 - p) * 0.7).color), lineWidth: stage.px(3 * (1 - p) + 0.5))
                for i in 0..<14 {
                    let a = Double(i) / 14 * 2 * .pi + 0.2
                    let r = stage.px(36 + 150 * p), dot = stage.px(5 * (1 - p) + 1)
                    let point = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    let color = i % 3 == 0 ? colors.accent : tutorialGreen
                    context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                                 with: .color(color.opacity(1 - p).color))
                }
            }
        }
        .frame(width: stage.px(400), height: stage.px(400))
        .offset(x: -stage.px(152))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The lessons as dots, the current one long (`TutorialProgress`).
struct TutorialProgress: View {
    /// The dots' height, stage px.
    static let height = 8.0

    let index: Int
    let count: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(10)) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: stage.px(4))
                    .fill((i == index ? colors.accent : i < index ? colors.accent.opacity(0.55) : colors.text.opacity(0.16)).color)
                    .frame(width: stage.px(i == index ? 56 : 14), height: stage.px(8))
            }
        }
        .duoTravel("progress")
        .accessibilityHidden(true)
    }
}

/// A big choice card of "How do you play?" (`TutorialChoiceCard`): a large icon, the title and one line; the usual focus.
/// [scale] shrinks the card, its corner, padding and icon to fit a short stage (``TutorialInputFit``); its text keeps its size.
struct TutorialChoiceCard: View {
    /// Its name among what travels between iPhone Duo's layouts: the surface, the icon, the badge and the texts go by themselves, together.
    let element: String
    let title: String
    let note: String
    let icon: String
    let badge: String?
    let focused: Bool
    var scale = 1.0
    /// A compact stage's stacked card: its size and the icon beside the text (``TutorialInputFit/stack(width:icon:cards:scale:)``).
    var stack: TutorialInputFit.StackCard? = nil
    /// The side-by-side icon's share of its full size where the card's text needs its room (``TutorialInputFit/Fit/icon``).
    var iconShare = 1.0
    /// The brief card: the title alone, no note (``TutorialInputFit/StackText/brief``).
    var brief = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The card's title and line as Core Text fonts, for the page's fit (Android `choiceTitleStyle` / `choiceNoteStyle`).
    static func titleFont(_ stage: Stage) -> CTFont { DelosFonts.unboundedFont(stage.tpx(titleSize(stage)), weight: 700) }
    /// One calm line, a step under the page heading (owner, 2026-12-15; `choiceTitleStyle`).
    static func titleSize(_ stage: Stage) -> Double { stage.compact ? TutorialInputFit.compactTitle : TutorialInputFit.title }
    static func noteFont(_ stage: Stage) -> CTFont { DelosFonts.figtreeFont(stage.tpx(27)) }
    static func badgeFont(_ stage: Stage) -> CTFont { DelosFonts.figtreeFont(stage.tpx(20), weight: 600) }

    /// The "Connected" badge's size in stage pixels, for the stacked cards' layout (Android `TutorialChoiceBadge`, measured):
    /// 16 px each side, the 10 px dot, 8 px, the text; 8 px over and under the text.
    static func badgeSize(_ text: String, _ stage: Stage) -> (width: Double, height: Double) {
        let font = badgeFont(stage)
        let line = Double(DelosFonts.height(text, font, width: .greatestFiniteMagnitude)) / stage.scale
        return (2 * 16 + 10 + 8 + Double(DelosFonts.width(text, font)) / stage.scale, 2 * 8 + max(10, line))
    }

    var body: some View {
        let padding = stage.px(TutorialInputFit.cardPadding * scale)
        let shape = RoundedRectangle(cornerRadius: stage.px(TutorialInputFit.cardCorner * scale), style: .continuous)
        ZStack(alignment: .topLeading) {
            DuoSurface {
                ZStack {
                    // Never clipped: Liquid Glass under a clip renders as a flat grey plate, the backdrop unseen
                    GlassShape(shape, tint: colors.surface, role: .panel)
                    if focused {
                        RadialGradient(colors: [colors.accent.opacity(0.16).color, .clear], center: UnitPoint(x: 0.25, y: 0.3),
                                       startRadius: 0, endRadius: stage.px(stage.compact ? 540 : 400 * scale))
                            .clipShape(shape)
                    }
                }
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                .overlay { FocusBorder(corner: stage.px(TutorialInputFit.cardCorner * scale + 8), band: 4, shown: focused).padding(-stage.px(8)) }
            }
            .duoTravel(element)
            if let stack {
                SymbolView(symbol: icon, size: TutorialInputFit.stackIcon * scale, color: focused ? colors.accentText : colors.text2, filled: focused)
                    .frame(width: stage.px(stack.icon.right - stack.icon.left), height: stage.px(stack.icon.bottom - stack.icon.top))
                    .duoTravel("\(element)-icon", size: TutorialInputFit.stackIcon * scale, pair: element, anchor: .center)
                    .offset(x: stage.px(stack.icon.left), y: stage.px(stack.icon.top))
            } else {
                SymbolView(symbol: icon, size: TutorialInputFit.cardIcon * scale * iconShare, color: focused ? colors.accentText : colors.text2, filled: focused)
                    .duoTravel("\(element)-icon", size: TutorialInputFit.cardIcon * scale * iconShare, pair: element, anchor: .center)
                    .padding(padding)
            }
            if let badge {
                let chip = HStack(spacing: stage.px(8)) {
                    Circle().fill(tutorialGreen.color).frame(width: stage.px(10), height: stage.px(10))
                    Text(badge).font(DelosFonts.figtree(stage.tpx(20), .semibold)).foregroundStyle((colors.dark ? tutorialGreen : tutorialDeepGreen).color)
                }
                .padding(.horizontal, stage.px(16))
                .padding(.vertical, stage.px(8))
                .background(Capsule().fill(tutorialGreen.opacity(0.14).color))
                .fixedSize()
                .duoTravel("\(element)-badge", pair: element)
                if let at = stack?.badge {
                    // Where the stacked card's layout put it: on the title's line, or in the top right corner
                    chip.offset(x: stage.px(at.left), y: stage.px(at.top))
                } else {
                    chip.padding(stage.px(TutorialInputFit.badgeInset * scale)).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            if let stack {
                texts
                .frame(width: stage.px(stack.text.right - stack.text.left), alignment: .leading)
                .offset(x: stage.px(stack.text.left), y: stage.px(stack.text.top))
            } else {
                texts
                    .padding(padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(width: stage.px(stack?.width ?? TutorialInputFit.cardWidth * scale),
               height: stage.px(stack?.height ?? TutorialInputFit.cardHeight * scale))
        // Where the page draws this card's focus glow (``TutorialCardGlows``), inside the lift so the glow grows with it
        .anchorPreference(key: TutorialCardGlows.Key.self, value: .bounds) {
            [TutorialCardGlows.Card(element: element, bounds: $0, corner: TutorialInputFit.cardCorner * scale, focused: focused)]
        }
        .scaleEffect(focused ? 1.05 : 1)
        .animation(Motion.spring(Motion.focus), value: focused)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: stage.px(TutorialInputFit.textGap)) {
            Text(title).font(DelosFonts.unbounded(stage.tpx(Self.titleSize(stage)), .bold)).foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel("\(element)-title", size: Self.titleSize(stage), wraps: true, pair: element)
            if !brief {
                Text(note)
                    .font(DelosFonts.figtree(stage.tpx(27)))
                    .foregroundStyle(colors.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .duoTravel("\(element)-note", wraps: true, pair: element)
            }
        }
    }
}

/// The focus glow of "How do you play?"'s cards (`focusEffects` of `TutorialChoiceCard`), drawn by the page over all its cards and
/// cut away from every card. Liquid Glass lenses what lies under it: a glow under the focused card's own glass filled it with the
/// accent, and one under a neighbour's glass (the glow fading out of the card the focus leaves, or reaching into the next one)
/// showed as red and green rings in that card while the focus moved (owner, Mac, 2026-12-15). Over the glass and outside every card,
/// the glass never sees it, and the cards stay dark as on Android: the ring, a faint pool and the icon.
struct TutorialCardGlows: View {
    struct Card: Equatable {
        let element: String
        let bounds: Anchor<CGRect>
        let corner: Double
        let focused: Bool
    }

    struct Key: PreferenceKey {
        static let defaultValue: [Card] = []
        static func reduce(value: inout [Card], nextValue: () -> [Card]) { value.append(contentsOf: nextValue()) }
    }

    let cards: [Card]
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duoScene) private var scene
    @Environment(\.duoPlace) private var place

    var body: some View {
        if !LightLook.on { glows }
    }

    private var glows: some View {
        GeometryReader { proxy in
            // On iPhone Duo's way to another layout the glow and the cut around the cards go with the cards
            let origin = proxy.frame(in: .named(DuoRoom.space)).origin
            let drawn = cards.map { card in
                let rest = proxy[card.bounds].offsetBy(dx: origin.x, dy: origin.y)
                return place.flatMap { scene?.drawn(card.element, rest: rest, place: $0) } ?? (rect: rest, opacity: 1)
            }
            let frames = zip(cards, drawn).map { (rect: $1.rect.offsetBy(dx: -origin.x, dy: -origin.y), corner: stage.px($0.corner)) }
            ForEach(Array(cards.enumerated()), id: \.offset) { i, card in
                RoundedRectangle(cornerRadius: frames[i].corner, style: .continuous)
                    .fill(colors.glow.color)
                    .frame(width: frames[i].rect.width, height: frames[i].rect.height)
                    .blur(radius: stage.px(30))
                    .position(x: frames[i].rect.midX, y: frames[i].rect.midY)
                    .opacity(card.focused ? 1 : 0)
                    .animation(Motion.spring(Motion.focus), value: card.focused)
                    .opacity(drawn[i].opacity)
            }
            // A card that steps back for another one on the way cuts nothing out of that one's glow
            .clipShape(OutsideShape(cards: frames.indices.filter { drawn[$0].opacity > 0.05 }.map { frames[$0] }, reach: stage.px(120)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Everything [reach] round the cards but the cards themselves: what lies outside every card, also where two of them meet.
private struct OutsideShape: Shape {
    let cards: [(rect: CGRect, corner: CGFloat)]
    let reach: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -reach, dy: -reach))
        for card in cards { path = path.subtracting(Path(roundedRect: card.rect, cornerRadius: card.corner, style: .continuous)) }
        return path
    }
}

/// The gestures the ghost finger can show, each a loop of [cycleMs], and the still symbol reduced motion shows instead
/// (TutorialParts.kt `GhostPath`).
enum GhostPath: Sendable, Hashable {
    case swipeLeft, doubleTap, pullUp, hold, swipeUpBottom

    var cycleMs: Int {
        switch self {
        case .swipeLeft, .doubleTap, .pullUp: 2200
        case .hold: 2600
        case .swipeUpBottom: 2400
        }
    }

    var still: String {
        switch self {
        case .swipeLeft: Symbols.arrowBack
        case .doubleTap, .hold: Symbols.touchApp
        case .pullUp, .swipeUpBottom: Symbols.swipeUp
        }
    }

    /// Where the finger is at [t] (0 to 1 of the cycle) in stage pixels from the stage's middle, how visible, how far it presses and
    /// how full its hold ring is (`GhostPath.at`).
    func at(_ t: Double) -> GhostState {
        func ease(_ x: Double) -> Double { Motion.easeOut(min(max(x, 0), 1)) }
        func fade(_ from: Double, _ to: Double) -> Double {
            if t < from { return 0 }
            if t < from + 0.08 { return (t - from) / 0.08 }
            if t < to - 0.08 { return 1 }
            if t < to { return (to - t) / 0.08 }
            return 0
        }
        func down(_ from: Double, _ to: Double) -> Double { t >= from && t <= to ? 1 : 0 }
        switch self {
        case .swipeLeft: return GhostState(x: 220 - 440 * ease((t - 0.15) / 0.5), y: 40, alpha: fade(0.05, 0.8), press: down(0.12, 0.7))
        case .doubleTap: return GhostState(x: 0, y: 40, alpha: fade(0.05, 0.8), press: max(down(0.25, 0.32), down(0.45, 0.52)))
        case .pullUp: return GhostState(x: 0, y: 120 - 240 * ease((t - 0.2) / 0.45), alpha: fade(0.05, 0.8), press: down(0.15, 0.68))
        case .hold:
            return GhostState(x: 0, y: 40, alpha: fade(0.05, 0.85), press: down(0.15, 0.75), hold: t > 0.75 ? 0 : min(max((t - 0.15) / 0.45, 0), 1))
        case .swipeUpBottom: return GhostState(x: 0, y: 300 - 260 * ease((t - 0.2) / 0.45), alpha: fade(0.05, 0.8), press: down(0.15, 0.68))
        }
    }
}

struct GhostState: Equatable {
    let x: Double, y: Double, alpha: Double
    var press = 0.0
    var hold = 0.0
}

/// A finger showing the gesture before the player tries it (`GhostFinger`): a soft disc moving along [path] from the stage's
/// middle, with a ring that fills while it holds. Loops until the step is done; with reduced motion the gesture as a still symbol
/// (the gesture is never only described).
struct TutorialGhostFinger: View {
    let path: GhostPath
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if reduced {
            ZStack {
                Circle().fill(Color.white.opacity(0.3))
                SymbolView(symbol: path.still, size: 40, color: RGBA(red: 1, green: 1, blue: 1), filled: true)
            }
            .frame(width: stage.px(64), height: stage.px(64))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            TimelineView(.animation(minimumInterval: AmbientSchedule.interval)) { timeline in
                let cycle = Double(path.cycleMs) / 1000
                let state = path.at(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle)
                Canvas { context, size in
                    guard state.alpha > 0 else { return }
                    let c = CGPoint(x: size.width / 2 + stage.px(state.x), y: size.height / 2 + stage.px(state.y))
                    let r = stage.px(34 * (1 - 0.15 * state.press))
                    func circle(_ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)) }
                    context.fill(circle(r * 2.4), with: .radialGradient(
                        Gradient(colors: [.white.opacity(0.30 * state.alpha), .clear]), center: c, startRadius: 0, endRadius: r * 2.4))
                    context.fill(circle(r), with: .color(.white.opacity(0.38 * state.alpha)))
                    context.stroke(circle(r), with: .color(.white.opacity(0.8 * state.alpha)), lineWidth: stage.px(2.5))
                    if state.hold > 0 {
                        var arc = Path()
                        arc.addArc(center: c, radius: r * 1.5, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * state.hold), clockwise: false)
                        context.stroke(arc, with: .color(colors.accent.opacity(state.alpha).color), lineWidth: stage.px(5))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A stand-in for a streamed game (`TutorialGameScreen`): a dusk landscape in a rounded frame.
struct TutorialGameScreen<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(28), style: .continuous)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let w = size.width, h = size.height
                let rect = Path(CGRect(origin: .zero, size: size))
                context.fill(rect, with: .linearGradient(Gradient(colors: [
                    Color(red: 0x2B / 255, green: 0x24 / 255, blue: 0x59 / 255), Color(red: 0x6E / 255, green: 0x3C / 255, blue: 0x78 / 255),
                    Color(red: 0xE0 / 255, green: 0x8A / 255, blue: 0x5B / 255), Color(red: 0x2C / 255, green: 0x23 / 255, blue: 0x40 / 255),
                ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                let sun = CGPoint(x: w * 0.62, y: h * 0.58)
                context.fill(Path(ellipseIn: CGRect(x: sun.x - h * 0.3, y: sun.y - h * 0.3, width: h * 0.6, height: h * 0.6)),
                             with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0xD5 / 255, blue: 0x8A / 255),
                                                                     Color(red: 1, green: 0xD5 / 255, blue: 0x8A / 255).opacity(0)]),
                                                   center: sun, startRadius: 0, endRadius: h * 0.3))
                var hills = Path()
                hills.move(to: CGPoint(x: 0, y: h * 0.72))
                hills.addCurve(to: CGPoint(x: w * 0.7, y: h * 0.66), control1: CGPoint(x: w * 0.25, y: h * 0.6), control2: CGPoint(x: w * 0.45, y: h * 0.78))
                hills.addCurve(to: CGPoint(x: w, y: h * 0.66), control1: CGPoint(x: w * 0.85, y: h * 0.6), control2: CGPoint(x: w * 0.95, y: h * 0.68))
                hills.addLine(to: CGPoint(x: w, y: h))
                hills.addLine(to: CGPoint(x: 0, y: h))
                hills.closeSubpath()
                context.fill(hills, with: .color(Color(red: 0x3A / 255, green: 0x2A / 255, blue: 0x55 / 255)))
                var front = Path()
                front.move(to: CGPoint(x: 0, y: h * 0.84))
                front.addCurve(to: CGPoint(x: w, y: h * 0.8), control1: CGPoint(x: w * 0.3, y: h * 0.76), control2: CGPoint(x: w * 0.6, y: h * 0.9))
                front.addLine(to: CGPoint(x: w, y: h))
                front.addLine(to: CGPoint(x: 0, y: h))
                front.closeSubpath()
                context.fill(front, with: .color(Color(red: 0x24 / 255, green: 0x1B / 255, blue: 0x3A / 255)))
            }
            .accessibilityHidden(true)
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(20)))
                .foregroundStyle(.white.opacity(0.6))
                .padding(stage.px(22))
            content()
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        .padding(.horizontal, stage.px(24))
    }
}

/// A small glass label over a scene (`Chip`): what just happened.
struct TutorialChip: View {
    let icon: String
    let text: String
    let tint: RGBA
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(12)) {
            SymbolView(symbol: icon, size: 32, color: tint, filled: true)
            Text(text).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(colors.text.color)
        }
        .padding(.horizontal, stage.px(26))
        .padding(.vertical, stage.px(14))
        .background(GlassShape(Capsule(), tint: colors.surface2, role: .badge))
        .overlay(Capsule().strokeBorder(tint.opacity(0.5).color, lineWidth: stage.px(1)))
        .duoTravel("chip-\(icon)", pair: "stage")
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// The end's one button (`TutorialStartButton`): the game overview's primary capsule with its focus ring.
struct TutorialStartButton: View {
    let label: String
    let icon: String
    let focused: Bool
    /// Room round the capsule for the ring, its glow, the halo (they reach ~40 px out); 0: the caller's content area counts the
    /// ring's reach (Android `TutorialStartButton(room)`).
    var room = EndSize.buttonRoom
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private func border(_ part: FocusBorder.Part) -> FocusBorder {
        FocusBorder(band: OverviewSpacing.ring, shown: focused, scale: OverviewSpacing.buttonScale, part: part)
    }

    var body: some View {
        HStack(spacing: stage.px(14)) {
            SymbolView(symbol: icon, size: 32, color: colors.onAccent, filled: focused)
            Text(label).font(DelosFonts.figtree(stage.tpx(26), .bold)).foregroundStyle(colors.onAccent.color).lineLimit(1)
        }
        .padding(.horizontal, stage.px(54))
        .frame(height: stage.px(86))
        .background(Capsule().fill(colors.accent.color))
        // The overview's ring round a button: a 4 px band 3 px out, the gap in the background's colour, with its soft glow
        .overlay {
            ZStack {
                Capsule().strokeBorder(colors.bg.color, lineWidth: stage.px(OverviewSpacing.buttonGap)).padding(stage.px(OverviewSpacing.ring)).opacity(focused ? 1 : 0)
                border(.under)
            }
            .padding(-stage.px(OverviewSpacing.buttonRingOut))
        }
        .softShadow(color: focused ? colors.glow.color : .clear, radius: stage.px(30))
        .overlay { border(.metal).padding(-stage.px(OverviewSpacing.buttonRingOut)) }
        .scaleEffect(focused ? 1.06 : 1)
        .animation(Motion.spring(Motion.focus), value: focused)
        .padding(stage.px(room))
    }
}

/// The end page's texts (TutorialScreen.kt `EndKind`): the benchmark next, a replay's "That's everything", a returning player's with
/// devices, or pairing.
enum TutorialEndKind: Sendable, Hashable {
    case benchmark, done, pair

    /// The kind for [run] (TutorialScreen.kt `endKind`): the device benchmark next; a replay, or a returning player with a device
    /// paired: done; else pairing.
    static func of(_ run: TutorialRun, benchmarkNext: Bool, paired: Bool) -> TutorialEndKind {
        if benchmarkNext { return .benchmark }
        if run == .replay || (run == .returning && paired) { return .done }
        return .pair
    }
}

/// The end (`EndPage`): a ring drawn round a check, sparks, and by [kind]: "Let's test your device" and Start the benchmark (owner
/// 2026-12-14), "That's everything" and Done (a replay, or a returning player with a device paired), or "Pair your first device" and
/// Let's start.
struct TutorialEndPage: View {
    let kind: TutorialEndKind
    let focus: FocusModel
    let onDone: @MainActor () -> Void
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let doneID = "tutorial-done"

    private var buttonLabel: String {
        switch kind {
        case .done: L("shell_hint_done")
        case .benchmark: L("tutorial_start_benchmark")
        case .pair: L("tutorial_start")
        }
    }

    private var buttonIcon: String {
        switch kind {
        case .done: Symbols.check
        case .benchmark: Symbols.speed
        case .pair: Symbols.playArrow
        }
    }

    private var kicker: String {
        switch kind {
        case .done: L("tutorial_end_replay_kicker")
        case .benchmark: L("tutorial_end_benchmark_kicker")
        case .pair: L("tutorial_end_kicker")
        }
    }
    private var title: String {
        switch kind {
        case .done: L("tutorial_end_replay")
        case .benchmark: L("tutorial_end_benchmark")
        case .pair: L("tutorial_end")
        }
    }
    private var note: String {
        switch kind {
        case .done: L("tutorial_end_replay_note")
        case .benchmark: L("tutorial_end_benchmark_note")
        case .pair: L("tutorial_end_note")
        }
    }

    var body: some View {
        // The content area under and over the edges (Android EndPage, audit P1 #22); on a compact stage the Start button's ring
        // counted in place of its 44 px room; the note no wider than the area
        let room = stage.compact ? 0 : EndSize.buttonRoom
        let area = stage.contentArea(.edge, .pageHintBar, reach: stage.compact ? EndSize.buttonReach : 0)
        let side = stage.compact ? stage.compactMargin : 0
        let width = stage.width - 2 * side - stage.safe.leading - stage.safe.trailing
        let noteWidth = min(EndSize.noteMax, width)
        func height(_ text: String, _ font: CTFont, _ w: Double) -> Double {
            Double(DelosFonts.height(text, font, width: CGFloat(w * stage.scale))) / stage.scale
        }
        let fit = endPageFit(height: area.height, compactScale: stage.compactScale,
                             kicker: height(kicker.uppercased(), DelosFonts.figtreeFont(stage.tpx(22), weight: 600), width),
                             title: height(title, DelosFonts.unboundedFont(stage.tpx(stage.compact ? 60 : 84), weight: 700), width),
                             note: height(note, DelosFonts.figtreeFont(stage.tpx(30)), noteWidth), buttonRoom: room)
        let f = fit.gapScale
        let small = fit.layout == .c
        return VStack(spacing: 0) {
            if small {
                // C: the check in the kicker's row
                HStack(spacing: stage.px(EndSize.smallRowGap)) {
                    check(EndSize.checkSmall)
                    TutorialKicker(text: kicker, color: tutorialGreen).duoTravel("kicker", wraps: true, anchor: .top).tutorialStagger(entrance, 400)
                }
            } else {
                check(fit.check)
                TutorialKicker(text: kicker, color: tutorialGreen)
                    .duoTravel("kicker", wraps: true, anchor: .top)
                    .padding(.top, stage.px(EndSize.kickerGap * f))
                    .tutorialStagger(entrance, 400)
            }
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 60 : 84), .bold))
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center)
                .duoTravel("title", size: stage.compact ? 60 : 84, wraps: true, anchor: .top)
                .padding(.top, stage.px(EndSize.titleGap * f))
                .tutorialStagger(entrance, 480, rise: 40)
            Text(note)
                .font(DelosFonts.figtree(stage.tpx(30)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .duoTravel("note", wraps: true, anchor: .top)
                .frame(maxWidth: stage.px(noteWidth))
                .padding(.top, stage.px(EndSize.noteGap * f))
                .tutorialStagger(entrance, 560)
            FocusItem(id: Self.doneID, model: focus, action: onDone) { focused in
                TutorialStartButton(label: buttonLabel, icon: buttonIcon, focused: focused, room: room).duoTravel("done", anchor: .center)
            }
            .padding(.top, stage.px(small ? EndSize.buttonGapSmall : max(EndSize.buttonGapMin, EndSize.buttonGap * f)))
            .tutorialStagger(entrance, 680, rise: 30)
        }
        .padding(.leading, stage.px(side + stage.safe.leading))
        .padding(.trailing, stage.px(side + stage.safe.trailing))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, stage.px(area.top))
        .padding(.bottom, stage.px(area.bottom))
        .modifier(TutorialEntrance(value: $entrance))
        .onAppear { focus.focus(Self.doneID) }
    }

    /// The success check [diameter] px across; its glow reaches past its box (a frame twice its size inside it).
    private func check(_ diameter: Double) -> some View {
        SuccessCheck(entrance: entrance)
            .frame(width: stage.px(2 * diameter), height: stage.px(2 * diameter))
            .frame(width: stage.px(diameter), height: stage.px(diameter))
            .duoTravel("check", size: diameter, anchor: .center)
    }
}

/// The success mark of the tutorial's end and of a saved SteamGridDB key (`SuccessCheck`, TutorialParts.kt:441-475): a green
/// ring drawing itself round a check, and a burst of accent and green dots, all driven by the page's entrance (0 to 1). Its
/// glow reaches past its 200 px box: give it a 400 px frame inside a 200 px one.
struct SuccessCheck: View, Animatable {
    var entrance: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    nonisolated var animatableData: Double {
        get { entrance }
        set { entrance = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let p = Motion.easeOut(min(max(entrance / 0.7, 0), 1))
            let w = stage.px(8), m = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(Path(ellipseIn: CGRect(x: center.x - m * 0.9, y: center.y - m * 0.9, width: m * 1.8, height: m * 1.8)),
                         with: .radialGradient(Gradient(colors: [tutorialGreen.opacity(0.3 * p).color, .clear]), center: center,
                                               startRadius: 0, endRadius: m * 0.9))
            var ring = Path()
            ring.addArc(center: center, radius: m / 2 - w, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * p), clockwise: false)
            context.stroke(ring, with: .color(tutorialGreen.color), style: StrokeStyle(lineWidth: w, lineCap: .round))
            let c = Motion.easeOut(min(max((entrance - 0.45) / 0.35, 0), 1))
            if c > 0 {
                // In the ring's 200 px box, which sits in the middle of the canvas
                func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: center.x + m * (x - 0.5), y: center.y + m * (y - 0.5)) }
                let a = at(0.3, 0.52), b = at(0.45, 0.66), d = at(0.72, 0.36)
                let first = min(c * 2, 1)
                var check = Path()
                check.move(to: a)
                check.addLine(to: CGPoint(x: a.x + (b.x - a.x) * first, y: a.y + (b.y - a.y) * first))
                if c > 0.5 {
                    let second = (c - 0.5) * 2
                    check.addLine(to: CGPoint(x: b.x + (d.x - b.x) * second, y: b.y + (d.y - b.y) * second))
                }
                context.stroke(check, with: .color(tutorialGreen.color), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            }
            let q = min(max((entrance - 0.5) / 0.5, 0), 1)
            if q > 0 && q < 1 {
                for i in 0..<18 {
                    let angle = Double(i) / 18 * 2 * .pi, r = m * (0.55 + 0.6 * q), dot = w * (1 - q) + 2
                    let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                                 with: .color((i % 2 == 0 ? colors.accent : tutorialGreen).opacity(1 - q).color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// The compact lesson page's layout for the scene on its lit stage (Android `LocalLessonFit`).
    @Entry var lessonFit = LessonFit.today
}
