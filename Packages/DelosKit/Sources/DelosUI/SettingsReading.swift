import SwiftUI

/// MarqueeText.kt:29–34,66–68 and AutoScrollingHelp.kt:48–59 (seconds / stage pixels).
enum SettingsReadingMotion {
    static let startDelay = 0.700
    static let loopDelay = 0.900
    static let speed = 56.0
    static let gap = 56.0
    static let helpFirstPause = 3.0
    static let helpEndPause = 2.5
    static let helpTouchPause = 2.5
    /// The compact dock's first pause (`AutoScrollingHelp.edgeFade`): time to read the text whole.
    static let dockFirstPause = 8.0

    static func marqueeOffset(elapsed: Double, width: Double) -> Double {
        guard width > 0, elapsed >= startDelay else { return 0 }
        let lap = width + gap
        let travel = lap / speed
        let phase = (elapsed - startDelay).truncatingRemainder(dividingBy: travel + loopDelay)
        return phase < travel ? phase * speed : 0
    }

    /// One initial reading pause, then alternating legs with a pause at each end; [travel] is the overflow.
    static func bounceOffset(elapsed: Double, travel: Double, speed: Double = SettingsReadingMotion.speed) -> Double {
        guard travel > 0, speed > 0, elapsed >= startDelay else { return 0 }
        let leg = travel / speed
        let phase = (elapsed - startDelay).truncatingRemainder(dividingBy: 2 * (leg + loopDelay))
        if phase < leg { return phase * speed }
        if phase < leg + loopDelay { return travel }
        if phase < 2 * leg + loopDelay { return travel - (phase - leg - loopDelay) * speed }
        return 0
    }

    static func helpDuration(overflow: Double) -> Double {
        min(max(overflow / 20, 1), 120)
    }
}

/// One line of text that always stays readable (`MarqueeText` of DELOS for Android). A fitting label is just text; an
/// overflowing one fades out at its right end and, while [active] (usually: its row is focused), scrolls round in a loop.
/// Only a scrolling label owns an active display clock.
struct MarqueeLabel: View {
    let text: String
    let active: Bool
    var bounce = false

    var body: some View {
        // A fitting label is a text and nothing else. With the track under it every label of a settings list had a clock, a mask, an
        // effect layer and three geometry readers, all worked out again at every frame the list scrolled (DELOS-apple#93)
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            Text(text)
                .lineLimit(1)
                .hidden()
                .overlay(alignment: .leading) { MarqueeTrack(key: text, active: active, bounce: bounce) { Text(text) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// [MarqueeLabel] for any single-line [content] (`MarqueeContent` of DELOS for Android, one way round): the same fades,
/// scroll and reduced-motion rules. It is as wide as its content, or as the room it is offered when that is less. A new
/// [key] starts the scroll over.
struct MarqueeContent<Key: Equatable, Content: View>: View {
    let key: Key
    var active = true
    var bounce = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        MarqueeRoom { content().fixedSize() }
            .hidden()
            .overlay(alignment: .leading) { MarqueeTrack(key: key, active: active, bounce: bounce, content: content) }
    }
}

/// Takes its content's ideal width, or the width offered when that is less, and its content's ideal height.
private struct MarqueeRoom: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: min(proposal.width ?? ideal.width, ideal.width), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .unspecified)
    }
}

/// The visible part of a marquee, laid over the room it has: [content] at its natural width, cut and faded to the room
/// (MarqueeText.kt:29-34): still for 0.7 s, a lap of the content and a 56 px gap at 56 px a second, a 0.9 s pause, and
/// again. The left end fades in over 28 px only as the content moves away from its start (and out as the lap ends), the
/// right end of an overflowing content always fades over 36 px. A content that stops scrolling (focus lost, reduced
/// motion) or changes stands at its start again.
private struct MarqueeTrack<Key: Equatable, Content: View>: View {
    let key: Key
    let active: Bool
    let bounce: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Unseen private var covered
    @State private var naturalWidth = 0.0
    @State private var started = Date.now

    var body: some View {
        GeometryReader { proxy in
            let overflow = naturalWidth > proxy.size.width + 0.5
            let scrolling = overflow && active && !reduced
            TimelineView(.animation(paused: !scrolling || covered)) { clock in
                let travel = max(0, (naturalWidth - proxy.size.width) / stage.scale)
                let elapsed = clock.date.timeIntervalSince(started)
                let offset = !scrolling ? 0 : (bounce
                    ? SettingsReadingMotion.bounceOffset(elapsed: elapsed, travel: travel)
                    : SettingsReadingMotion.marqueeOffset(elapsed: elapsed, width: naturalWidth / stage.scale))
                let lap = naturalWidth / stage.scale + SettingsReadingMotion.gap
                let hiddenStart = scrolling ? stage.px(bounce ? offset : min(offset, lap - offset)) : 0
                let hiddenEnd = overflow ? (bounce ? stage.px(travel - offset) : stage.px(36)) : 0
                HStack(spacing: stage.px(SettingsReadingMotion.gap)) {
                    content().fixedSize()
                        .onGeometryChange(for: Double.self) { $0.size.width } action: { naturalWidth = $0 }
                    if scrolling && !bounce { content().fixedSize() }
                }
                .offset(x: -stage.px(offset))
                .frame(width: proxy.size.width, alignment: .leading)
                .modifier(EdgeFadeMask(
                    hiddenStart: hiddenStart, hiddenEnd: hiddenEnd, axis: .horizontal,
                    start: FadeEdge(solid: stage.px(28)), end: FadeEdge(solid: min(stage.px(36), proxy.size.width))))
                .clipped()
            }
            // The keys of MarqueeContent's LaunchedEffect: whether it scrolls, the content and its width
            .onChange(of: scrolling, initial: true) { _, _ in started = .now }
            .onChange(of: covered) { _, covered in if !covered { started = .now } }
            .onChange(of: key) { _, _ in started = .now }
            .onChange(of: naturalWidth) { _, _ in started = .now }
        }
    }
}

/// The reading pace of ``AutoScrollingHelp`` (Android `HelpPaging`): the animated help travels at 20 stage px a second; with
/// reduced motion it pages instead, each page resting as long as that travel would take. Distances in points ([scale] a stage px).
enum HelpPaging {
    /// Stage px a second: the help's reading speed.
    static let speed = 20.0

    /// The seconds the animated help takes to travel [distance] (at least 0.3, at most two minutes).
    static func travel(_ distance: Double, scale: Double) -> Double { min(max(distance / (speed * scale), 0.3), 120) }

    /// How long a page [page] high rests before the next: as long as the travel over it would take.
    static func rest(page: Double, scale: Double) -> Double { travel(page, scale: scale) }

    /// The position after [value] in a text whose scroll ends at [end]: a [page] further, the end at most; from the end back to
    /// the top.
    static func next(_ value: Double, end: Double, page: Double) -> Double {
        value >= end - 0.5 ? 0 : min(value + max(page, 1), end)
    }
}

/// Help loops at reading speed and always accepts finger scrolling; reduced motion pages it instead (``HelpPaging``), so a
/// controller still reaches every line without movement. [edgeFade] (stage px) is the compact dock's look: no padding above or
/// below, and each edge fades only as far as the content continues behind it (nothing at rest at the top, growing with the
/// first pixels scrolled), and the first pause is 8 s, to read the text whole.
struct AutoScrollingHelp<Content: View>: View {
    let identity: String
    /// The padding above and below the text, which is also the width of the fades at both ends (stage px).
    var inset = 24.0
    var edgeFade: Double?
    /// The rest before the first travel: the compact dock's long one (time to read it whole), else 3 s; the description panel
    /// (``SettingsHelpPanel``) fades its edges like the dock and keeps the 3 s (Android `AutoScrollingHelp.firstPause`).
    var firstPause: Double?
    var dpad: DpadScroll?
    /// The content marks its own parts as ``EdgeDissolve`` items: the dissolve draws an item as one picture, and a long text (the log's
    /// preview) is taller than the GPU's largest one, so it stayed blank (DELOS-apple#106).
    var ownItems = false
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Unseen private var covered
    @State private var position = ScrollPosition(y: 0)
    @State private var extent = Extent()
    @State private var place = Place()
    @State private var interacting = false
    @State private var touched = false

    /// Where the text stands. Not observed: it changes at every frame of the travel, and as the view's state each of them drew the help anew.
    private final class Place { var offset = 0.0 }

    private struct Extent: Equatable, Hashable {
        var content = 0.0
        var viewport = 0.0
        var overflow: Double { max(0, content - viewport) }
    }

    private struct Run: Hashable {
        let identity: String
        let extent: Extent
        let scale: Double
        let reduced: Bool
        let interacting: Bool
        let touched: Bool
        let covered: Bool
    }

    /// What starts the reading over: another text, and the screen shown again (``EnvironmentValues/covered``).
    private struct Reading: Equatable {
        let identity: String
        let covered: Bool
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            let padded = content().padding(.vertical, stage.px(edgeFade == nil ? inset : 0))
            // The help text dissolves in the faded edges (``EdgeDissolve``)
            if ownItems { padded } else { padded.edgeDissolveItem() }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Double.self) { max(0, $0.contentOffset.y) } action: { [place, dpad] _, value in
            place.offset = value
            dpad?.useObservedOffset(value)
        }
        .onScrollPhaseChange { _, phase, context in
            if phase == .tracking || phase == .interacting || phase == .decelerating {
                touched = true
                interacting = true
                if phase == .tracking {
                    var reset = Transaction(animation: nil)
                    reset.disablesAnimations = true
                    withTransaction(reset) { position.scrollTo(y: max(0, context.geometry.contentOffset.y)) }
                }
            } else if phase == .idle {
                interacting = false
            }
        }
        .onScrollGeometryChange(for: Extent.self) { geometry in
            Extent(content: geometry.contentSize.height, viewport: geometry.containerSize.height)
        } action: { _, value in extent = value }
        .onChange(of: dpad?.target) { _, target in
            guard let target else { return }
            touched = true
            withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { position.scrollTo(y: target) }
        }
        .onChange(of: extent.overflow, initial: true) { _, value in dpad?.limit = value }
        .onDisappear { dpad?.reset() }
        // Each edge fades as far as the text continues behind it: over [inset] (which is padding at rest), or in the dock over
        // [edgeFade]
        .scrollEdgeFade(.vertical, FadeEdges(edgeFade ?? inset), outset: 0)
        .onChange(of: Reading(identity: identity, covered: covered)) { _, _ in
            dpad?.reset(limit: extent.overflow)
            touched = false
            interacting = false
            place.offset = 0
            var reset = Transaction(animation: nil)
            reset.disablesAnimations = true
            withTransaction(reset) { position.scrollTo(y: 0) }
        }
        .onChange(of: reduced) { _, value in
            if value {
                var reset = Transaction(animation: nil)
                reset.disablesAnimations = true
                withTransaction(reset) { position.scrollTo(y: place.offset) }
            }
        }
        .task(id: Run(identity: identity, extent: extent, scale: stage.scale, reduced: reduced, interacting: interacting, touched: touched, covered: covered)) {
            guard dpad == nil, !covered, extent.overflow > 0, !interacting else { return }
            var pause = touched ? SettingsReadingMotion.helpTouchPause
                : firstPause ?? (edgeFade == nil ? SettingsReadingMotion.helpFirstPause : SettingsReadingMotion.dockFirstPause)
            if reduced {
                // Reduced motion pages instead of travelling (``HelpPaging``): a view at a time, less both fades so the line that
                // rested under the lower fade shows whole, after as long a rest as the travel over it would take; a controller, which
                // never focuses the help, still reaches every line
                let page = extent.viewport - 2 * Double(stage.px(edgeFade ?? inset))
                do {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(max(pause, HelpPaging.rest(page: min(page, extent.overflow), scale: stage.scale))))
                        try Task.checkCancellation()
                        let next = HelpPaging.next(place.offset, end: extent.overflow, page: page)
                        pause = next == 0 ? SettingsReadingMotion.helpFirstPause : SettingsReadingMotion.helpEndPause
                        var jump = Transaction(animation: nil)
                        jump.disablesAnimations = true
                        withTransaction(jump) { position.scrollTo(y: next) }
                        place.offset = next
                    }
                } catch {
                    // A new selection, size or reduced-motion setting, a touch or disappearance ends the paging.
                }
                return
            }
            var down = place.offset < extent.overflow - 1
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(pause))
                    try Task.checkCancellation()
                    let target = down ? extent.overflow : 0
                    let duration = HelpPaging.travel(abs(target - place.offset), scale: stage.scale)
                    withAnimation(.linear(duration: duration)) { position.scrollTo(y: target) }
                    try await Task.sleep(for: .seconds(duration))
                    pause = down ? SettingsReadingMotion.helpEndPause : SettingsReadingMotion.helpFirstPause
                    down.toggle()
                }
            } catch is CancellationError {
                // A new selection, size, reduced-motion setting or disappearance cancels the reading cycle.
            } catch {
                assertionFailure("Unexpected help clock failure: \(error)")
            }
        }
    }
}

extension EnvironmentValues {
    /// The content here stays while it is not seen: Settings under their search, a screen under another one (``KeptScreen``). Nothing of it
    /// moves by itself; a help rests at its start and is read from there once it shows again.
    @Entry var covered = false
    /// The page the content is in, one of several that lie on each other (``SettingsTabPages``). The same object for the page's life: another value
    /// here would have every text in it worked out again.
    @Entry var pageSight: PageSight?
}

/// Whether anybody sees a page that stays while another one is shown.
@MainActor @Observable final class PageSight {
    var seen: Bool
    init(seen: Bool) { self.seen = seen }
}

/// Whether what moves by itself stands still: the screen is ``EnvironmentValues/covered`` or its page is not the one shown (``PageSight``).
@MainActor @propertyWrapper struct Unseen: DynamicProperty {
    @Environment(\.covered) private var covered
    @Environment(\.pageSight) private var page
    var wrappedValue: Bool { covered || page?.seen == false }
}

/// The tallest of [count] help areas at the width it is given, laid out hidden (``fixedSize`` vertically) and reported to [height]: the
/// compact help dock takes ONE height per list from it, never one per row (Android `HelpDock`, lead's decision 2026-12-19).
struct TallestHelp<Content: View>: View {
    let count: Int
    @Binding var height: Double
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(0..<count, id: \.self) { content($0).fixedSize(horizontal: false, vertical: true) }
        }
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
    }
}
