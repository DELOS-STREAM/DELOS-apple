import DelosInput
import SwiftUI
#if os(tvOS)
import UIKit

/// Tells ``HoldWatch`` when a direction of the Siri Remote or of a controller's D-pad goes down and comes up. The focus engine moves the
/// focus with it and says nothing about it (``InterfaceTestPresses``), so the window itself listens; it only looks, the press goes on to
/// whoever has it. A swipe on the remote's touch surface is no press: the engine's steps for it count one by one.
struct ArrowPresses: UIViewRepresentable {
    func makeUIView(context: Context) -> ListenerView { ListenerView() }
    func updateUIView(_ view: ListenerView, context: Context) {}

    final class ListenerView: UIView {
        private let recognizer = Listener()

        override func willMove(toWindow window: UIWindow?) {
            super.willMove(toWindow: window)
            recognizer.view?.removeGestureRecognizer(recognizer)
            HoldWatch.shared.forget()
            window?.addGestureRecognizer(recognizer)
        }
    }

    final class Listener: UIGestureRecognizer {
        private var down: Set<ObjectIdentifier> = []

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            allowedTouchTypes = []
            allowedPressTypes = [.upArrow, .downArrow, .leftArrow, .rightArrow].map { (type: UIPress.PressType) in NSNumber(value: type.rawValue) }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            for press in presses {
                down.insert(ObjectIdentifier(press))
                HoldWatch.shared.began(ObjectIdentifier(press))
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) { ended(presses) }
        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) { ended(presses) }

        private func ended(_ presses: Set<UIPress>) {
            for press in presses {
                down.remove(ObjectIdentifier(press))
                HoldWatch.shared.ended(ObjectIdentifier(press))
            }
            // Not before the last one is up: a recognizer that failed hears of no other
            if down.isEmpty { state = .failed }
        }

        override func reset() {
            super.reset()
            down.forEach(HoldWatch.shared.ended)
            down.removeAll()
        }

        // It takes nothing from the others, and none of them stops it
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}
#endif
