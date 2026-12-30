import SwiftUI

/// Whether a finger's drag still counts: from its first move until it is let go or cut off. After a cut the same finger goes on without effect.
@MainActor final class DragLife {
    private enum State { case none, moving, over }
    private var state = State.none

    /// The finger moved; false: its drag was cut off before.
    func moves() -> Bool {
        if state == .over { return false }
        state = .moving
        return true
    }

    /// The finger was let go; false: its drag was cut off before, or it never moved.
    func ends() -> Bool {
        defer { state = .none }
        return state == .moving
    }

    /// The drag is over without being let go; whether there was one. `lifted`: the finger is gone with it.
    func cutOff(lifted: Bool) -> Bool {
        defer { if lifted { state = .none } else if state == .moving { state = .over } }
        return state == .moving
    }
}

#if !os(tvOS)
extension View {
    /// A drag whose end always comes. SwiftUI calls no `onEnded` when a drag is taken away: its screen leaves or something opens over it while the finger
    /// is down, or the system takes the touch. What the drag had moved then stood where it was (owner, 2026-12-30: the start screen's sides, after a
    /// stream). A drag that keeps anything outside of the gesture uses this one: `onCancelled` puts it back, at once where the view is not on the screen
    /// any more (false). A drag is over when the app leaves the front, too.
    func sureDrag(
        minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local, simultaneous: Bool = false, including mask: GestureMask = .all,
        onChanged: @escaping @MainActor (DragGesture.Value) -> Void, onEnded: @escaping @MainActor (DragGesture.Value) -> Void,
        onCancelled: @escaping @MainActor (_ onScreen: Bool) -> Void
    ) -> some View {
        modifier(SureDrag(minimumDistance: minimumDistance, coordinateSpace: coordinateSpace, simultaneous: simultaneous, mask: mask,
                          onChanged: onChanged, onEnded: onEnded, onCancelled: onCancelled))
    }
}

private struct SureDrag: ViewModifier {
    let minimumDistance: CGFloat
    let coordinateSpace: CoordinateSpace
    let simultaneous: Bool
    let mask: GestureMask
    let onChanged: @MainActor (DragGesture.Value) -> Void
    let onEnded: @MainActor (DragGesture.Value) -> Void
    let onCancelled: @MainActor (Bool) -> Void
    @Environment(\.scenePhase) private var scenePhase
    /// Resets however the drag ends: SwiftUI's own sign of a cancelled one.
    @GestureState private var held = false
    @State private var life = DragLife()

    func body(content: Content) -> some View {
        let drag = DragGesture(minimumDistance: minimumDistance, coordinateSpace: coordinateSpace)
            .updating($held) { _, held, _ in held = true }
            .onChanged { if life.moves() { onChanged($0) } }
            .onEnded { if life.ends() { onEnded($0) } }
        Group {
            if simultaneous { content.simultaneousGesture(drag, including: mask) } else { content.gesture(drag, including: mask) }
        }
        .onChange(of: held) { _, held in if !held, life.cutOff(lifted: true) { onCancelled(true) } }
        .onChange(of: scenePhase) { _, now in if now != .active, life.cutOff(lifted: false) { onCancelled(true) } }
        .onDisappear { if life.cutOff(lifted: true) { onCancelled(false) } }
    }
}
#endif
