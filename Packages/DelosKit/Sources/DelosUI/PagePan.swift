#if os(iOS)
import SwiftUI
import UIKit

/// A finger on what stands still over a scrolling page (a row of tabs) scrolls that page: it lies beside the scroll view, whose own pan never gets the
/// touch. Only an upright drag begins it; taps and sideways drags stay with what is under the finger.
struct PagePanGesture: UIGestureRecognizerRepresentable {
    let glide: ScrollGlide

    func makeUIGestureRecognizer(context: Context) -> PagePanRecognizer { PagePanRecognizer() }

    func handleUIGestureRecognizerAction(_ recognizer: PagePanRecognizer, context: Context) {
        switch recognizer.state {
        case .began: glide.grab()
        case .changed: glide.drag(by: -recognizer.translation(in: nil).y)
        case .ended: glide.release(velocity: -recognizer.velocity(in: nil).y)
        case .cancelled, .failed: glide.release(velocity: 0)
        default: break
        }
    }
}

@MainActor final class PagePanRecognizer: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    init() {
        super.init(target: nil, action: nil)
        maximumNumberOfTouches = 1
        allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        delegate = self
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let way = translation(in: nil)
        return abs(way.y) > abs(way.x)
    }
}
#endif
