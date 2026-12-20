import SwiftUI

extension AnyTransition {
    /// The move between two pages of one flow (the tutorial's pages, the device benchmark's slides; Android `pageSlide`,
    /// ui/MotionKit.kt): the new page fades in (520 ms after 120 ms) and glides a sixth of its width in from the side it comes
    /// from (720 ms, ``Motion/easeOut``), the old one fades out faster (260 ms) and glides an eighth of its width the other way
    /// (420 ms, ``Motion/easeIn``). [forward]: the change goes to a later page; it is asked as a page arrives or leaves, so the
    /// page that leaves takes the direction of the change that removes it. Reduced motion only fades.
    @MainActor static func pageSlide(forward: @escaping @MainActor () -> Bool, reduced: Bool) -> AnyTransition {
        if reduced { return .opacity.animation(Motion.fastOutSlowIn(Motion.fade)) }
        let glide = AnyTransition(PageGlide(forward: forward))
        return .asymmetric(
            insertion: .opacity.animation(Motion.fastOutSlowIn(520).delay(0.12)).combined(with: glide.animation(Motion.out(720))),
            removal: .opacity.animation(Motion.fastOutSlowIn(260)).combined(with: glide.animation(.timingCurve(0.5, 0, 0.75, 0, duration: 0.42))))
    }
}

/// A page arriving from a sixth of its width on the side it comes from, or leaving an eighth of its width the other way
/// (Compose's `slideInHorizontally { it / 6 }` and `slideOutHorizontally { -it / 8 }`).
private struct PageGlide: Transition {
    let forward: @MainActor () -> Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let side: CGFloat = forward() ? 1 : -1
        let share: CGFloat = switch phase {
        case .willAppear: side / 6
        case .identity: 0
        case .didDisappear: -side / 8
        }
        return content.modifier(PageShift(share: share))
    }
}

/// A view moved sideways by a share of its own width.
private struct PageShift: GeometryEffect {
    var share: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: share * size.width, y: 0))
    }
}
