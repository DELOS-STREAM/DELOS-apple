import SwiftUI

/// Puts [content] into a hosting view of its own, for what moves by itself (a charging battery, a badge strip that bounces) and for a screen that
/// stays unseen.
///
/// Every frame in which anything of a hosting view moves costs it the whole of what it holds: the time reaches each animation, transition and
/// timeline there is, drawn or not, though no body runs. On an iPhone one battery that pulses took a quarter of the main thread that way while the
/// library stood still. In a graph of its own the same movement costs what moves.
///
/// The surroundings (all of the environment, the observable models in it too) and the animation of a change are passed on. What leaves the content by
/// SwiftUI's own ways does not get out: preferences, anchors, named coordinate spaces and matched geometry. `.global` is the window's on both sides.
/// A layer effect cannot draw it (``RingSpinner/layered``).
struct OwnGraph<Content: View>: View {
    /// Takes the room it is given instead of asking the content for its size.
    var fills = false
    /// While it says so the content is left as it is: nobody sees it, and whoever shows it again answers for what changed meanwhile.
    var asleep: (@MainActor () -> Bool)?
    /// Nobody sees it: its view is hidden, so nothing of it is drawn, and what is given to it waits until it is shown.
    var hidden = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        GraphSurrounded(fills: fills, asleep: asleep, hidden: hidden, content: content())
            .transformEnvironment(\.self) { $0.surroundings = Surroundings($0) }
    }
}

/// The surroundings of an ``OwnGraph`` as values alone, another object with each change of any of them. What a view or a platform view reads as its
/// environment also carries the record of what was read through it: it is told of changes of that alone, and handed to another graph, views there
/// missed changes too (they kept the size of another stage, or their own glass setting got lost).
final class Surroundings {
    let values: EnvironmentValues

    init(_ values: EnvironmentValues) { self.values = values }
}

extension EnvironmentValues {
    @Entry var surroundings: Surroundings?
}

private struct GraphSurrounded<Content: View>: View {
    let fills: Bool
    let asleep: (@MainActor () -> Bool)?
    let hidden: Bool
    let content: Content
    @Environment(\.surroundings) private var surroundings

    var body: some View { GraphHost(fills: fills, asleep: asleep, hidden: hidden, content: content, environment: surroundings?.values ?? EnvironmentValues()) }
}

/// A whole screen in a graph of its own. What the shell needs of its preferences is carried across (``GraphLifts``).
///
/// iPhone Duo's screens travel between the poses together with the shell, and Apple TV's focus engine moves through one view tree: theirs stay
/// in the shell's graph.
struct ScreenGraph<Content: View>: View {
    /// ``OwnGraph/asleep``
    var asleep: (@MainActor () -> Bool)?
    @ViewBuilder let content: () -> Content
    @State private var lifts = GraphLifts()
    @Environment(\.duo) private var duo

    var body: some View {
        #if os(tvOS)
        content()
        #else
        if duo == nil {
            OwnGraph(fills: true, asleep: asleep) { content().modifier(LiftsOut(lifts: lifts)).modifier(CoveredGraph()) }
                .background { LiftsIn(lifts: lifts) }
        } else {
            content()
        }
        #endif
    }
}

/// A covered screen takes no pointer and no touch in its own graph either: what the shell says of its hosting view does not reach into it.
private struct CoveredGraph: ViewModifier {
    @Environment(\.screenCovered) private var covered

    func body(content: Content) -> some View { content.allowsHitTesting(!covered) }
}

/// The elements a first-use hint lifts (``HintLiftKey``), carried out of a graph: an anchor is known only in its own, so the shell's side lays an
/// empty view where the element is and gives that one's.
@MainActor @Observable
final class GraphLifts {
    struct Lift {
        let value: HintLiftValue
        let frame: CGRect
    }

    var shown: [HintLiftSlot: Lift] = [:]
}

private struct LiftsOut: ViewModifier {
    let lifts: GraphLifts

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(HintLiftKey.self) { values in
            GeometryReader { proxy in
                let _ = take(values.mapValues { GraphLifts.Lift(value: $0, frame: proxy[$0.bounds]) })
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func take(_ now: [HintLiftSlot: GraphLifts.Lift]) {
        if !now.isEmpty || !lifts.shown.isEmpty { lifts.shown = now }
    }
}

private struct LiftsIn: View {
    let lifts: GraphLifts

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(lifts.shown.keys), id: \.self) { slot in
                if let lift = lifts.shown[slot] {
                    Color.clear
                        .frame(width: lift.frame.width, height: lift.frame.height)
                        .anchorPreference(key: HintLiftKey.self, value: .bounds) {
                            [slot: HintLiftValue(id: lift.value.id, bounds: $0, copy: lift.value.copy, aim: lift.value.aim)]
                        }
                        .offset(x: lift.frame.minX, y: lift.frame.minY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor @Observable
final class GraphContent<Content: View> {
    var content: Content
    var environment: EnvironmentValues

    init(content: Content, environment: EnvironmentValues) {
        self.content = content
        self.environment = environment
    }
}

struct GraphRoot<Content: View>: View {
    let held: GraphContent<Content>

    var body: some View {
        held.content.transformEnvironment(\.self) { [environment = held.environment] own in
            // Each hosting view hears for itself that VoiceOver asks; with the value it was made with, its content stayed unknown to it
            let asked = own.accessibilityEnabled
            own = environment
            own.accessibilityEnabled = asked
        }
    }
}

#if os(macOS)
typealias GraphController = NSHostingController
typealias GraphView = NSView
#else
typealias GraphController = UIHostingController
typealias GraphView = UIView
#endif

@MainActor
final class GraphHolder<Content: View> {
    let held: GraphContent<Content>
    let controller: GraphController<GraphRoot<Content>>

    init(_ content: Content, _ environment: EnvironmentValues, fills: Bool) {
        held = GraphContent(content: content, environment: environment)
        controller = GraphController(rootView: GraphRoot(held: held))
        controller.safeAreaRegions = []
        controller.sizingOptions = fills ? [] : .intrinsicContentSize
        #if !os(macOS)
        controller.view.backgroundColor = .clear
        #endif
    }

    func take(_ content: Content, _ environment: EnvironmentValues, _ transaction: Transaction) {
        withTransaction(transaction) {
            held.content = content
            held.environment = environment
        }
    }

    /// What the content takes of [proposal]; where nothing is proposed, its ideal size.
    func size(_ proposal: ProposedViewSize) -> CGSize {
        let ideal = proposal.width == nil || proposal.height == nil ? controller.view.intrinsicContentSize : .zero
        return controller.sizeThatFits(in: CGSize(width: proposal.width ?? ideal.width, height: proposal.height ?? ideal.height))
    }
}

private struct GraphHost<Content: View> {
    let fills: Bool
    let asleep: (@MainActor () -> Bool)?
    let hidden: Bool
    let content: Content
    let environment: EnvironmentValues

    @MainActor private func size(_ proposal: ProposedViewSize, _ holder: GraphHolder<Content>) -> CGSize? { fills ? proposal.replacingUnspecifiedDimensions() : holder.size(proposal) }
}

#if os(macOS)
extension GraphHost: NSViewRepresentable {
    func makeCoordinator() -> Holder { Holder() }
    func makeNSView(context: Context) -> NSView { context.coordinator.make(self).view }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.take(self, context.transaction) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? { context.coordinator.holder.flatMap { size(proposal, $0) } }
}
#else
/// As a controller, so that the shell's is its parent: what a screen presents (Settings' file importer) UIKit refuses from one without.
extension GraphHost: UIViewControllerRepresentable {
    func makeCoordinator() -> Holder { Holder() }
    func makeUIViewController(context: Context) -> GraphController<GraphRoot<Content>> { context.coordinator.make(self) }
    func updateUIViewController(_ controller: GraphController<GraphRoot<Content>>, context: Context) { context.coordinator.take(self, context.transaction) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: GraphController<GraphRoot<Content>>, context: Context) -> CGSize? {
        context.coordinator.holder.flatMap { size(proposal, $0) }
    }
}
#endif

extension GraphHost {
    @MainActor final class Holder {
        private(set) var holder: GraphHolder<Content>?

        func make(_ host: GraphHost) -> GraphController<GraphRoot<Content>> {
            let holder = GraphHolder(host.content, host.environment, fills: host.fills)
            self.holder = holder
            holder.controller.view.isHidden = host.hidden
            return holder.controller
        }

        func take(_ host: GraphHost, _ transaction: Transaction) {
            guard let holder, host.asleep?() != true, !host.hidden || !holder.controller.view.isHidden else { return }
            let view: GraphView = holder.controller.view
            holder.take(host.content, host.environment, transaction)
            if view.isHidden != host.hidden { view.isHidden = host.hidden }
        }
    }
}
