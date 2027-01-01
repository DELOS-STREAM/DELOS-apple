import DelosData
import DelosInput
import ImageIO
import SwiftUI

// MARK: Focus ring

/// The overview's one focus ring (the prototype's `.ring`): a gold rounded outline with a glow that glides between the
/// focused elements (560 ms, `--ease-glide`), drawn over the page so it scrolls with it. Elements mark themselves with
/// ``View/overviewRingTarget(focused:corner:pad:scale:)``. Hidden for touch, whose focus is not shown.
///
/// The ring stands on the focused element's live bounds ([target], updated without animation when its row scrolls) plus
/// a carry that runs out on the glide curve (``RingGlide``): a row that scrolls while the ring glides takes the ring
/// along instead of restarting or fighting the glide, and at rest the ring is exactly on the element. The glide is
/// computed from the time in the draw (``OverviewRingHost``'s timeline): nothing is written per frame.
@MainActor
@Observable
final class OverviewRing {
    nonisolated static let space = "overview-page"
    struct Target: Equatable {
        var frame: CGRect
        var corner: Double
    }
    /// Where the focused element's ring stands at rest.
    private(set) var target: Target?
    private(set) var glide = RingGlide()
    /// What the ring's corner still differs from the target's by when the glide starts.
    private(set) var cornerCarry = 0.0
    /// How often it glided on to another element: its drops rush each time (``FocusBorder/key``).
    private(set) var moves = 0
    /// A glide is running: the host's timeline draws every frame until it is over.
    private(set) var gliding = false
    private(set) var alpha = 0.0
    /// How much of the focused element is seen while it travels between iPhone Duo's layouts.
    private(set) var share = 1.0
    @ObservationIgnored private var holder: AnyHashable?
    @ObservationIgnored private var glides = 0
    @ObservationIgnored var reduced = false

    static let duration = Motion.ring / 1000

    /// Where the ring is drawn at [time] (seconds since the reference date).
    func shown(at time: Double) -> Target? {
        guard let target else { return nil }
        guard gliding else { return target }
        return Target(frame: glide.rect(on: target.frame, at: time), corner: target.corner + cornerCarry * glide.rest(at: time))
    }

    func focus(_ key: AnyHashable, _ next: Target) {
        holder = key
        guard next.frame != .zero else { return }
        let now = Date.timeIntervalSinceReferenceDate
        if alpha > 0, !reduced, let from = shown(at: now), from != next {
            // From where the ring is drawn now (mid-glide too) to the new element
            glide = RingGlide(from: from.frame, to: next.frame, at: now, duration: Self.duration)
            cornerCarry = from.corner - next.corner
            gliding = true
            moves += 1
            glides += 1
            let glide = glides
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.duration))
                if glides == glide { gliding = false }
            }
        } else {
            glide = RingGlide()
            cornerCarry = 0
            gliding = false
        }
        target = next
        // An element of iPhone Duo that comes here from another part of the screen brings its ring
        withAnimation(DuoTravel.shared.travelling ? nil : .easeOut(duration: 0.2)) { alpha = 1 }
    }

    /// The focused element moved (its row scrolled): the ring stays on it, the glide runs on.
    func moved(_ key: AnyHashable, _ next: Target) {
        guard holder == key, next.frame != .zero, next != target else { return }
        if target == nil || alpha == 0 { focus(key, next); return }
        target = next
    }

    func fades(_ key: AnyHashable, to share: Double) {
        if holder == key { self.share = share }
    }

    func blur(_ key: AnyHashable) {
        guard holder == key else { return }
        holder = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            guard holder == nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { alpha = 0 }
        }
    }

    func hide(animated: Bool = true) {
        holder = nil
        withAnimation(animated ? .easeOut(duration: 0.2) : nil) { alpha = 0 }
    }
}

extension EnvironmentValues {
    @Entry var overviewRing: OverviewRing?
}

private struct OverviewRingTarget: ViewModifier {
    let focused: Bool
    let corner: Double
    let pad: Double
    let scale: Double
    @Environment(\.overviewRing) private var ring
    @Environment(\.stage) private var stage
    @Environment(\.duoTrip) private var trip
    @State private var key = UUID()
    @State private var frame = CGRect.zero

    private func target(_ frame: CGRect) -> OverviewRing.Target {
        // The element as it shows focused (grown about its middle), the ring [pad] outside it
        let grown = frame.insetBy(dx: -frame.width * (scale - 1) / 2, dy: -frame.height * (scale - 1) / 2)
        let p = stage.px(pad)
        return .init(frame: grown.insetBy(dx: -p, dy: -p), corner: stage.px(corner * scale + pad))
    }

    func body(content: Content) -> some View {
        content
            // As large as the element is while it travels between two layouts of iPhone Duo
            .background {
                DuoSurface {
                    Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: { now in
                        frame = now
                        if focused { ring?.moved(key, target(now)) }
                    }
                }
            }
            .onChange(of: focused, initial: true) { _, now in
                if now { ring?.focus(key, target(frame)) } else { ring?.blur(key) }
            }
            .onChange(of: focused ? trip?.opacity ?? 1 : nil, initial: true) { _, now in if let now { ring?.fades(key, to: now) } }
            .onDisappear { ring?.blur(key) }
    }
}

extension View {
    /// Marks an overview element the ring goes to while it is [focused]: [corner] its corner radius, [pad] how far outside
    /// it the ring stands, [scale] its focus scale (stage pixels). Put it outside the element's focus scale: the ring reads
    /// the layout bounds and grows them by [scale] itself (inside the scale the bounds grew with the spring, every frame of
    /// it a new target, and at rest the ring stood the growth too far out).
    func overviewRingTarget(focused: Bool, corner: Double, pad: Double = 0, scale: Double = 1) -> some View {
        modifier(OverviewRingTarget(focused: focused, corner: corner, pad: pad, scale: scale))
    }

    /// The host of an ``OverviewRing``: the ring is drawn over the content (`box-shadow: 0 0 0 4px accent, 0 0 34px -4px glow`).
    func overviewRingHost(_ ring: OverviewRing, hidden: Bool) -> some View {
        modifier(OverviewRingHost(ring: ring, hidden: hidden))
    }
}

private struct OverviewRingHost: ViewModifier {
    let ring: OverviewRing
    let hidden: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        ring.reduced = reduced
        return content
            .coordinateSpace(name: OverviewRing.space)
            .environment(\.overviewRing, ring)
            .overlay {
                if ring.target != nil, ring.alpha > 0, !hidden {
                    // One layer as large as the page: only its path changes while the ring glides, nothing is laid out
                    TimelineView(.animation(paused: !ring.gliding)) { context in
                        if let shown = ring.shown(at: context.date.timeIntervalSinceReferenceDate) {
                            let width = stage.px(OverviewSpacing.ring)
                            GlowingBorder(corner: shown.corner + width, band: OverviewSpacing.ring, glow: 15, key: ring.moves)
                                .frame(width: shown.frame.width + 2 * width, height: shown.frame.height + 2 * width)
                                .position(x: shown.frame.midX, y: shown.frame.midY)
                        }
                    }
                    .opacity(ring.alpha * ring.share)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}


// MARK: Count-up and rings

/// A number that counts up when its value changes (animated in the draw phase: only the text is redrawn).
struct CountUpText: View, Animatable {
    var value: Double
    let decimals: Int
    let font: Font
    let color: Color

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(value.formatted(.number.precision(.fractionLength(decimals))))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// The rating ring (`.rring`): once [active] (after [delay] ms), the ring's clock runs linearly over
/// ``OverviewMotion/ratingRun`` ms. The arc follows ``OverviewMotion/ratingFill(ms:)``: it fills past the rating by
/// about 7.3 % at most and settles back without a second bounce; the number counts up to the rating with a plain
/// ease-out (``OverviewMotion/ratingNumber(ms:)``), never past it; both grow from 92 % with the arc. Reduced motion
/// fades them in at their values over 280 ms. Without a rating a dash in an empty track. The clock is read in the
/// drawing only (the arc's path, the scale's transform, the number's text).
struct RatingRing: View {
    let value: Double?
    let size: Double
    let color: RGBA
    let active: Bool
    var delay = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.duo) private var duo

    var body: some View {
        let side = stage.px(size), line = stage.px(8)
        // White under the light theme's backdrop would not show
        let ink = duo?.unfolded == true && !colors.dark ? colors.text.color : .white
        let clock = active || reduced ? OverviewMotion.ratingRun : 0
        let run: Animation? = reduced ? nil : .linear(duration: OverviewMotion.ratingRun / 1000).delay(delay / 1000)
        ZStack {
            Circle().inset(by: line / 2).stroke(ink.opacity(0.1), lineWidth: line)
            if let value {
                ZStack {
                    RingArc(target: value, clock: clock, inset: line / 2)
                        .stroke(color.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    RingNumber(target: value, clock: clock, font: DelosFonts.unbounded(stage.tpx(size * 0.3), .bold), color: colors.text.color)
                }
                .modifier(RingScale(clock: clock))
                .animation(run, value: active)
                .animation(reduced ? OverviewMotion.reducedFade : nil) { $0.opacity(reduced && !active ? 0 : 1) }
            } else {
                Text("—").font(DelosFonts.unbounded(stage.tpx(size * 0.2), .bold)).foregroundStyle(colors.text3.color)
            }
        }
        .frame(width: side, height: side)
    }
}

/// The ring's arc from the top, clockwise, to the rating times ``OverviewMotion/ratingFill(ms:)`` (at most the full ring).
private struct RingArc: Shape {
    let target: Double
    var clock: Double
    let inset: Double

    nonisolated var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let fill = min(1, target / 100 * OverviewMotion.ratingFill(ms: clock))
        let box = rect.insetBy(dx: inset, dy: inset)
        var path = Path()
        guard fill > 0 else { return path }
        path.addArc(center: CGPoint(x: box.midX, y: box.midY), radius: min(box.width, box.height) / 2,
                    startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fill), clockwise: false)
        return path
    }
}

/// The ring and its number grow from ``OverviewMotion/ratingFrom`` with the ring's fill.
private struct RingScale: GeometryEffect {
    var clock: Double

    nonisolated var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = Motion.lerp(OverviewMotion.ratingFrom, 1, OverviewMotion.ratingFill(ms: clock))
        let shift = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
        return ProjectionTransform(shift.scaledBy(x: scale, y: scale).translatedBy(x: -size.width / 2, y: -size.height / 2))
    }
}

/// The ring's number: the rating times its ease-out count, rounded (it never passes the rating).
private struct RingNumber: View, Animatable {
    let target: Double
    var clock: Double
    let font: Font
    let color: Color

    nonisolated var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    var body: some View {
        Text((target * OverviewMotion.ratingNumber(ms: clock)).rounded().formatted(.number.precision(.fractionLength(0))))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// A chip's spring pop (``OverviewMotion/chipSpring``): it grows from 90 % once [active], after [delay] ms; reduced
/// motion keeps it still.
struct ChipPop: ViewModifier {
    let active: Bool
    var delay = 0.0
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        content.animation(reduced || DuoTravel.shared.travelling ? nil : OverviewMotion.chipSpring.delay(delay / 1000)) {
            $0.scaleEffect(active || reduced ? 1 : OverviewMotion.chipFrom)
        }
    }
}

/// A thin bar that fills from its start to [value] percent (`.rbar`), with the ratings' timing.
struct FillBar: View {
    let value: Int
    let active: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        Capsule().fill((colors.dark ? Color.white : colors.text.color).opacity(0.1))
            .overlay(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [colors.accent.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                    .scaleEffect(x: active ? Double(value) / 100 : 0, anchor: .leading)
                    .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: OverviewMotion.ratings / 1000), value: active)
            }
            .frame(height: stage.px(10))
            .clipShape(Capsule())
    }
}

// MARK: Tags

/// A tag of the overview (`.tag`): an icon and a name in a faint glass pill; a genre's takes the game's hue. Inside an
/// ``OverviewCard`` (already glass) the pill is the flat tint, never a blur inside a blur.
struct OverviewTag: View {
    let icon: String?
    let label: String
    var genre = false
    var onCard = false
    /// A genre in a hue of its own, one of the cover's (`OverviewParts.kt · OverviewTag`); nil: the theme's second accent.
    var hue: Double?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let dark = colors.dark, own = hue.map { hsl($0, 80, dark ? 86 : 24) }, words = own ?? (genre ? colors.text : colors.text2)
        let fill = hue.map { hsl($0, 70, dark ? 34 : 50, dark ? 0.3 : 0.2) } ?? (genre ? colors.accent2.opacity(0.18) : RGBA(red: 1, green: 1, blue: 1, alpha: 0.06))
        let line = hue.map { hsl($0, 70, dark ? 55 : 40, 0.5) } ?? (genre ? colors.accent2.opacity(0.45) : colors.line)
        TagInk(words: words, rim: line, glass: fill, share: 1) { ink, rim in
            HStack(spacing: stage.px(8)) {
                if let icon { SymbolView(symbol: icon, size: 23, color: own != nil || genre || ink != words ? ink : colors.accent2Text) }
                Text(label).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(ink.color).lineLimit(1)
            }
            .padding(.horizontal, stage.px(16))
            .frame(height: stage.px(40))
            .background {
                let edge = Capsule().strokeBorder(rim.color, lineWidth: stage.px(1))
                if onCard { Capsule().fill(fill.color).overlay(edge) } else { GlassShape(Capsule(), tint: fill, role: .badge, share: 1).overlay(edge) }
            }
            .fixedSize()
        }
    }
}

/// An age rating badge with its organization and descriptors (`.age`): PEGI in its colors, ESRB white.
struct AgeBadge: View {
    let rating: GameDetails.AgeRating?
    /// The badge alone, its texts read out.
    var bare = false
    /// What stands under a rating without descriptors; nil: that it has none.
    var note: String?
    /// The badge and its texts as elements that travel between iPhone Duo's layouts, by this name.
    var element: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private var badgeColor: Color {
        guard let rating else { return Color.white.opacity(0.08) }
        if rating.organization != "PEGI" { return .white }
        switch rating.rating {
        case "3", "7": return Color(.sRGB, red: 0x74 / 255, green: 0xB7 / 255, blue: 0x2E / 255)
        case "12", "16": return Color(.sRGB, red: 0xF3 / 255, green: 0x92 / 255, blue: 0)
        default: return Color(.sRGB, red: 0xE0 / 255, green: 0x32 / 255, blue: 0x2B / 255)
        }
    }

    var body: some View {
        HStack(spacing: stage.px(12)) {
            Text(rating?.rating ?? "—")
                .font(rating == nil ? DelosFonts.figtree(stage.tpx(20)) : DelosFonts.unbounded(stage.tpx(22), .bold))
                .foregroundStyle(rating == nil ? colors.text3.color : rating?.organization == "PEGI" ? .white : Color(white: 0.07))
                .padding(.horizontal, stage.px(8))
                .frame(minWidth: stage.px(54), minHeight: stage.px(54))
                .background(RoundedRectangle(cornerRadius: stage.px(rating?.organization == "PEGI" || rating == nil ? 12 : 6)).fill(badgeColor))
                .duoTravel(element)
            if !bare {
                VStack(alignment: .leading, spacing: 0) {
                    Text(rating.map { "\($0.organization) \($0.rating)" } ?? L("overview_not_rated"))
                        .font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text.color)
                        .lineLimit(1).truncationMode(.tail)
                    // At most two lines in at most 520 px, as on Android (GameOverview.kt AgeRatingView): a long list of
                    // descriptors made the ratings row wider than a narrow window (iPhone Duo's outer display)
                    Text(rating.map { $0.descriptors.isEmpty ? note ?? L("overview_no_descriptors") : $0.descriptors.joined(separator: ", ") } ?? L("overview_no_age_rating"))
                        .font(DelosFonts.figtree(stage.tpx(17))).foregroundStyle(colors.text3.color)
                        .lineLimit(2).truncationMode(.tail)
                }
                .frame(maxWidth: stage.px(520), alignment: .leading)
                .duoTravel(element.map { "\($0)-text" })
            }
        }
        .modifier(RoundButtonLabel(round: bare, label: rating.map { "\($0.organization) \($0.rating)" } ?? L("overview_not_rated")))
        // Its own width, never more than the ratings row offers (RatingsFlow): the texts end in an ellipsis there
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The header's ratings row (the two rings and the age rating; Android OverviewParts.kt `OverviewRatingsFit`): the items in order,
/// ``gap`` apart, each at its own width; one that does not fit beside the ones before it starts a new line ``lineGap`` below, so
/// nothing is squeezed to the room that is left. An item wider than the whole line has a line of its own and its texts end in an
/// ellipsis.
enum OverviewRatingsFit {
    static let gap = 46.0
    static let lineGap = 24.0

    /// The items of each line, by their [widths] in a row [width] wide with [gap] between neighbours (all in one unit).
    static func lines(width: Double, widths: [Double], gap: Double = gap) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var used = 0.0
        for i in widths.indices {
            // A hair of tolerance: the flow is placed at the width it measured, and the sum of its items' widths may round past it
            if i > start && used + gap + widths[i] > width + 0.01 {
                lines.append(start..<i)
                start = i
                used = widths[i]
            } else {
                used = i == start ? widths[i] : used + gap + widths[i]
            }
        }
        if !widths.isEmpty { lines.append(start..<widths.count) }
        return lines
    }
}

/// Lays out the ratings in lines as ``OverviewRatingsFit/lines(width:widths:gap:)`` breaks them, each item centred on its
/// line's height and offered at most the line's width (Android `RatingsFlow`).
struct RatingsFlow: Layout {
    var gap: CGFloat
    var lineGap: CGFloat

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (sizes: [CGSize], lines: [Range<Int>], heights: [CGFloat]) {
        // Each item at its own (ideal) size, capped at the row: the same lines whatever width the flow is measured and then placed
        // at. Offered the row's width, an item measured differently in measuring and in placing, the flow counted one line and
        // drew two, and the age badge ran under Play (owner's Mac and iPad, 2026-12-16)
        let sizes = subviews.map { s -> CGSize in
            // Its height at that width: a text that wraps in its own cap (the age rating's) counts as one line without a width
            let ideal = s.sizeThatFits(.unspecified).width
            let own = width.isFinite ? min(ideal, width) : ideal
            return CGSize(width: own, height: s.sizeThatFits(ProposedViewSize(width: own, height: nil)).height)
        }
        let lines = OverviewRatingsFit.lines(width: Double(width), widths: sizes.map { Double($0.width) }, gap: Double(gap))
        let heights = lines.map { line in line.map { sizes[$0].height }.max() ?? 0 }
        return (sizes, lines, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let (sizes, lines, heights) = arrange(width, subviews)
        let used = lines.map { line in line.reduce(0) { $0 + sizes[$1].width } + gap * CGFloat(max(line.count - 1, 0)) }.max() ?? 0
        return CGSize(width: min(used, width), height: heights.reduce(0, +) + lineGap * CGFloat(max(lines.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (sizes, lines, heights) = arrange(bounds.width, subviews)
        var y = bounds.minY
        for (n, line) in lines.enumerated() {
            var x = bounds.minX
            for i in line {
                subviews[i].place(at: CGPoint(x: x, y: y + (heights[n] - sizes[i].height) / 2), proposal: ProposedViewSize(sizes[i]))
                x += sizes[i].width + gap
            }
            y += heights[n] + lineGap
        }
    }
}

/// Lays its children out in rows that wrap, keeping the group's gap on both axes.
struct WrapLayout: Layout {
    var spacing: CGFloat
    /// Between its lines; nil: ``spacing``.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { y += line + (lineSpacing ?? spacing); x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    /// Each child is centred vertically in its row, as an `HStack` centres it.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The rows first (their children and height), then the children placed in them
        var rows: [(views: [(LayoutSubview, CGSize)], height: CGFloat)] = []
        var x = bounds.minX
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if rows.isEmpty || (x > bounds.minX && x + size.width > bounds.maxX) { rows.append(([], 0)); x = bounds.minX }
            rows[rows.count - 1].views.append((view, size))
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            x += size.width + spacing
        }
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for (view, size) in row.views {
                view.place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + (lineSpacing ?? spacing)
        }
    }
}

// MARK: Remote images

/// Decoded IGDB images in memory, by URL and size: the overview decodes only what it shows, downsampled to its size.
@MainActor
enum OverviewImageMemory {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    static func image(_ key: String) -> CGImage? { cache.object(forKey: key as NSString) }
    static func store(_ image: CGImage, _ key: String) {
        cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }
}

/// An image of IGDB's server (or a video's thumbnail) filling its frame: downloaded through the disk cache, decoded for
/// the size shown, faded in; the faint surface until then. [placeholder]: a smaller image of the same picture shown
/// meanwhile (the viewer keeps the thumbnail until the large one is decoded).
struct RemoteImage: View {
    let url: URL?
    let maxPixels: Int
    var placeholder: URL?
    var placeholderPixels = 640
    /// The same picture in another size, which another layout of iPhone Duo shows: taken from memory, never loaded.
    var other: (url: URL?, pixels: Int)?
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.delosColors) private var colors
    @State private var image: CGImage?
    @State private var fallback: CGImage?
    @Environment(\.duo) private var duo

    private var known: CGImage? {
        [(url, maxPixels), (other?.url, other?.pixels ?? 0)].lazy.compactMap { url, pixels in url.flatMap { OverviewImageMemory.image(key($0, pixels)) } }.first
    }

    private func key(_ url: URL, _ pixels: Int) -> String { "\(url.absoluteString)#\(pixels)" }

    var body: some View {
        ZStack {
            Rectangle().fill(colors.surface2.color)
            // What travels between iPhone Duo's layouts is drawn anew on the way: what is in memory is there from its first frame
            if let shown = image ?? fallback ?? (duo == nil ? nil : known) {
                SmallPicture(shown).scaledToFill().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: image.map(ObjectIdentifier.init))
        .task(id: url) {
            if let placeholder, image == nil { fallback = await load(placeholder, placeholderPixels) }
            guard let url else { return }
            let loaded = await load(url, maxPixels)
            // Another size of it may be there already (a tablet turned and turned back)
            if !Task.isCancelled { image = loaded }
        }
    }

    private func load(_ url: URL, _ pixels: Int) async -> CGImage? {
        let key = key(url, pixels)
        if let cached = OverviewImageMemory.image(key) { return cached }
        guard let data = await metadata.images.data(url), !Task.isCancelled else { return nil }
        let decoded = await HomeArt.decode(data, maxPixels: pixels)
        if let decoded { OverviewImageMemory.store(decoded, key) }
        return decoded
    }
}

/// What the overview loads a screenshot's thumbnail and its full view at: `screenshot_med` thumbs on a 1080p stage, the
/// `screenshot_big` ones on the 4:3 one (an iPad's density), `screenshot_huge` or `1080p` in the viewer. Steam's media
/// come in one size each: the 600 × 338 thumbnail and the 1920 × 1080 picture.
enum OverviewImageSizes {
    static func thumb(_ media: OverviewContent.Media, tall: Bool) -> URL? {
        if let steam = media.steam { return steam.thumb }
        return IGDBImage.url(media.id, size: tall ? .screenshotBig : .screenshotMed)
    }

    static func full(_ media: OverviewContent.Media, tall: Bool) -> URL? {
        if let steam = media.steam { return steam.full }
        return IGDBImage.url(media.id, size: tall ? .full : .screenshotHuge)
    }
}

// MARK: The Game info hint

/// The "Game info" hint (the prototype's `.gi`): a small dark glass chip centred over the focused cover's lower edge, as
/// its badges are, drawn for the input in use: the D-pad's down arm on a controller (outline cut, the pressed arm filled),
/// the ↓ key cap on a keyboard, a small arrow up for touch (swipe the cover up) and a clickable arrow down for the
/// pointer; the glyph bobs gently (not with reduced motion). A tap or a click on it opens the overview.
struct GameInfoHint: View {
    let kind: InputKind
    let onOpen: () -> Void
    var active = true
    /// The glyph's bob played by Core Animation (``LayerBob``): for a hint that is never inside a layer effect.
    var layered = false
    /// The game whose cover the hint is in: a finger swiping that cover up fills the touch chevrons as it goes.
    var appID: Int?
    /// The chip has the room for its words; the glyph stands alone without them (iPhone Duo's narrow covers).
    var words = true
    @Environment(\.overviewLauncher) private var launcher
    @Environment(\.delosColors) private var colors
    /// The pill is dark in every theme.
    @Environment(\.delosOverVideoColors) private var overArt
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.covered) private var asleep
    @State private var hovered = false

    static func dpadDown(_ family: PadFamily) -> String {
        switch family {
        case .dualSense: Symbols.padDualsenseDpadDown
        case .dualShock: Symbols.padDualshock4DpadDown
        case .nintendo: Symbols.padJoyconDpadDown
        case .generic, .xbox: Symbols.padXboxDpadDown
        }
    }

    var body: some View {
        let tappable = kind == .touch || kind == .pointer
        HStack(spacing: stage.px(10)) {
            glyph
            if words {
                Text(L(kind == .touch ? "overview_swipe_up_game_info" : "overview_game_info"))
                    .font(DelosFonts.figtree(stage.tpx(20), .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .padding(.leading, stage.px(words ? 14 : 18))
        .padding(.trailing, stage.px(18))
        .frame(height: stage.px(48))
        .background {
            GlassShape(Capsule(), tint: .overArt(hovered ? 0.78 : 0.6), share: 1)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: stage.px(1)))
                // The Mac's and Apple TV's lighter cover look (``PlainCovers``): the dark pill without the glass
                .environment(\.glassFlat, PlainCovers.on)
        }
        .contentShape(Capsule())
        .pointerHover { hovered = $0 && kind == .pointer }
        .onTapGesture { if tappable { onOpen() } }
        .allowsHitTesting(tappable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
    }

    @ViewBuilder private var glyph: some View {
        switch kind {
        case .controller:
            bobbing(Text(Self.dpadDown(ControllerGlyphs.shared.family))
                .font(DelosFonts.symbol(stage.px(GlyphLook.controllerEm(for: 32)), filled: false))
                .foregroundStyle(.white))
        case .keyboard:
            bobbing(Text(Symbols.macArrowDown)
                .font(DelosFonts.symbol(stage.px(GlyphLook.controllerEm(for: 32)), filled: true))
                .foregroundStyle(.white))
        case .touch:
            // A finger with two stacked chevrons rising above it (swipe the cover up); while the cover is swiped they
            // stop bobbing and fill as the swipe nears opening: the lower one over its first half, the upper one over
            // its second, each going solid and bright, rising, growing and glowing
            let ready = appID.flatMap { launcher?.follow($0).ready } ?? 0
            let lower = min(ready / 0.5, 1), upper = min(max((ready - 0.5) / 0.5, 0), 1)
            HStack(spacing: stage.px(2)) {
                SymbolView(symbol: Symbols.touchApp, size: 26, color: RGBA(red: 1, green: 1, blue: 1), filled: true)
                VStack(spacing: -stage.px(15)) {
                    SymbolView(symbol: Symbols.expandLess, size: 22, color: overArt.accentText, filled: true)
                        .brightness(0.35 * upper)
                        .shadow(color: colors.accent.color.opacity(0.9 * upper), radius: stage.px(10 * upper))
                    SymbolView(symbol: Symbols.expandLess, size: 22, color: overArt.accentText, filled: true)
                        .opacity(0.6 + 0.4 * lower)
                        .brightness(0.35 * lower)
                        .shadow(color: colors.accent.color.opacity(0.9 * lower), radius: stage.px(10 * lower))
                }
                .scaleEffect(1 + 0.25 * ready, anchor: .bottom)
                .offset(y: -stage.px(8 * ready))
                .modifier(Bob(up: true, paused: bobPaused || ready > 0))
            }
        case .pointer:
            bobbing(SymbolView(symbol: Symbols.expandMore, size: 26, color: overArt.accentText, filled: true))
        }
    }

    /// [glyph] bobbing down and back (``Bob``), by Core Animation where it may (``layered``).
    @ViewBuilder private func bobbing(_ glyph: some View) -> some View {
        if layered, !bobPaused {
            let stage = stage
            LayerBob(period: Bob.downPeriod, motion: { (stage.px(5 * Bob.down($0)), 1) },
                     content: glyph.environment(\.stage, stage).environment(\.delosColors, colors))
        } else {
            glyph.modifier(Bob(up: false, paused: bobPaused))
        }
    }

    /// No clock while hidden, under a page, in the background, with reduced motion or in the light look.
    private var bobPaused: Bool { !LightLook.loops(reduced: reduced) || !active || scenePhase != .active || asleep }
}

/// The hint's bob: 5 px down and back over 2.2 s; touch's chevrons rise 10 px and fade in and out over 2.2 s, looping.
private struct Bob: ViewModifier {
    static let downPeriod = 2.2
    /// The downward bob's wave (0…1) at [phase] of its period.
    static func down(_ phase: Double) -> Double { (1 - cos(phase * 2 * .pi)) / 2 }

    let up: Bool
    let paused: Bool
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        TimelineView(.ambient(paused: paused)) { timeline in
            let period = up ? 1.8 : Self.downPeriod
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            let wave = paused ? 0 : (up ? t : Self.down(t))
            // Touch: from 5 px below to 7 px above, 25 % to full and back, every 1.8 s
            content.offset(y: stage.px(up ? (paused ? 0 : 5 - 12 * wave) : 5 * wave))
                .opacity(up && !paused ? 0.25 + 0.75 * sin(t * .pi) : 1)
        }
    }
}

extension View {
    /// The pointer entering and leaving the view (the hover look); nothing on tvOS, which has no pointer.
    @ViewBuilder func pointerHover(_ action: @escaping (Bool) -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        onHover(perform: action)
        #endif
    }
}
