import SwiftUI
#if os(tvOS)
import UIKit

/// While the interface test runs on Apple TV: every press of the remote or a controller, and a swipe on the remote's touch surface,
/// asks ``Layers/userPress``. The focus engine moves the focus with a direction and tells SwiftUI nothing about it (`onMoveCommand`
/// stayed silent for a direction on the library in the simulator), so the window itself listens; it only looks, the press goes on to
/// whoever has it.
struct InterfaceTestPresses: UIViewRepresentable {
    let layers: Layers

    func makeUIView(context: Context) -> ListenerView { ListenerView(layers: layers) }
    func updateUIView(_ view: ListenerView, context: Context) {}

    final class ListenerView: UIView {
        private let recognizer: Listener

        init(layers: Layers) {
            recognizer = Listener { _ = layers.userPress?() }
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func willMove(toWindow window: UIWindow?) {
            super.willMove(toWindow: window)
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }

    final class Listener: UIGestureRecognizer {
        /// A finger that moves this far on the touch surface (points of the screen it stands for) is a swipe, not one at rest.
        private static let swipe = 150.0
        private let onPress: () -> Void
        private var start = CGPoint.zero

        init(onPress: @escaping () -> Void) {
            self.onPress = onPress
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            allowedPressTypes = [.upArrow, .downArrow, .leftArrow, .rightArrow, .select, .menu, .playPause, .pageUp, .pageDown]
                .map { (type: UIPress.PressType) in NSNumber(value: type.rawValue) }
        }

        private func pressed() {
            onPress()
            state = .failed
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) { pressed() }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = touches.first { start = touch.location(in: view) }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let now = touches.first?.location(in: view), hypot(now.x - start.x, now.y - start.y) > Self.swipe else { return }
            pressed()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

        // It takes nothing from the others, and none of them stops it
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}
#endif
