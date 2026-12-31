import DelosInput
import SwiftUI

/// Text that names buttons (``GlyphText``; Android `ui/GlyphText.kt · GlyphTextView`): each `{TOKEN}` drawn as its glyph for the input in
/// use (a keyboard's key cap, a touch player's tap, a TV remote's key), inline, each `**word**` bold. A glyph's circle is about the
/// text's line (``GlyphText/glyphEm``), centred on the text, with ``GlyphText/airEm`` of air on each side and ``GlyphText/lineAirEm``
/// to the next line's circle (`GlyphText.kt:116,128`).
struct GlyphTextView: View {
    let text: String
    /// The text's size and weight (stage px, zoomed with the interface size), its color and its line height in em.
    let size: Double
    var weight: Font.Weight = .regular
    var color: RGBA
    var lineHeight = 1.35
    var alignment: TextAlignment = .leading
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // Read so a change of the input in use draws the glyphs again
        let glyphs = ControllerGlyphs.shared
        let key = "\(glyphs.kind)|\(glyphs.family)|\(String(describing: glyphs.remote))"
        let points = stage.tpx(size)
        let line = DelosFonts.figtree(points, weight)
        let bold = DelosFonts.figtree(points, .bold)
        let parts = GlyphText.parse(text)
        var out = Text(verbatim: "")
        for part in parts {
            switch part {
            case .plain(let s): out = out + Text(verbatim: s).font(line)
            case .bold(let s): out = out + Text(verbatim: s).font(bold)
            case .button(let button):
                if let image = image(button, points: points, key: key) {
                    // Centred on the line's capitals (≈ .7 em): the image's middle at .35 em over the baseline
                    let height = image.size.height
                    out = out + Text(Image(decorative: image.cgImage, scale: displayScale)).baselineOffset(points * 0.35 - height / 2)
                }
            }
        }
        // A line with a glyph is as tall as its circle: spacing it by the glyph's air down keeps lines with glyphs ``GlyphText/lineEm`` apart
        let glyphed = parts.contains { if case .button = $0 { true } else { false } }
        return out
            .foregroundStyle(color.color)
            .lineSpacing(points * max(lineHeight - 1.2, glyphed ? GlyphText.lineAirEm : 0))
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(GlyphText.plain(text))
    }

    /// The glyph drawn once per input, size and colors (``GlyphButton`` rendered to an image, so it flows with the text).
    private func image(_ button: HintButton, points: Double, key: String) -> RenderedGlyph? {
        let ink = GlyphText.glyphEm * points / stage.scale
        let cacheKey = "\(key)|\(button)|\(ink)|\(points)|\(colors.text)|\(colors.bg)|\(displayScale)"
        if let hit = GlyphTextCache.images[cacheKey] { return hit }
        let view = GlyphButton(button: button, size: ink)
            .padding(.horizontal, points * GlyphText.airEm)
            .environment(\.stage, stage)
            .environment(\.delosColors, colors)
        let renderer = ImageRenderer(content: view)
        renderer.scale = displayScale
        guard let cg = renderer.cgImage else { return nil }
        let rendered = RenderedGlyph(cgImage: cg, size: CGSize(width: Double(cg.width) / displayScale, height: Double(cg.height) / displayScale))
        GlyphTextCache.images[cacheKey] = rendered
        return rendered
    }
}

/// A glyph rendered for ``GlyphTextView``: its bitmap and its size in points.
struct RenderedGlyph {
    let cgImage: CGImage
    let size: CGSize
}

@MainActor private enum GlyphTextCache {
    static var images: [String: RenderedGlyph] = [:]
}

/// Alternatives of chords as glyphs (`FirstUseHint.kt · GlyphAlternatives`): "+" inside a chord, "/" between alternatives.
struct GlyphAlternatives: View {
    let alternatives: [[HintButton]]
    let size: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(6)) {
            ForEach(Array(alternatives.enumerated()), id: \.offset) { i, chord in
                if i > 0 { sign("/") }
                ForEach(Array(chord.enumerated()), id: \.offset) { j, glyph in
                    if j > 0 { sign("+") }
                    GlyphButton(button: glyph, size: size)
                }
            }
        }
    }

    private func sign(_ text: String) -> some View {
        Text(verbatim: text).font(DelosFonts.figtree(stage.tpx(size * 0.7))).foregroundStyle(colors.text3.color)
    }
}

/// The hint's outline (owner, 2026-12-15/16/19; `FirstUseHint.kt · HintCaretShape`): a capsule, both ends a half circle of half its height
/// whatever its size (owner, 2026-12-19 evening), and with a caret the caret is part of the one contour, so the glass, the fill and the
/// border all follow the same line. [caret] in points: down from the straight lower edge at its x, or out of the start end's apex; [tip]
/// the caret's height in points.
struct HintOutline: Shape {
    var caret: HintCaret?
    var tip: Double

    /// The caret slides along the edge while the card glides to another anchor (``HintPlacement``).
    var animatableData: Double {
        get { caret?.at ?? 0 }
        set { if let side = caret?.side { caret = HintCaret(side: side, at: newValue) } }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let caret else { return Path(roundedRect: rect, cornerRadius: min(rect.height / 2, rect.width / 2), style: .circular) }
        let w = rect.width, h = rect.height
        switch caret.side {
        case .down:
            for command in HintCaretOutline.commands(width: w, height: h, caretX: caret.at, tip: tip) {
                switch command {
                case .move(let x, let y): path.move(to: CGPoint(x: x, y: y))
                case .line(let x, let y): path.addLine(to: CGPoint(x: x, y: y))
                case .quad(let cx, let cy, let x, let y): path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
                case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y):
                    path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
                }
            }
        case .start:
            // A pill with its caret coming out of the round start end's apex. The tail is the down caret's (HintCaretOutline.tail) turned
            // a quarter: the same size, fillets and rounded tip (owner, 2026-12-18: one pointer shape in every direction); the end has no
            // straight edge, so its base sits on the arc (`FirstUseHint.kt · HintCaretShape`)
            let r = h / 2, cx = tip + r
            let base = min(HintCaretOutline.baseHalf(tip), r * 0.9)
            let b = asin(base / r)
            let xb = cx - (r * r - base * base).squareRoot()
            path.move(to: CGPoint(x: cx, y: 0))
            path.addLine(to: CGPoint(x: w - r, y: 0))
            path.addArc(center: CGPoint(x: w - r, y: r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: cx, y: h))
            path.addArc(center: CGPoint(x: cx, y: r), radius: r, startAngle: .degrees(90), endAngle: .radians(.pi - b), clockwise: false)
            // The down caret's tail, (u, v) along the edge and out of it, mapped to (xb − v, r + u)
            for command in HintCaretOutline.tail(cx: 0, box: 0, tip: tip, lean: b) {
                switch command {
                case .move: break
                case .line(let u, let v): path.addLine(to: CGPoint(x: xb - v, y: r + u))
                case .quad(let cu, let cv, let u, let v): path.addQuadCurve(to: CGPoint(x: xb - v, y: r + u), control: CGPoint(x: xb - cv, y: r + cu))
                case .cubic(let c1u, let c1v, let c2u, let c2v, let u, let v):
                    path.addCurve(to: CGPoint(x: xb - v, y: r + u), control1: CGPoint(x: xb - c1v, y: r + c1u), control2: CGPoint(x: xb - c2v, y: r + c2u))
                }
            }
            path.addArc(center: CGPoint(x: cx, y: r), radius: r, startAngle: .radians(.pi + b), endAngle: .degrees(270), clockwise: false)
        }
        path.closeSubpath()
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// Liquid glass (owner, 2026-12-16; `FirstUseHint.kt · Modifier.liquidGlass`): what lies under it blurred live (Apple's Liquid Glass, the
/// platform's own backdrop blur, ``GlassShape``) under a translucent gradient (hsl 220 30 % 30 % at .42 → hsl 222 28 % 16 % at .5), a light
/// edge inside its top (white .22), and one 1 px rim, white .16 under accent2 .14 as one colour (``hintRim(_:)``; owner, 2026-12-18: the
/// outline read jagged), stroked on the outline's line.
struct LiquidGlass<S: Shape>: View {
    let shape: S
    /// When the bubble landed: its soap-film shimmer runs once round the rim (Motion "Bubble"; `liquidGlass(shimmer)`), over the glass,
    /// which keeps its blur.
    var landedAt: Date? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static var top: RGBA { hsl(220, 30, 30) }
    static var bottom: RGBA { hsl(222, 28, 16) }

    var body: some View {
        let w = stage.px(1)
        ZStack {
            // A large surface's regular Liquid Glass, the backdrop blurred behind it, and Android's gradient (.42 → .5) as its tint,
            // at the one glass share every tinted glass has (G1; `GlassShare.tint`, Android's `GLASS_TINT_SHARE`)
            GlassShape(shape, tint: Self.bottom, role: .panel, share: 0)
            shape.fill(LinearGradient(colors: [Self.top.opacity(0.42 * GlassShare.tint).color, Self.bottom.opacity(0.5 * GlassShare.tint).color],
                                      startPoint: .top, endPoint: .bottom))
            // The top light: the outline stroked with a gradient that fades within 3 px, smooth at any corner
            shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .clear, location: 1)],
                                        startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0)), lineWidth: 2 * w)
                .mask(VStack(spacing: 0) { Rectangle().frame(height: 3 * w); Spacer(minLength: 0) })
            shape.stroke(hintRim(colors.accent2), lineWidth: w)
            if let landedAt {
                Landing(at: landedAt, lasts: Motion.shimmerMs) { ms in
                    let _ = BodyCount.note("shimmer")
                    let p = min(ms / Motion.shimmerMs, 1)
                    let a = p * 2 * .pi
                    shape.stroke(LinearGradient(colors: HintShimmer.colors, startPoint: UnitPoint(x: 0.5 + cos(a) / 2, y: 0.5 + sin(a) / 2),
                                                endPoint: UnitPoint(x: 0.5 - cos(a) / 2, y: 0.5 - sin(a) / 2)), lineWidth: 2.5 * w)
                        .opacity(p < 1 ? sin(p * .pi) * 0.7 : 0)
                }
            }
        }
    }
}

/// The soap-film shimmer's colours round the rim (`HintSize.SHIMMER`), the last one fading out.
enum HintShimmer {
    static let colors: [Color] = [Color(.sRGB, red: 0x7C / 255.0, green: 0xF3 / 255.0, blue: 1), Color(.sRGB, red: 0xC5 / 255.0, green: 0x8B / 255.0, blue: 1),
                                  Color(.sRGB, red: 1, green: 0xD2 / 255.0, blue: 0x7A / 255.0), Color(.sRGB, red: 0x7C / 255.0, green: 0xF3 / 255.0, blue: 1, opacity: 0)]
}

/// What plays once from [at] on: [content] by the ms since then, for as long as it [lasts]. What it plays on stays longer (a hint until it is
/// closed), so its clock must not.
struct Landing<Content: View>: View {
    let at: Date
    let lasts: Double
    @ViewBuilder let content: (Double) -> Content
    @State private var over = false

    var body: some View {
        ZStack {
            if !over {
                TimelineView(.animation) { context in
                    content(context.date.timeIntervalSince(at) * 1000)
                }
            }
        }
        .task(id: at) {
            over = false
            guard (try? await Task.sleep(for: .milliseconds(lasts + at.timeIntervalSinceNow * 1000))) != nil else { return }
            over = true
        }
    }
}

/// The bubble's landing ripple (`FirstUseHint.kt · hintRipple`; Motion "Bubble"): two accent2 rings run out from [tip] (points) after
/// [landedAt], each over ``Motion/rippleMs`` on the ease-out to ``Motion/rippleReach``, the second ``Motion/rippleDelay`` later.
struct HintRipple: View {
    let landedAt: Date
    let tip: CGPoint
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Landing(at: landedAt, lasts: Motion.rippleDelay + Motion.rippleMs) { t in
            let _ = BodyCount.note("ripple")
            Canvas { gc, _ in
                for ring in 0..<2 {
                    let a = min(max((t - Double(ring) * Motion.rippleDelay) / Motion.rippleMs, 0), 1)
                    guard a > 0, a < 1 else { continue }
                    let eased = 1 - pow(1 - a, 4)
                    let r = stage.px(10 + Motion.rippleReach * eased)
                    let width = stage.px(HintSize.rippleStroke + (HintSize.rippleStrokeEnd - HintSize.rippleStroke) * a)
                    gc.stroke(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: 2 * r, height: 2 * r)),
                              with: .color(colors.accent2.opacity((1 - a) * HintSize.rippleAlpha[ring]).color), lineWidth: width)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The glass's rim (`FirstUseHint.kt · hintRim`): white .16 under [accent2] .14 as one colour, so one stroke draws both.
func hintRim(_ accent2: RGBA) -> Color {
    let alpha = 1 - (1 - 0.16) * (1 - 0.14)
    let t = 0.14 / alpha
    return Color(.sRGB, red: 1 + (accent2.red - 1) * t, green: 1 + (accent2.green - 1) * t, blue: 1 + (accent2.blue - 1) * t, opacity: alpha)
}

/// The first-use hint (`FirstUseHint.kt · FirstUseHintCard`; docs/DESIGN_SYSTEM.md "First-use hint"): one glass pill (``HintOutline``) with
/// the accent2 Tip disc centred on the text, the TIP kicker, the text, rows and a note for a card, the controls that do it at its end, and
/// its Close chip at its bottom centre (B, a remote's Back, an X disc for a finger). It never takes the focus and blocks no input but B; it
/// has no timer.
/// [caret] in stage px from the hint's start (down) or top (start).
struct FirstUseHintCard: View {
    let content: HintContent
    var caret: HintCaret?
    /// When it landed (its rim's shimmer); nil: no shimmer.
    var landedAt: Date? = nil
    var onChip: @MainActor (String) -> Void = { _ in }
    let onClose: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let down = caret?.side == .down ? HintSize.caret / 2 : 0
        let side = caret?.side == .start ? HintSize.caret / 2 : 0
        let shape = HintOutline(caret: caret.map { HintCaret(side: $0.side, at: stage.px($0.at)) }, tip: stage.px(HintSize.caret / 2))
        let card = content.isCard
        // The Close chip is the bubble's action at its bottom centre, the body's middle, ``HintSize/closeGap`` under the text and the
        // controls (owner, 2026-12-19: the same place in every hint; `FirstUseHint.kt · FirstUseHintCard`). The least sides keep the Tip
        // disc and the end glyphs clear of the round ends (owner, 2026-12-15); a taller capsule's ends come further in, and the sides grow
        // with them (``HintCapsule``)
        HintCapsuleLayout(k: stage.px(1), lead: side, down: down, start: card ? 44 : 30, end: card ? 56 : 44, top: card ? 26 : 18,
                          bottom: (card ? 28 : 18) + down) {
            HStack(alignment: .center, spacing: stage.px(HintSize.discGap)) {
                ZStack {
                    Circle().fill(colors.accent2.opacity(0.16).color)
                    SymbolView(symbol: content.icon, size: 30, color: colors.accent2Text, filled: true)
                }
                .frame(width: stage.px(HintSize.disc), height: stage.px(HintSize.disc))
                VStack(alignment: .leading, spacing: stage.px(4)) {
                    HStack(spacing: stage.px(10)) {
                        Text(L("hint_tip").uppercased()).foregroundStyle(colors.accent2Text.color)
                        if let step = content.step { Text(step).foregroundStyle(colors.text2.color) }
                    }
                    .font(DelosFonts.figtree(stage.tpx(16), .bold))
                    .tracking(stage.tpx(16) * 0.2)
                    GlyphTextView(text: content.text, size: 25, weight: .medium, color: colors.text)
                    if !content.rows.isEmpty {
                        VStack(alignment: .leading, spacing: stage.px(10)) {
                            ForEach(Array(content.rows.enumerated()), id: \.offset) { _, row in HintRowLine(row: row) }
                        }
                        .padding(.top, stage.px(10))
                    }
                    if let note = content.note {
                        Text(note)
                            .font(DelosFonts.figtree(stage.tpx(21)))
                            .lineSpacing(stage.tpx(21) * 0.15)
                            .foregroundStyle(colors.text2.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, stage.px(4))
                    }
                }
                .layoutPriority(1)
                let sideGlyphs = content.sideGlyphs
                if !sideGlyphs.isEmpty { GlyphAlternatives(alternatives: sideGlyphs, size: HintSize.endGlyphs) }
            }
            if content.chips.isEmpty {
                HintChipPill(label: L("hint_close"), glyph: .pad(.east), touchSymbol: Symbols.close, onTap: onClose)
            } else {
                HStack(spacing: stage.px(10)) {
                    ForEach(content.chips) { chip in
                        HintChipPill(label: chip.label, glyph: chip.glyph) { onChip(chip.id) }
                    }
                }
            }
        }
        .background(LiquidGlass(shape: shape, landedAt: landedAt))
        .contentShape(shape)
        .accessibilityElement(children: .contain)
    }
}

/// The capsule card's layout (`FirstUseHint.kt · FirstUseHintCard`'s Layout): the text row and the Close chip under it, centred, ``HintSize/closeGap``
/// apart. The text block's height for a width is asked first, so the sides that keep it clear of the round ends
/// (``HintCapsule/sides(height:top:block:start:end:)``) are known before it is placed. All lengths in stage px; [k] points per stage px,
/// [lead] the start caret's room, [down] the down caret's (inside [bottom]).
private struct HintCapsuleLayout: Layout {
    let k: Double
    let lead: Double
    let down: Double
    let start: Double
    let end: Double
    let top: Double
    let bottom: Double

    private struct Measured { var s: Double; var e: Double; var row: CGSize; var chip: CGSize; var width: Double }

    private func measure(_ maxWidth: Double, _ subviews: Subviews) -> Measured {
        let row = subviews[0], chip = subviews[1].sizeThatFits(.unspecified)
        let gap = HintSize.closeGap * k
        func inner(_ s: Double, _ e: Double) -> Double { max(0, maxWidth - (lead + s + e) * k) }
        var sides = (start, end)
        for _ in 0..<3 {
            let block = row.sizeThatFits(ProposedViewSize(width: inner(sides.0, sides.1), height: nil)).height / k
            // The capsule's own height, its caret not included
            let need = HintCapsule.sides(height: top + block + (gap + chip.height) / k + bottom - down, top: top, block: block, start: start, end: end)
            if need.start <= sides.0 + 0.5 && need.end <= sides.1 + 0.5 { break }
            sides = (max(need.start, sides.0), max(need.end, sides.1))
        }
        let text = row.sizeThatFits(ProposedViewSize(width: inner(sides.0, sides.1), height: nil))
        let width = min(maxWidth, max((lead + sides.0 + sides.1) * k + text.width, lead * k + chip.width))
        return Measured(s: sides.0, e: sides.1, row: text, chip: chip, width: width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let m = measure(proposal.width ?? .greatestFiniteMagnitude, subviews)
        return CGSize(width: m.width, height: (top + bottom) * k + m.row.height + HintSize.closeGap * k + m.chip.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(bounds.width, subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX + (lead + m.s) * k, y: bounds.minY + top * k), anchor: .topLeading,
                          proposal: ProposedViewSize(width: m.row.width, height: m.row.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + (lead * k + bounds.width - m.chip.width) / 2,
                                      y: bounds.minY + top * k + m.row.height + HintSize.closeGap * k),
                          anchor: .topLeading, proposal: ProposedViewSize(m.chip))
    }
}

/// A line of a hint card (`HintRowLine`): its glyphs or icon, the text, and "→ result".
private struct HintRowLine: View {
    let row: HintRow
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(14)) {
            let sideGlyphs = row.sideGlyphs
            if !sideGlyphs.isEmpty { GlyphAlternatives(alternatives: sideGlyphs, size: 28) }
            if let icon = row.icon { SymbolView(symbol: icon, size: 30, color: colors.accentText, filled: true) }
            GlyphTextView(text: row.text, size: 21, weight: .medium, color: colors.text2, lineHeight: 1.2)
                .layoutPriority(1)
            if let result = row.result {
                Text(verbatim: "\u{2192}").font(DelosFonts.figtree(stage.tpx(22), .medium)).foregroundStyle(colors.text3.color)
                Text(result).font(DelosFonts.figtree(stage.tpx(21), .bold)).foregroundStyle(colors.text.color)
            }
        }
    }
}

/// The hint's Close chip (`HintCloseChip`): the input's close control (B; a TV remote's Back; a small X disc for a finger or the
/// pointer) and "Close"; a tap or a click presses it.
private struct HintChipPill: View {
    let label: String
    let glyph: HintButton
    var touchSymbol: String? = nil
    let onTap: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let kind = ControllerGlyphs.shared.kind
        Button { onTap() } label: {
            HStack(spacing: stage.px(8)) {
                if kind != .touch && kind != .pointer {
                    // A glyph that labels a control beside its own label is at least 1.6 × the label (docs/DESIGN_SYSTEM.md "Input glyphs in
                    // text"; owner, 2026-12-18: the B at 24 px was hard to read)
                    GlyphButton(button: glyph, size: HintSize.closeGlyph)
                } else if let touchSymbol {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.14))
                        SymbolView(symbol: touchSymbol, size: 16, color: colors.text)
                    }
                    .frame(width: stage.px(HintSize.closeGlyph), height: stage.px(HintSize.closeGlyph))
                } else {
                    Color.clear.frame(width: stage.px(6), height: stage.px(6))
                }
                Text(label).font(DelosFonts.figtree(stage.tpx(17), .bold)).foregroundStyle(colors.text.color)
            }
            .padding(.leading, stage.px(6))
            .padding(.trailing, stage.px(14))
            .padding(.vertical, stage.px(5))
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        #if os(tvOS)
        .focusable(false)
        #endif
    }
}

/// The hint of [kind] over a screen (`FirstUseHint.kt · FirstUseHintLayer`): [content] placed by [place] in the content area under
/// [header] and over [footer], over an even dim (``HintSize/dim``) with the element it points at lifted above it ([lifts], the
/// ``HintLiftKey`` preference of the screens under the layer); an anchored [place] waits until that element is laid out. The dim and
/// the lifted copy only fade; the card is a bubble (``View/bubble(_:tip:)``). Passive: it takes no focus, and a tap reaches only its
/// Close chip.
struct FirstUseHintLayer: View {
    var kind: HintKind?
    let content: HintContent?
    let place: HintPlace?
    var lifts: [HintLiftSlot: HintLiftValue] = [:]
    var header: ScreenHeader = .statusBar
    var footer: ScreenFooter = .hintBar
    var dim = HintSize.dim
    /// The glass's outline in this layer's points once placed (the stream menu blurs itself under it).
    var onGlass: ((Path?) -> Void)?
    /// Where the card stands (stage px) once placed, for a host that lays another hint beside it (`FirstUseHint.kt · onPlaced`).
    var onPlaced: ((HintBox) -> Void)?
    var onChip: @MainActor (String) -> Void = { _ in }
    /// Over the shell's screens: on iPhone Duo the card has one part of the window (``Duo/hintRoom(anchor:)``).
    var inRoom = false
    let onClose: @MainActor () -> Void
    @State private var shown: (content: HintContent, place: HintPlace)?
    /// iPhone Duo's picture unfolds or turns: the hint is gone until its element rests.
    @State private var moving = false
    @Environment(\.duo) private var duo
    @Environment(\.reducedMotion) private var reduced

    /// The lifted element of this hint and its alternate, while they are on screen.
    private var lift: HintLiftValue? { kind.flatMap { lifts[HintLiftSlot($0)] } }
    private var alternate: HintLiftValue? { kind.flatMap { lifts[HintLiftSlot($0, alternate: true)] } }

    var body: some View {
        ZStack {
            if let shown {
                let anchored = shown.place.anchored
                HintPlacement(content: shown.content, place: shown.place, lift: anchored ? lift : nil, alternate: anchored ? alternate : nil,
                              header: header, footer: footer, dim: dim, onGlass: onGlass, onPlaced: onPlaced, onChip: onChip, inRoom: inRoom, onClose: onClose)
                    // The dim and the copy fade; the card deflates into its pointer as the layer leaves (HintLeaving)
                    .transition(.opacity.animation(reduced ? .easeOut(duration: Motion.fade / 1000) : Motion.out(Motion.fade))
                        .combined(with: .modifier(active: HintLeaving(leaving: true), identity: HintLeaving(leaving: false))))
            }
        }
        .onAppear { update() }
        .onChange(of: content) { update() }
        .onChange(of: place) { update() }
        .onChange(of: lift != nil) { update() }
        .onChange(of: duo) {
            guard inRoom, duo != nil else { return }
            moving = true
            update()
        }
        .task(id: duo) {
            guard moving else { return }
            try? await Task.sleep(for: .seconds(DuoMotion.longest))
            guard !Task.isCancelled else { return }
            moving = false
            update()
        }
    }

    private func update() {
        if !moving, let content, let place, !place.anchored || lift != nil {
            if shown == nil { withAnimation(Motion.out(Motion.fade)) { shown = (content, place) } } else { shown = (content, place) }
        } else if shown != nil {
            withAnimation(.timingCurve(0.5, 0, 0.75, 0, duration: Motion.exit / 1000)) { shown = nil }
            onGlass?(nil)
        }
    }
}

/// The hint layer leaving: its card deflates into its pointer (``View/bubble(_:tip:)``).
private struct HintLeaving: ViewModifier {
    let leaving: Bool
    func body(content: Content) -> some View { content.environment(\.hintLeaving, leaving) }
}

extension EnvironmentValues {
    @Entry var hintLeaving = false
}

/// Lays the hint out by [place] with ``HintLayout`` over the dim and the lifted element (`HintPlacement`): measured once drawn, the caret
/// pointing at the lifted element's middle (down when it stands over it, to the start when beside it).
private struct HintPlacement: View {
    let content: HintContent
    let place: HintPlace
    let lift: HintLiftValue?
    let alternate: HintLiftValue?
    let header: ScreenHeader
    let footer: ScreenFooter
    let dim: Double
    let onGlass: ((Path?) -> Void)?
    let onPlaced: ((HintBox) -> Void)?
    let onChip: @MainActor (String) -> Void
    let inRoom: Bool
    let onClose: @MainActor () -> Void
    /// The hint without a caret at each width it may try (``HintSize/fitWidths``; index 0: its own), in points.
    @State private var sizes: [Int: CGSize] = [:]
    @State private var popped = false
    /// When the card last landed (its ripple and shimmer); nil with reduced motion.
    @State private var landedAt: Date?
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.hintLeaving) private var leaving
    @Environment(\.reducedMotion) private var reduced

    /// What [arrange] worked out: the place as used, its anchor, the probes' widths, the hint's box and caret, and whether it looks for room.
    private struct Arranged {
        var place: HintPlace
        var anchor: HintBox?
        var alternate: Bool
        var beside: Bool
        var width: Double
        var probeWidths: [Double]
        var box: HintBox?
        var caret: HintCaret?
        var looking: Bool
    }

    /// [main] and [alt]: the lifts' bounds in this layer (stage px), the card's aim applied.
    private func arrange(main: HintBox?, alt: HintBox?) -> Arranged {
        guard inRoom, let duo else { return arrange(main: main, alt: alt, in: stage, header: header, footer: footer) }
        let k = stage.scale
        // The part of the window the card has, and where it begins in this layer
        let room = duo.hintRoom(anchor: main.map { CGRect(x: $0.left * k, y: $0.top * k, width: $0.width * k, height: $0.height * k).offsetBy(dx: duo.main.minX, dy: duo.main.minY) })
        let x = (room.minX - duo.main.minX) / k, y = (room.minY - duo.main.minY) / k
        // The bars stand at the window's edges only
        // under the fold the card may begin at the panel's own distance from it
        let below = room.minY > 0
        var arranged = arrange(main: main?.moved(-x, -y), alt: alt?.moved(-x, -y), in: duo.stage(in: room), header: below ? .edge : header,
                               footer: room.maxY < duo.main.maxY - 1 ? .edge : footer, lift: below ? ScreenInsets.gapTop - DuoSettings.panelLowTop : 0)
        arranged.box = arranged.box?.moved(x, y)
        return arranged
    }

    private func arrange(main: HintBox?, alt: HintBox?, in stage: Stage, header: ScreenHeader, footer: ScreenFooter, lift: Double = 0) -> Arranged {
        var area = stage.contentArea(header, footer)
        area.top -= lift
        let duo = stage.duo != nil, side = duo ? Duo.margin : HintSize.side
        let areaBox = HintBox(left: side + stage.safe.leading, top: area.top, right: stage.width - side - stage.safe.trailing,
                              bottom: stage.height - area.bottom)
        // An anchor out of sight (below the page's first screen: Game info's cue on a tablet) is no anchor: the alternate lift in sight
        // takes its place (a tablet band's About heading) and is the element lifted, else it stands at the content area's bottom, centred,
        // its caret pointing down at what lies below (owner, 2026-12-20: Game info on the shortest stages, which draw no cue;
        // `FirstUseHint.kt · HintPlacement` pointsBelow)
        func inSight(_ b: HintBox) -> Bool { b.width > 0 && b.height > 0 && b.overlaps(areaBox) }
        var place = place
        var anchor = main
        var useAlternate = false
        var pointsBelow = false
        if case .above = place, let m = main, !inSight(m) {
            if let alt, inSight(alt) { anchor = alt; useAlternate = true } else { place = .bottom; anchor = nil; pointsBelow = true }
        }
        let besideWidth: Double? = if case .aboveEnd = place { HintLayout.besideWidth(anchor, stageWidth: stage.width, safeRight: stage.safe.trailing, side: side) } else { nil }
        let beside = besideWidth != nil
        let width = besideWidth ?? HintLayout.width(place, stageWidth: stage.width, safeLeft: stage.safe.leading, safeRight: stage.safe.trailing,
                                                         side: side, duo: duo)
        let tip = HintSize.caret / 2
        // The probes' widths: its own (less the side caret's room beside the anchor), then narrower while it looks for room
        let probeWidths = HintSize.fitWidths.map { $0 * width }.filter { $0 >= min(width, HintSize.minWidth) - 0.5 }
        func probe(_ i: Int) -> (width: Double, height: Double)? {
            sizes[i].map { (Double($0.width) / stage.scale, Double($0.height) / stage.scale) }
        }
        let preferred = probe(0).map { m in
            HintLayout.place(place, stageWidth: stage.width, areaTop: area.top, areaBottom: stage.height - area.bottom,
                             safeLeft: stage.safe.leading, safeRight: stage.safe.trailing,
                             hintWidth: m.width + (beside ? tip : 0), hintHeight: m.height + (anchor != nil && !beside || pointsBelow ? tip : 0), anchor: anchor,
                             side: side)
        }
        let preferredSide: HintCaret.Side? = pointsBelow ? .down : anchor == nil ? nil : beside ? .start : .down
        // Off its anchor and inside the content area (`FirstUseHint.kt · HintPlacement`, HintLayout.fit); the narrower probes are drawn
        // only once it has to look for room
        var looking = false
        let fit = preferred.map { preferred in
            HintLayout.fit(preferred: preferred, preferredCaret: preferredSide, area: areaBox, anchor: anchor, width: width) { max in
                looking = true
                let i = probeWidths.firstIndex { abs($0 - max) < 0.5 } ?? 0
                return probe(i) ?? (max, .greatestFiniteMagnitude)
            }
        }
        let box = fit?.box
        let caret: HintCaret? = fit.flatMap { fit in
            guard let side = fit.caret else { return nil }
            if pointsBelow { return HintCaret(side: .down, at: fit.box.width / 2) }
            guard anchor != nil else { return nil }
            // A start caret leaves the round start end's apex
            return side == .start ? HintCaret(side: .start, at: fit.box.height / 2) : HintCaret(side: .down, at: fit.caretX - fit.box.left)
        }
        return Arranged(place: place, anchor: anchor, alternate: useAlternate, beside: beside, width: width, probeWidths: probeWidths, box: box,
                        caret: caret, looking: looking)
    }

    var body: some View {
        // The lifted elements' bounds resolve in this layer's own space, in the same layout pass that places them
        GeometryReader { proxy in
            placed(arrange(main: lift.map { HintBox($0.aim(proxy[$0.bounds]), scale: stage.scale) },
                           alt: alternate.map { HintBox($0.aim(proxy[$0.bounds]), scale: stage.scale) }))
        }
        .ignoresSafeArea()
    }

    private func centred(_ place: HintPlace) -> Bool {
        if case .center = place { true } else { false }
    }

    @ViewBuilder private func placed(_ arranged: Arranged) -> some View {
        let beside = arranged.beside, width = arranged.width
        let box = arranged.box, caret = arranged.caret
        let cap = content.isCard ? HintSize.cardMaxWidth : HintSize.maxWidth
        let tip = HintSize.caret / 2
        ZStack(alignment: .topLeading) {
            ForEach(Array(arranged.probeWidths.enumerated()), id: \.offset) { i, w in
                if i == 0 || arranged.looking {
                    FirstUseHintCard(content: content, caret: nil, onClose: {})
                        .frame(maxWidth: stage.px(min(i == 0 && beside ? w - tip : w, cap)), alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { sizes[i] = $0 }
                        .hidden()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            HintLiftLayer(dim: dim, lift: arranged.alternate ? alternate : arranged.anchor == nil ? nil : lift)
            // The landing ripple lies over the lifted element and under the card: it starts where the card touches its anchor
            if let landedAt, let box, let caret {
                let tip = caret.side == .start ? CGPoint(x: stage.px(box.left), y: stage.px(box.top + caret.at))
                    : CGPoint(x: stage.px(box.left + caret.at), y: stage.px(box.bottom))
                HintRipple(landedAt: landedAt, tip: tip)
            }
            // A bubble (M1, Motion "Bubble"; owner, 2026-12-19): the card taps into place out of its pointer's tip (its centre without a
            // pointer), a ripple runs out from the tip and a shimmer round its rim
            FirstUseHintCard(content: content, caret: caret, landedAt: caret == nil ? nil : landedAt, onChip: onChip, onClose: onClose)
                // The box has the widest a hint may be: a short one that points at nothing stands in its middle
                .frame(maxWidth: stage.px((box?.width ?? width).rounded(.up)), alignment: centred(arranged.place) ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .bubble(popped && !leaving, tip: HintBubble.tip(caret: caret, box: box), leaving: leaving)
                .offset(x: stage.px(box?.left ?? 0), y: stage.px(box?.top ?? 0))
                // HintGlide (`FirstUseHint.kt · HintGlide`; owner, 2026-12-18: the Home tip jumped when the focus left the wide cover): the
                // card moves with the same element, and glides from where it stood to another element on the geometry spring, its caret
                // sliding along its edge (``HintOutline`` animates its caret)
                .animation(reduced ? nil : geometrySpring, value: arranged.alternate ? alternate?.id : lift?.id)
                .opacity(box == nil ? 0 : 1)
        }
        // A caret on another side deflates the card and bubbles it out of the new tip
        .onChange(of: caret?.side) { old, new in
            guard popped, old != nil, old != new, !reduced else { return }
            popped = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int(Motion.exit)))
                popped = true
                landedAt = .now
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: box, initial: true) { _, box in
            if let box { onPlaced?(box) }
        }
        .onChange(of: box) { _, box in
            guard let box, let onGlass else { return }
            let rect = CGRect(x: stage.px(box.left), y: stage.px(box.top), width: stage.px(box.width), height: stage.px(box.height))
            onGlass(HintOutline(caret: caret.map { HintCaret(side: $0.side, at: stage.px($0.at)) }, tip: stage.px(HintSize.caret / 2)).path(in: rect))
        }
        .onChange(of: box != nil, initial: true) { _, placed in
            guard placed, !popped else { return }
            popped = true
            if !reduced { landedAt = .now }
        }
    }
}

/// Where a hint's bubble grows from (`FirstUseHint.kt · hintTip`): its caret's tip in its [box] (stage px), its centre without a caret.
enum HintBubble {
    static func tip(caret: HintCaret?, box: HintBox?) -> UnitPoint {
        guard let caret, let box, box.width > 0, box.height > 0 else { return .center }
        switch caret.side {
        case .down: return UnitPoint(x: min(max(caret.at / box.width, 0), 1), y: 1)
        case .start: return UnitPoint(x: 0, y: min(max(caret.at / box.height, 0), 1))
        }
    }
}
