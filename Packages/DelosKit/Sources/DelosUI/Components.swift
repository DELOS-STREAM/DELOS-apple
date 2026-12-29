import SwiftUI
import Observation

/// The DELOS mark: a ring in the main color with a small moon in the secondary color at its top right
/// (`LogoMark` in DELOS for Android). [size] in stage pixels.
struct LogoMark: View {
    var size: Double = 40
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let k = stage.px(size) / 40
        // The moon's center sits on the ring's top right and reaches past the mark's box: drawn as views, not in a
        // Canvas, so nothing clips it (in a Canvas half of the moon was cut off)
        let moon = CGPoint(x: stage.px(size) - 1.5 * k, y: 7.5 * k)
        Circle()
            .strokeBorder(colors.accent.color, lineWidth: 3 * k)
            .frame(width: stage.px(size), height: stage.px(size))
            .overlay(alignment: .topLeading) {
                ZStack {
                    Circle().fill(colors.accent2.opacity(0.35).color).frame(width: 18 * k, height: 18 * k)
                    Circle().fill(colors.accent2.color).frame(width: 11 * k, height: 11 * k)
                }
                .position(moon)
            }
    }
}

/// The mark and the wordmark at the top left of the status bar.
struct Brand: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(18)) {
            LogoMark()
            Wordmark()
        }
    }
}

/// "DELOS" beside the mark.
struct Wordmark: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(verbatim: "DELOS")
            .font(DelosFonts.unbounded(stage.tpx(26)))
            .tracking(stage.tpx(26) * 0.14)
            .foregroundStyle(colors.text.color)
            .backdropInk()
    }
}

/// A headline with an optional line under it (`.h1` and `.sub` of the prototype).
struct Heading: View {
    let title: String
    var sub: String?
    /// The start screen's smaller greeting (44, compact 42; Android `Controls.kt · Heading(small = true)`, owner 2026-12-06 and
    /// 2026-12-14).
    var small = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(spacing: stage.px(14)) {
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(size)))
                .tracking(-stage.tpx(size) * 0.01)
                .foregroundStyle(colors.text.color)
                .backdropInk()
                .accessibilityAddTraits(.isHeader)
                .duoTravel("heading", wraps: true, anchor: .top)
            if let sub {
                Text(sub)
                    .font(DelosFonts.figtree(stage.tpx(26)))
                    .foregroundStyle(colors.text2.color)
                    .lineSpacing(stage.tpx(26) * 0.4)
                    .backdropInk()
                    .duoTravel("heading-sub", wraps: true, anchor: .top)
                    .frame(maxWidth: stage.px(stage.compact ? stage.width - (stage.duo == nil ? 144 : stage.safe.trailing + 2 * Duo.margin) : 1000))
            }
        }
        .multilineTextAlignment(.center)
    }

    private var size: Double { small ? (stage.compact ? 42 : 44) : (stage.compact ? 48 : 64) }
}

/// A round item with an icon, a label and a status line (`CircleItem` in DELOS for Android): 220 stage pixels wide
/// when [big], 176 otherwise, or [diameter]; [width] is a fixed width of the item (a grid's cell), else 220. The focused
/// circle grows by 16 %, gets a ring in the main color 5 px outside it and a glow. [avatar] fills the circle with the
/// avatar's colors and illustration; [selected] adds the check badge on its edge and lights the label like the focus.
/// A device's state in one line over its model (``CircleItem``; `Controls.kt · CircleStatus`): its glyph ([dot]: a filled dot instead), its [text] and,
/// for a warning, its own [color].
struct CircleStatus: Equatable {
    let text: String
    var icon: String?
    var filled = false
    var dot: RGBA?
    var color: RGBA?
}

private struct CircleStatusLine: View {
    let status: CircleStatus
    @Environment(\.delosColors) private var theme
    @Environment(\.stage) private var stage

    var body: some View {
        let ink = status.color ?? theme.onBackdrop.text3
        HStack(spacing: stage.px(8)) {
            if let dot = status.dot {
                Circle().fill(dot.color).frame(width: stage.px(12), height: stage.px(12))
            } else if let icon = status.icon {
                SymbolView(symbol: icon, size: 24, color: ink, filled: status.filled)
            }
            Text(status.text).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(ink.color).backdropInk().lineLimit(1)
        }
    }
}

struct CircleItem: View {
    let icon: String
    let label: String
    /// Its name among what travels between iPhone Duo's layouts where its [label] may be another one's too (two PCs of one name).
    var element: String?
    var meta: String?
    /// A dot before the status line (an online PC's green).
    var metaDot: RGBA?
    var big = true
    var avatar: Avatar?
    var selected = false
    /// The online pulse ring (`.online-ring`): a PC that is ready to be paired.
    var pulse = false
    var diameter: Double?
    var width: Double?
    /// The gap between the circle and its label, stage pixels (a compact stage's: the focused ring's reach and more).
    var labelGap: Double?
    /// The label and the status line stand start-aligned beside the circle instead of under it (the start screen's variants,
    /// ``StartFit``); the circle is [diameter] across and its icon and badge scale with it (Android `CircleItem(beside, scale)`).
    var beside = false
    /// The factor of the circle, its icon, badge and spacing (the item's width and its labels keep their size); nil: 1 (Android
    /// `CircleItem(scale)`; the start screen gives its fit's circle).
    var scale: Double?
    /// The label's size, for a grid whose places are narrower than an item's own width (the avatars in iPhone Duo's panel).
    var labelSize = CircleItemText.size
    /// How far a label no word of which fits [width] may reach past it in all (a long word in a row of narrow items).
    var spill = 0.0
    /// A list whose [meta] is a sentence: it is shown whole, up to three lines, under the circle with [metaDot] before its first word (Android
    /// `CircleItem(sentence)`).
    var sentence = false
    /// The label takes its second line on a compact stage too, where a long language would lose its end (Devices, Pair a PC).
    var wholeLabel = false
    /// Its state over [meta].
    var status: CircleStatus?
    /// How strong its glyph is: a device that sleeps or is off differs from one that is on.
    var iconAlpha = 1.0
    /// What fills the circle in place of the glass and the icon, and what stands in place of the label and its line (Android `CircleItem(face, text)`).
    var face: AnyView?
    var text: AnyView?
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.pressed) private var pressed
    @Environment(\.glideRing) private var glide
    @Environment(\.duoLeaves) private var leaves

    private var name: String { element ?? label }

    var body: some View {
        let k = scale ?? 1
        let side = diameter ?? (big ? CircleRowLayout.bigCircle : CircleRowLayout.circle) * k
        let iconSize = (big ? 96.0 : 76.0) * k
        let lit = focused || selected
        if beside {
            HStack(alignment: .center, spacing: stage.px(CircleRowLayout.labelGap(side))) {
                circle(side: side, iconSize: iconSize, badgeScale: k)
                // The focused circle's label slides right for the grown ring's air, in step with the circle's growth (the focus
                // duration with the ease-out, never the spring's overshoot; reduced motion: at once); only its label moves
                texts(CircleItemText(label: label, meta: meta, metaDot: metaDot, big: big, beside: true, lit: lit, focused: focused, sentence: sentence, status: status))
                    .edgeDissolvePart()
                    .duoTravel("label-\(name)", wraps: true, pair: "circle-\(name)")
                    .labelSlide(focused, distance: CircleRowLayout.labelSlide, axis: .horizontal)
            }
            .animation(.focusScale(pressed: pressed, reduced: reduceMotion), value: CirclePress(focused: focused, pressed: pressed))
            .animation(reduceMotion ? .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000) : Motion.spring(Motion.pillPop), value: selected)
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            // The focused circle's ring stays off its own label: the label rests its reach and 16 px under the circle and the focused
            // one slides down by ``CircleRowLayout/labelSlide`` to the focus air (Android Controls.kt `CircleItem`, L11)
            let item = max(width ?? CircleRowLayout.itemWidth, side)
            let text = CircleItemText(label: label, meta: meta, metaDot: metaDot, big: big, beside: false, lit: lit, focused: focused, sentence: sentence, wholeLabel: wholeLabel, status: status,
                                       width: spill > 0 && CircleItemText.cuts([label], width: item, stage, size: labelSize) ? item + spill : item, size: labelSize)
            VStack(spacing: stage.px(labelGap ?? CircleRowLayout.labelGap(side))) {
                circle(side: side, iconSize: iconSize, badgeScale: k)
                texts(text).edgeDissolvePart().duoTravel("label-\(name)", wraps: true, pair: "circle-\(name)", anchor: .top).labelSlide(focused, distance: CircleRowLayout.labelSlide)
            }
            .frame(width: stage.px(item))
            .animation(.focusScale(pressed: pressed, reduced: reduceMotion), value: CirclePress(focused: focused, pressed: pressed))
            .animation(reduceMotion ? .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000) : Motion.spring(Motion.pillPop), value: selected)
            // The check badge: the default PC, the chosen avatar
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    @ViewBuilder private func texts(_ own: CircleItemText) -> some View { if let text { text } else { own } }

    private func circle(side: Double, iconSize: Double, badgeScale: Double) -> some View {
        ZStack {
            if let face {
                face.edgeDissolvePart()
            } else if let avatar {
                AvatarBadge(avatar: avatar, size: side, iconSize: iconSize).edgeDissolvePart()
            } else {
                // `glass(colors.surface2)` on Android: the surface token over a blurred background; here Liquid Glass with the one
                // light glass tint (owner, 2026-12-19: the token at its whole alpha covered the circles)
                DuoSurface {
                    GlassShape(Circle(), tint: colors.surface2)
                        .overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                        .background { RestShadow(focused: focused) }
                }
                SymbolView(symbol: icon, size: iconSize, color: colors.text.opacity(colors.text.alpha * iconAlpha), filled: focused).edgeDissolvePart()
            }
        }
        .frame(width: stage.px(side), height: stage.px(side))
        .background {
            // Its old look on iPhone Duo's way to another layout is a picture without the row's ring
            if glide == nil || leaves != nil {
                // Ring: 5 px wide, 5 px outside the circle, the gap in the background color
                ZStack {
                    Circle().strokeBorder(colors.bg.color, lineWidth: stage.px(5)).padding(-stage.px(5))
                    Circle().strokeBorder(colors.accent.color, lineWidth: stage.px(5)).padding(-stage.px(10))
                }
                .opacity(focused ? 1 : 0)
            }
        }
        .background { if pulse, !LightLook.on { PulseRing(side: side) } }
        // The glow of a round element, `FocusGlow(26, 70, -16)`: centered on the circle, not moved down
        .background {
            DuoSized(rest: CGSize(width: stage.px(side), height: stage.px(side))) { size in
                GlowDisc(radius: size.width / 2, spread: -stage.px(16), blur: stage.px(70), color: colors.glow)
            }
            .opacity(focused ? 1 : 0)
        }
        .animation(.focusRing(focused: focused), value: focused)
        .overlay(alignment: .topLeading) { if selected { checkBadge(side: side, scale: badgeScale) } }
        .scaleEffect(focusScale(focused: focused, pressed: pressed, focus: 1.16))
        .zIndex(focused ? 1 : 0)
        // One ring glides between the circles of a row (`GlideRingHost`); a lone circle draws its own. The target is the
        // circle's layout box: a view outside the scale, as a geometry reading inside it would include the growth
        .background { DuoSurface { Color.clear.glideTarget(focused: focused) } }
        // An avatar grows with its circle, an icon by its own size
        .duoTravel("circle-\(name)", size: avatar == nil ? iconSize : side, anchor: .center)
    }

    /// `.circle::before`: a 52 px circle in the secondary color with a check, centered on the circle's edge at the top
    /// right (45°), above the focus ring. It pops in when the circle becomes the selected one.
    private func checkBadge(side: Double, scale: Double) -> some View {
        let edge = side / 2 * (1 - 0.70710677)
        let badge = 52.0 * scale
        return ZStack {
            Circle().fill(colors.progress.color)
            SymbolView(symbol: Symbols.check, size: 26 * scale, color: colors.onAccent2)
        }
        .frame(width: stage.px(badge), height: stage.px(badge))
        .edgeDissolvePart()
        .duoKeepsSize(avatar != nil)
        .offset(x: stage.px(side - edge - badge / 2), y: stage.px(edge - badge / 2))
        .transition(reduceMotion ? .opacity : .scale(scale: Motion.popFromPill).combined(with: .opacity))
    }
}

/// A ``CircleItem``'s label and status line ([meta] with its [metaDot]; Android `CircleItemText`): under the circle, centred in
/// the item's [width] (stage px), or [beside] it, start-aligned and at most ``CircleRowLayout/besideText`` wide. [lit]: focused or
/// selected. A full-size label breaks at spaces and after hyphens only (``LabelWrap``). Also measured as it is drawn by the start
/// screen's fit (``StartFit``).
///
/// On a bright moving background (``DelosColors/backdropStrength``) a quiet label keeps its full strength and is told from the lit one by its
/// colour, and the labels of a row stand on one line, the selected one too, until one is focused.
struct CircleItemText: View {
    let label: String
    var meta: String?
    var metaDot: RGBA?
    var big = true
    var beside = false
    var lit = false
    var focused = false
    /// ``CircleItem/sentence``.
    var sentence = false
    /// ``CircleItem/wholeLabel``.
    var wholeLabel = false
    var status: CircleStatus?
    var width: Double = CircleRowLayout.itemWidth
    static let size = 28.0
    var size = size
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var theme
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion

    private var colors: DelosColors { theme.onBackdrop }
    /// How far the label has come down to its lit place, 0 to 1.
    private var settled: Double {
        let lit = lit ? 1.0 : 0, slide = focused ? 1.0 : 0
        return lit + (slide - lit) * colors.backdropStrength
    }

    var body: some View {
        if beside {
            CappedWidth(max: stage.px(CircleRowLayout.besideText)) {
                VStack(alignment: .leading, spacing: stage.px(8)) {
                    labelText(wrapped: CircleRowLayout.besideText).multilineTextAlignment(.leading).lineLimit(CircleRowLayout.labelLines)
                        .truncationMode(.tail)
                    if let status {
                        // The state and the model are one block, as they are under a circle
                        VStack(alignment: .leading, spacing: 0) {
                            CircleStatusLine(status: status)
                            if let meta { modelText(meta) }
                        }
                    } else if let meta {
                        // A sentence's dot stands on its first line's middle
                        HStack(alignment: sentence ? .top : .center, spacing: stage.px(8)) {
                            if let metaDot {
                                Circle().fill(metaDot.color).frame(width: stage.px(12), height: stage.px(12)).padding(.top, sentence ? stage.px(Self.dotTop(stage)) : 0)
                            }
                            Text(meta)
                                .font(DelosFonts.figtree(stage.tpx(22)))
                                .foregroundStyle(colors.text3.color)
                                .backdropInk()
                                .multilineTextAlignment(.leading)
                                .lineLimit(sentence ? 3 : 2).truncationMode(.tail)
                                .fixedSize(horizontal: false, vertical: sentence)
                        }
                    }
                }
            }
        } else {
            VStack(spacing: stage.px(8)) {
                // Full size: two lines of the item's width broken at spaces and hyphens only, an ellipsis where even they are too
                // short (Android CircleItemText)
                let oneLine = stage.compact && duo == nil && !wholeLabel
                labelText(wrapped: oneLine ? nil : width).multilineTextAlignment(.center)
                    .lineLimit(oneLine ? 1 : CircleRowLayout.labelLines).truncationMode(.tail)
                if let status {
                    // A little into the gap on both sides before the state is cut
                    VStack(spacing: 0) {
                        CircleStatusLine(status: status).frame(maxWidth: stage.px(width + Self.statusSpill)).fixedSize(horizontal: true, vertical: false)
                        if let meta { modelText(meta) }
                    }
                    .frame(width: stage.px(width))
                } else if let meta, sentence {
                    sentenceText(meta)
                } else if let meta, breaks(meta) {
                    // Its dot stays with the first part, however wide the others are
                    let parts = meta.components(separatedBy: " · ")
                    VStack(spacing: 0) {
                        HStack(spacing: stage.px(8)) {
                            if let metaDot { Circle().fill(metaDot.color).frame(width: stage.px(12), height: stage.px(12)) }
                            Text(parts[0])
                        }
                        Text(parts.dropFirst().joined(separator: "\n")).lineLimit(2)
                    }
                    .font(DelosFonts.figtree(stage.tpx(22)))
                    .foregroundStyle(colors.text3.color)
                    .backdropInk()
                    .multilineTextAlignment(.center)
                } else if let meta {
                    HStack(alignment: .top, spacing: stage.px(8)) {
                        // On the first line's middle, also when two lines are reserved
                        if let metaDot { Circle().fill(metaDot.color).frame(width: stage.px(12), height: stage.px(12)).padding(.top, stage.px(Self.dotTop(stage))) }
                        Text(meta)
                            .font(DelosFonts.figtree(stage.tpx(22)))
                            .foregroundStyle(colors.text3.color)
                            .backdropInk()
                            .multilineTextAlignment(.center)
                            // A big circle's meta always takes two lines, so the start screen's sides stand level (#179)
                            .lineLimit(2, reservesSpace: big)
                    }
                }
            }
        }
    }

    static let statusSpill = 28.0

    private func modelText(_ meta: String) -> some View {
        Text(meta).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text3.color).backdropInk().lineLimit(1).truncationMode(.tail)
    }

    /// [meta] whole, up to three lines, its dot a part of the first one (Android `CircleItemText(sentence)`). A big circle's keeps the room of two.
    private func sentenceText(_ meta: String) -> some View {
        ZStack(alignment: .top) {
            if big { Text(verbatim: " ").lineLimit(2, reservesSpace: true).accessibilityHidden(true) }
            Text("\(dotText)\(Text(meta))").lineLimit(3).truncationMode(.tail).fixedSize(horizontal: false, vertical: true).accessibilityLabel(meta)
        }
        .font(DelosFonts.figtree(stage.tpx(22)))
        .foregroundStyle(colors.text3.color)
        .backdropInk()
        .multilineTextAlignment(.center)
    }

    /// The dot, 12 px across with 8 px after it, on the letters' middle.
    private var dotText: Text {
        guard let metaDot else { return Text(verbatim: "") }
        let side = stage.px(12), font = DelosFonts.figtreeFont(stage.tpx(22))
        let dot = Image(size: CGSize(width: stage.px(20), height: side)) { context in
            context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: side, height: side)), with: .color(metaDot.color))
        }
        return Text(dot).baselineOffset((CTFontGetAscent(font) - CTFontGetDescent(font) - side) / 2)
    }

    /// Whether [meta] breaks at its dots (``DotLines``): on the unfolded iPhone Duo and in its closed one's narrow places, where one line has no room for it.
    private func breaks(_ meta: String) -> Bool {
        guard let duo, duo.unfolded || width < CircleRowLayout.itemWidth, meta.contains(" · ") else { return false }
        return LabelWrap.figtreeWidth(meta, size: stage.tpx(22), weight: 400) + (metaDot == nil ? 0 : stage.px(20)) > stage.px(width)
    }

    /// From the status line's top to its dot (stage px), on the first line's middle: 6 with the text at its own size, lower by half of what
    /// the line grows where the stage's smallest text is larger (Apple TV).
    static func dotTop(_ stage: Stage) -> Double { 6 + (stage.textStagePx(22) - 22) * 1.2 / 2 }

    /// Whether one of [labels] does not fit its lines in [width].
    static func cuts(_ labels: [String], width: Double, _ stage: Stage, size: Double = size) -> Bool {
        let size = stage.tpx(size)
        return labels.contains { label in
            LabelWrap.lines(label, width: stage.px(width), maxLines: CircleRowLayout.labelLines) { LabelWrap.figtreeWidth($0, size: size, weight: 600) }
                .contains { $0.hasSuffix(LabelWrap.ellipsis) }
        }
    }

    /// The label, broken into its lines [wrapped] stage px wide (``LabelWrap``, one line per `\n`), or as it is (nil).
    private func labelText(wrapped: Double?) -> some View {
        let size = stage.tpx(size)
        let shown = wrapped.map { width in
            LabelWrap.lines(label, width: stage.px(width), maxLines: CircleRowLayout.labelLines) {
                LabelWrap.figtreeWidth($0, size: size, weight: 600)
            }.joined(separator: "\n")
        } ?? label
        return Text(shown)
            .font(DelosFonts.figtree(size, .semibold))
            // Its lines fit by measure; a rounding difference must not break one of them again inside a word
            .fixedSize(horizontal: wrapped != nil, vertical: false)
            .foregroundStyle((lit ? colors.text : colors.text.mixed(colors.text2, colors.backdropStrength)).color)
            .backdropInk()
            .opacity(lit ? 1 : 0.55 + 0.45 * colors.backdropStrength)
            .offset(y: -stage.px(6) * (1 - settled))
            // `lit`: 420 ms ease-out, not the focus spring
            .animation(reduceMotion ? nil : Motion.out(Motion.focus), value: lit)
    }
}

/// Offers its content at most [max] points across, so a text wraps there and the content is as wide as it needs up to that
/// (Compose's `widthIn(max)`; SwiftUI's `frame(maxWidth:)` passes an unbounded proposal on, so the text would not wrap in a row
/// that scrolls).
struct CappedWidth: Layout {
    let max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Swift.min(proposal.width ?? .infinity, max)
        return subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // A hair more than its own width: rounded to the pixels of the screen that can be a little less than the text takes on one line
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: Swift.min(bounds.width + 1, Swift.max(max, bounds.width)), height: bounds.height))
    }
}

/// `.online-ring` (`pulse` of Android's `CircleItem`): a 2 px ring in the secondary color, 16 px outside the circle, that grows
/// from .92 to 1.25 of its size while it fades out, every 2.4 s (ease-out).
private struct PulseRing: View {
    let side: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// Played by Core Animation (``PulseOutline``): the same ring at every phase, in a frame of its largest size.
    var body: some View {
        let stage = stage
        let largest = stage.px((side + 32) * 1.25)
        return PulseOutline(shape: { wave, size in
            let diameter = stage.px((side + 32) * (0.92 + 0.33 * wave))
            let rect = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)
            return (Circle().inset(by: stage.px(2) / 2).path(in: rect), 0.7 * (1 - wave))
        }, color: colors.accent2, lineWidth: stage.px(2))
        .frame(width: largest, height: largest)
        .allowsHitTesting(false)
    }
}

private struct CirclePress: Equatable {
    let focused: Bool
    let pressed: Bool
}

/// The selector pill of a stacked settings row (Android Rows.kt:684 `SelectorPill`, owner 2026-12-19): the whole width under the name,
/// ``RowValueFit/pillHeight`` high, a faint fill and the line colour at rest, a brighter fill and an accent2 edge on the focused row (the
/// row's focus animation cross-fades them). A choice puts its arrows at the pill's ends (``ChoiceValue`` `spread`); a slider's track
/// fills it, its number at the end.
struct SelectorPill<Content: View>: View {
    let focused: Bool
    /// The pill's name among what travels between iPhone Duo's layouts; its content travels by itself.
    var element: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let row = HStack(spacing: stage.px(RowValueFit.valueGap)) { content() }
            .padding(.horizontal, stage.px(RowValueFit.pillPadding))
            .frame(maxWidth: .infinity)
            .frame(height: stage.px(RowValueFit.pillHeight))
        if let element {
            row.background { DuoSurface { fill.overlay(edge) }.duoTravel(element) }
        } else {
            row.background(fill).overlay(edge)
        }
    }

    private var fill: some View { Capsule().fill(colors.text.opacity(focused ? RowValueFit.pillFillFocused : RowValueFit.pillFill).color) }
    private var edge: some View { Capsule().strokeBorder((focused ? colors.accent2.opacity(RowValueFit.pillEdgeFocused) : colors.line).color, lineWidth: stage.px(1)) }
}

/// The value of a choice between its two chevrons (`valueSlide` and `chevronBump` of DELOS for Android): when the
/// selection steps to [index] the new value fades in sliding ``Motion/valueSlideDistance`` stage pixels from the side the
/// step came from (300 ms), and the chevron that was pressed nudges ``Motion/chevronBumpDistance`` toward it (320 ms).
/// The direction is the sign of the step; a step from the last to the first of [count] (or back) is the wrap and counts
/// the other way. Reduced motion: the value only fades, nothing moves.
struct ChoiceValue<Value: View>: View {
    let index: Int
    let count: Int
    let arrows: RGBA
    /// A touch on an arrow (-1 left, +1 right) steps the choice by itself; nil: the arrows are only drawn.
    var onStep: ((Int) -> Void)? = nil
    /// In a stacked row's ``SelectorPill``: the arrows at the pill's ends and the value centred between them (Android Rows.kt `RowValueView`,
    /// `pill`); else the arrows hug the value.
    var spread = false
    /// The value's name among what travels between iPhone Duo's layouts; its arrows travel beside it.
    var element: String?
    @ViewBuilder let value: () -> Value
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    /// The step count triggers the animations; the direction of the last one is read while they run.
    @State private var steps = 0
    @State private var direction = 0

    /// -1 / 1 for a step of the selection from [old] to [new] among [count] values (the wrap is a step of one); 0: none.
    static func direction(from old: Int, to new: Int, count: Int) -> Int {
        guard old != new else { return 0 }
        if count > 2, abs(new - old) == count - 1 { return new < old ? 1 : -1 }
        return new > old ? 1 : -1
    }

    var body: some View {
        // Read here: the animators' closures are not on the main actor
        let slide = reduceMotion ? 0 : Double(direction) * stage.px(Motion.valueSlideDistance)
        HStack(spacing: stage.px(RowValueFit.valueGap)) {
            chevron(Symbols.chevronLeft, side: -1)
            if spread { Spacer(minLength: 0) }
            value().duoTravel(element, size: DuoSettings.valueSize, wraps: true, anchor: .center).modifier(ValueSlide(steps: steps, slide: slide))
            if spread { Spacer(minLength: 0) }
            chevron(Symbols.chevronRight, side: 1)
                .offset(x: spread ? 0 : stage.px(9))
        }
        .onChange(of: index) { old, new in
            direction = Self.direction(from: old, to: new, count: count)
            steps += 1
        }
    }

    private func chevron(_ symbol: String, side: Int) -> some View {
        let nudge = reduceMotion || direction != side ? 0 : Double(side) * stage.px(Motion.chevronBumpDistance)
        let arrow = SymbolView(symbol: symbol, size: 30, color: arrows).modifier(ChevronBump(steps: steps, nudge: nudge))
        return tappable(arrow, side: side).duoTravel(element.map { "\($0)-arrow\(side)" })
    }

    /// The arrow takes its own tap with a hit area of about 44 points around the symbol (it does not change the layout).
    @ViewBuilder private func tappable(_ arrow: some View, side: Int) -> some View {
        #if os(tvOS)
        arrow
        #else
        if let onStep {
            arrow
                .padding(stage.px(36))
                .contentShape(Rectangle())
                .pressTap { onStep(side) }
                .padding(-stage.px(36))
        } else {
            arrow
        }
        #endif
    }
}

/// The new value fades in over ``Motion/valueSlide`` ms, from [slide] points to the side it came from.
private struct ValueSlide: ViewModifier {
    let steps: Int
    let slide: Double

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: steps) { view, progress in
            view.opacity(progress).offset(x: slide * (1 - progress))
        } keyframes: { _ in
            KeyframeTrack { CubicKeyframe(0, duration: 0.001); CubicKeyframe(1, duration: Motion.valueSlide / 1000, startVelocity: 7) }
        }
    }
}

/// The chevron nudges [nudge] points and back in ``Motion/chevronBump`` ms (40 % out, 60 % back).
private struct ChevronBump: ViewModifier {
    let steps: Int
    let nudge: Double

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: steps) { view, bump in
            view.offset(x: nudge * bump)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(1, duration: Motion.chevronBump * 0.4 / 1000)
                CubicKeyframe(0, duration: Motion.chevronBump * 0.6 / 1000)
            }
        }
    }
}
