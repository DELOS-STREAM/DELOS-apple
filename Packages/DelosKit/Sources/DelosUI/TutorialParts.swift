import CoreText
import DelosInput
import SwiftUI

/// The success green of the tutorial ("Nice!"), the stream menu's good values (`TutorialGreen`, `TutorialParts.kt:85`).
let tutorialGreen = RGBA(red: 0x6E / 255, green: 0xE7 / 255, blue: 0xA0 / 255)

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
            .foregroundStyle((color ?? colors.accent).color)
    }
}

/// A lesson's glyph: the controller's button, or the finger's tap (`Glyph` of the lessons).
struct TutorialGlyph: View {
    let glyph: Tutorial.Glyph
    var size = 48.0

    var body: some View {
        if let role = glyph.role { GlyphButton(button: .pad(role), size: size) } else { GlyphButton(button: .tap, size: size) }
    }
}

/// One lesson (`TutorialLessonPage`): what it teaches at the left (kicker, title, two sentences, the try pill), the real
/// element on its lit stage at the right. A compact stage stacks them; [progress] is the dots of the chapter's lessons.
struct TutorialLessonPage<Content: View>: View {
    let kicker: String
    let title: String
    let text: String
    let action: String
    let glyphs: [Tutorial.Glyph]
    let success: Bool
    let position: Int
    let count: Int
    /// What the lesson's element needs on the lit stage (``LessonSize/need(_:)``); nil: today's page on every stage.
    var scene: SceneNeed?
    @ViewBuilder let content: () -> Content
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// A lesson page on a taller stage: the room its progress takes under the text and the lit stage (the progress and the gap above
    /// it; TutorialParts.kt `LESSON_PROGRESS_ROOM`).
    static var lessonProgressRoom: Double { 54 }

    var body: some View {
        // The content area (L1–L2): no status bar above, the page's own hint bar below (TutorialParts.kt · TutorialLessonPage)
        let area = stage.contentArea(.edge, .pageHintBar)
        Group {
            if stage.compact {
                // Where the element would not get its room, the try pill goes and the element scales (C), else the text stands left
                // of the stage (A2) (Android TutorialLessonPage, lessonFit; audit P1 #18)
                let side = Compact.margin + max(stage.safe.leading, stage.safe.trailing)
                let width = stage.width - 2 * side
                let fit = compactFit(width: width, height: area.height)
                Group {
                    switch fit.layout {
                    case .today, .c:
                        VStack(alignment: .leading, spacing: stage.px(LessonSize.gap)) {
                            words(pill: fit.layout == .today)
                            lit(fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                            TutorialProgress(index: position, count: count).tutorialStagger(entrance, 300, rise: 0)
                        }
                    case .a2:
                        HStack(spacing: stage.px(LessonSize.sideGap)) {
                            VStack(alignment: .leading, spacing: 0) {
                                words(pill: false)
                                Spacer(minLength: 0)
                                TutorialProgress(index: position, count: count).tutorialStagger(entrance, 300, rise: 0)
                            }
                            .frame(width: stage.px(width * fit.textFraction), alignment: .leading)
                            .frame(maxHeight: .infinity)
                            lit(fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .padding(.horizontal, stage.px(side))
                .padding(.top, stage.px(area.top))
                .padding(.bottom, stage.px(area.bottom))
            } else {
                ZStack(alignment: .bottomLeading) {
                    HStack(spacing: stage.px(70)) {
                        words(pill: true).frame(width: stage.px(700), alignment: .leading)
                        lit(.today).frame(maxWidth: .infinity).frame(height: stage.px(720))
                    }
                    .padding(.leading, stage.px(140 + stage.safe.leading))
                    .padding(.trailing, stage.px(110 + stage.safe.trailing))
                    // The progress stands at the area's bottom, the text and the lit stage above it
                    .padding(.top, stage.px(area.top))
                    .padding(.bottom, stage.px(area.bottom + Self.lessonProgressRoom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    TutorialProgress(index: position, count: count)
                        .tutorialStagger(entrance, 300, rise: 0)
                        .padding(.leading, stage.px(140 + stage.safe.leading))
                        .padding(.bottom, stage.px(area.bottom))
                }
            }
        }
        .modifier(TutorialEntrance(value: $entrance))
    }

    /// The compact page's ``LessonFit`` for its texts measured as drawn (kicker, title, body 16 apart; the try pill 18 under them).
    private func compactFit(width: Double, height: Double) -> LessonFit {
        let kickerFont = DelosFonts.figtreeFont(stage.tpx(22), weight: 600)
        let titleFont = DelosFonts.unboundedFont(stage.tpx(50), weight: 700)
        let bodyFont = DelosFonts.figtreeFont(stage.tpx(28))
        func h(_ text: String, _ font: CTFont, _ w: Double) -> Double { Double(DelosFonts.height(text, font, width: CGFloat(w * stage.scale))) / stage.scale }
        func w(_ text: String, _ font: CTFont) -> Double { Double(DelosFonts.width(text, font)) / stage.scale }
        let bodyLine = stage.tpx(28) * 0.45 / stage.scale
        func text(_ w: Double, pill: Bool) -> Double {
            let body = h(self.text, bodyFont, w)
            return h(kicker.uppercased(), kickerFont, w) + 16 + h(title, titleFont, w) + 16 + body + bodyLine * max(body / (stage.tpx(28) / stage.scale * 1.25) - 1, 0)
                + (pill ? 16 + 18 + TutorialTryPill.height(stage) : 0)
        }
        let kickerWidth = w(kicker.uppercased(), kickerFont) * 1.24
        let longest = title.components(separatedBy: " ").max { $0.count < $1.count } ?? ""
        let wordWidth = w(longest, titleFont)
        return lessonFit(compact: true, width: width, height: height, text: text(width, pill: true), textNoPill: text(width, pill: false),
                         progress: TutorialProgress.height, sideText: { fraction in
            let column = width * fraction
            return kickerWidth > column || wordWidth > column ? nil : text(column, pill: false)
        }, scene: scene)
    }

    private func words(pill: Bool) -> some View {
        VStack(alignment: .leading, spacing: stage.px(stage.compact ? 16 : 24)) {
            TutorialKicker(text: kicker).tutorialStagger(entrance, 0)
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 50 : 68), .bold))
                .foregroundStyle(colors.text.color)
                .tutorialStagger(entrance, 70)
            Text(text)
                .font(DelosFonts.figtree(stage.tpx(stage.compact ? 28 : 31)))
                .lineSpacing(stage.tpx((stage.compact ? 28 : 31) * 0.45))
                .foregroundStyle(colors.text2.color)
                .fixedSize(horizontal: false, vertical: true)
                .tutorialStagger(entrance, 140)
            if pill {
                TutorialTryPill(glyphs: glyphs, action: action, success: success)
                    .padding(.top, stage.px(18))
                    .tutorialStagger(entrance, 220)
            }
        }
    }

    /// The lit stage; its element takes [fit]'s scale itself (``EnvironmentValues/lessonFit``); without the try pill the success shows on the stage.
    private func lit(_ fit: LessonFit) -> some View {
        let p = Motion.easeSpring(min(max((entrance * 1100 - 120) / 760, 0), 1))
        return TutorialStageCard(success: success) {
            ZStack(alignment: .bottom) {
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
                if fit.layout != .today && success {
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

/// The lit stage a lesson's element stands on (`TutorialStageCard`): dark glass with a hairline and a slow breathing pool of
/// the main color under the element, green for a moment once the lesson is done.
private struct TutorialStageCard<Content: View>: View {
    let success: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(44), style: .continuous)
        ZStack {
            GlassShape(shape, tint: colors.surface.opacity(0.55))
            TimelineView(.animation(paused: reduced)) { timeline in
                let period = StreamDockLayout.breathe * 2 / 1000
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period * 2) / period
                let breathe = reduced ? 0.5 : (1 - cos(min(phase, 2 - phase) * .pi)) / 2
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
            .allowsHitTesting(false)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        .animation(.easeOut(duration: 0.4), value: success)
    }
}

/// What to try now (`TutorialTryPill`): the button(s) to press, pulsing, and the action; once done a green "Nice!" with a
/// check, and a ring of sparks bursts from it.
struct TutorialTryPill: View {
    /// The pill's height on [stage]: its 16 px paddings round the 56 px glyph or the 30 px line, whichever is taller.
    static func height(_ stage: Stage) -> Double { 32 + max(56, 30 * 1.2 * stage.textScale) }

    let glyphs: [Tutorial.Glyph]
    let action: String
    let success: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let tint = success ? tutorialGreen : colors.accent
        let shape = Capsule()
        HStack(spacing: stage.px(16)) {
            if success {
                SymbolView(symbol: Symbols.checkCircle, size: 56, color: tint, filled: true)
            } else {
                ForEach(Array(glyphs.enumerated()), id: \.offset) { i, glyph in
                    if i > 0 {
                        Text(verbatim: "/").font(DelosFonts.figtree(stage.tpx(30))).foregroundStyle(colors.text3.color)
                    }
                    TutorialPulsingGlyph(glyph: glyph, offset: Double(i) * 300)
                }
            }
            Text(success ? L("tutorial_success") : action)
                .font(DelosFonts.figtree(stage.tpx(30), .semibold))
                .foregroundStyle((success ? tint : colors.text).color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, stage.px(20))
        .padding(.trailing, stage.px(32))
        .padding(.vertical, stage.px(16))
        .frame(maxWidth: stage.px(700), alignment: .leading)
        .background(GlassShape(shape, tint: tint.opacity(0.12)))
        .overlay(shape.strokeBorder(tint.opacity(0.45).color, lineWidth: stage.px(1.5)))
        .fixedSize()
        .id(success)
        .transition(reduced ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
        .animation(reduced ? nil : Motion.spring(420), value: success)
        .overlay(alignment: .leading) { if success && !reduced { TutorialBurst() } }
    }
}

/// A button glyph that breathes, as if pressed again and again (`PulsingGlyph`): down in 120 ms, back in 260 ms, then rest.
private struct TutorialPulsingGlyph: View {
    let glyph: Tutorial.Glyph
    let offset: Double
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        TimelineView(.animation(paused: reduced)) { timeline in
            let ms = timeline.date.timeIntervalSinceReferenceDate * 1000 - offset
            let press = reduced ? 1 : ms.truncatingRemainder(dividingBy: 1400) / 1400
            let down = press < 0.1 ? press / 0.1 : press < 0.3 ? 1 - (press - 0.1) / 0.2 : 0
            TutorialGlyph(glyph: glyph).scaleEffect(1 - 0.14 * down)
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

/// The chapter's lessons as dots, the current one long (`TutorialProgress`).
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
        .accessibilityHidden(true)
    }
}

/// A chapter's title card (`TutorialChapterCard`): its number big and faint behind, the title, one line and how many lessons.
struct TutorialChapterCard: View {
    let chapter: Tutorial.Chapter
    let lessons: Int
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            let p = Motion.easeOut(min(entrance, 1))
            Text(verbatim: "\(chapter.number)")
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 420 : 620), .bold))
                .foregroundStyle(colors.accent.color)
                .opacity(0.09 * p)
                .scaleEffect(1.25 - 0.25 * p)
                .accessibilityHidden(true)
            VStack(spacing: stage.px(22)) {
                TutorialKicker(text: L("tutorial_chapter_label", chapter.number)).tutorialStagger(entrance, 80)
                Text(L(chapter.titleKey))
                    .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 72 : 104), .bold))
                    .foregroundStyle(colors.text.color)
                    .multilineTextAlignment(.center)
                    .tutorialStagger(entrance, 160, rise: 50)
                Text(L(chapter.noteKey))
                    .font(DelosFonts.figtree(stage.tpx(34)))
                    .lineSpacing(stage.tpx(34 * 0.4))
                    .foregroundStyle(colors.text2.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: stage.px(1100))
                    .tutorialStagger(entrance, 260)
                Text(LPlural("tutorial_chapter_lessons", lessons))
                    .font(DelosFonts.figtree(stage.tpx(24), .medium))
                    .foregroundStyle(colors.text3.color)
                    .padding(.top, stage.px(18))
                    .tutorialStagger(entrance, 360)
            }
            .padding(.horizontal, stage.px(48))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(TutorialEntrance(value: $entrance))
    }
}

/// A big choice card of "How do you play?" (`TutorialChoiceCard`): a large icon, the title and one line; the usual focus.
/// [scale] shrinks the card, its corner, padding and icon to fit a short stage (``TutorialInputFit``); its text keeps its size.
struct TutorialChoiceCard: View {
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
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The card's title and line as Core Text fonts, for the page's fit (Android `choiceTitleStyle` / `choiceNoteStyle`).
    static func titleFont(_ stage: Stage) -> CTFont { DelosFonts.unboundedFont(stage.tpx(48), weight: 700) }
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
            GlassShape(shape, tint: colors.surface)
            if focused {
                RadialGradient(colors: [colors.accent.opacity(0.16).color, .clear], center: UnitPoint(x: 0.25, y: 0.3),
                               startRadius: 0, endRadius: stage.px(stage.compact ? 540 : 400 * scale))
            }
            if let stack {
                SymbolView(symbol: icon, size: TutorialInputFit.stackIcon * scale, color: focused ? colors.accent : colors.text2, filled: focused)
                    .frame(width: stage.px(stack.icon.right - stack.icon.left), height: stage.px(stack.icon.bottom - stack.icon.top))
                    .offset(x: stage.px(stack.icon.left), y: stage.px(stack.icon.top))
            } else {
                SymbolView(symbol: icon, size: TutorialInputFit.cardIcon * scale * iconShare, color: focused ? colors.accent : colors.text2, filled: focused)
                    .padding(padding)
            }
            if let badge {
                HStack(spacing: stage.px(8)) {
                    Circle().fill(tutorialGreen.color).frame(width: stage.px(10), height: stage.px(10))
                    Text(badge).font(DelosFonts.figtree(stage.tpx(20), .semibold)).foregroundStyle(tutorialGreen.color)
                }
                .padding(.horizontal, stage.px(16))
                .padding(.vertical, stage.px(8))
                .background(Capsule().fill(tutorialGreen.opacity(0.14).color))
                .padding(stage.px(TutorialInputFit.badgeInset * scale))
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let stack {
                VStack(alignment: .leading, spacing: stage.px(TutorialInputFit.textGap)) {
                    Text(title).font(DelosFonts.unbounded(stage.tpx(48), .bold)).foregroundStyle(colors.text.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note)
                        .font(DelosFonts.figtree(stage.tpx(27)))
                        .foregroundStyle(colors.text2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: stage.px(stack.text.right - stack.text.left), alignment: .leading)
                .offset(x: stage.px(stack.text.left), y: stage.px(stack.text.top))
            } else {
            VStack(alignment: .leading, spacing: stage.px(TutorialInputFit.textGap)) {
                Text(title).font(DelosFonts.unbounded(stage.tpx(48), .bold)).foregroundStyle(colors.text.color)
                Text(note)
                    .font(DelosFonts.figtree(stage.tpx(27)))
                    .foregroundStyle(colors.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(width: stage.px(stack?.width ?? TutorialInputFit.cardWidth * scale),
               height: stage.px(stack?.height ?? TutorialInputFit.cardHeight * scale))
        .clipShape(shape)
        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        .overlay(shape.inset(by: -stage.px(6)).stroke(colors.accent.color, lineWidth: stage.px(4)).opacity(focused ? 1 : 0))
        .shadow(color: focused ? colors.glow.color : .clear, radius: stage.px(30))
        .scaleEffect(focused ? 1.05 : 1)
        .animation(Motion.spring(Motion.focus), value: focused)
    }
}

/// A finger showing the gesture before the player tries it (`GhostFinger`): a soft disc moving along [path] from the stage's
/// middle, with a ring that fills while it holds. Loops until the lesson is done.
struct TutorialGhostFinger: View {
    let path: Tutorial.GhostPath
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if !reduced {
            TimelineView(.animation) { timeline in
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
        .background(GlassShape(Capsule(), tint: colors.surface2))
        .overlay(Capsule().strokeBorder(tint.opacity(0.5).color, lineWidth: stage.px(1)))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// A glass panel holding a scene's rows (`Panel`).
struct TutorialPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(30), style: .continuous)
        VStack(spacing: stage.px(8)) { content() }
            .padding(stage.px(24))
            .frame(maxWidth: stage.px(820))
            .padding(.horizontal, stage.px(32))
            .background(GlassShape(shape, tint: colors.surface2))
            .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
    }
}

/// The ring that fills while Guide is held, around the button (`HoldRing`).
struct TutorialHoldRing: View {
    let hold: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let w = stage.px(8)
        ZStack {
            Circle().fill(.black.opacity(0.35))
            Circle().inset(by: w).stroke(.white.opacity(0.25), lineWidth: w)
            Circle().inset(by: w).trim(from: 0, to: hold).rotation(.degrees(-90)).stroke(colors.accent.color, lineWidth: w)
            GlyphButton(button: .pad(.guide), size: 44)
        }
        .frame(width: stage.px(170), height: stage.px(170))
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

    var body: some View {
        HStack(spacing: stage.px(14)) {
            SymbolView(symbol: icon, size: 32, color: colors.onAccent, filled: focused)
            Text(label).font(DelosFonts.figtree(stage.tpx(26), .bold)).foregroundStyle(colors.onAccent.color).lineLimit(1)
        }
        .padding(.horizontal, stage.px(54))
        .frame(height: stage.px(86))
        .background(Capsule().fill(colors.accent.color))
        .overlay(Capsule().inset(by: -stage.px(4)).stroke(colors.accent.color, lineWidth: stage.px(4)).opacity(focused ? 1 : 0))
        .shadow(color: focused ? colors.glow.color : .clear, radius: stage.px(30))
        .scaleEffect(focused ? 1.06 : 1)
        .animation(Motion.spring(Motion.focus), value: focused)
        .padding(stage.px(room))
    }
}

/// The end (`EndPage`): a ring drawn round a check with sparks, then "Pair your first device" and Let's start (a replay:
/// "That's everything" and Done). When the device benchmark follows ([benchmarkNext], owner 2026-12-14; TutorialScreen.kt:880-906):
/// "One last step", "Let's test your device" and Start the benchmark.
struct TutorialEndPage: View {
    let replay: Bool
    var benchmarkNext = false
    let focus: FocusModel
    let onDone: @MainActor () -> Void
    @State private var entrance = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let doneID = "tutorial-done"

    private var kicker: String { L(replay ? "tutorial_end_replay_kicker" : benchmarkNext ? "tutorial_end_benchmark_kicker" : "tutorial_end_kicker") }
    private var title: String { L(replay ? "tutorial_end_replay" : benchmarkNext ? "tutorial_end_benchmark" : "tutorial_end") }
    private var note: String { L(replay ? "tutorial_end_replay_note" : benchmarkNext ? "tutorial_end_benchmark_note" : "tutorial_end_note") }

    var body: some View {
        // The content area under and over the edges (Android EndPage, audit P1 #22); on a compact stage the Start button's ring
        // counted in place of its 44 px room; the note no wider than the area
        let room = stage.compact ? 0 : EndSize.buttonRoom
        let area = stage.contentArea(.edge, .edge, reach: stage.compact ? EndSize.buttonReach : 0)
        let side = stage.compact ? Compact.margin : 0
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
                    TutorialKicker(text: kicker, color: tutorialGreen).tutorialStagger(entrance, 400)
                }
            } else {
                check(fit.check)
                TutorialKicker(text: kicker, color: tutorialGreen)
                    .padding(.top, stage.px(EndSize.kickerGap * f))
                    .tutorialStagger(entrance, 400)
            }
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 60 : 84), .bold))
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(EndSize.titleGap * f))
                .tutorialStagger(entrance, 480, rise: 40)
            Text(note)
                .font(DelosFonts.figtree(stage.tpx(30)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: stage.px(noteWidth))
                .padding(.top, stage.px(EndSize.noteGap * f))
                .tutorialStagger(entrance, 560)
            FocusItem(id: Self.doneID, model: focus, action: onDone) { focused in
                TutorialStartButton(label: L(replay ? "shell_hint_done" : benchmarkNext ? "tutorial_start_benchmark" : "tutorial_start"),
                                    icon: replay ? Symbols.check : benchmarkNext ? Symbols.speed : Symbols.playArrow, focused: focused, room: room)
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
