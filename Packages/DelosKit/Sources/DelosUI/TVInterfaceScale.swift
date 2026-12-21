import SwiftUI
#if os(tvOS)
import UIKit

/// Apple TV draws the interface at 1080p (1×) on a 4K TV and the TV scales it up (owner, 2026-12-21, DELOS-apple#102: the 4K
/// interface could not keep its frame rate, and a TV is watched from afar; the Mac's 1× in Info.plist is the same choice). The
/// window's display scale is overridden, so SwiftUI rasterizes its text, shapes and effects at 1×. The stream's video is not
/// affected: ``VideoSurface`` sizes its drawable by the screen's native scale, so a stream stays 4K.
struct TVInterfaceScale: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Reading an override that is not set throws: ask whether it is there first
            guard let window, !window.traitOverrides.contains(UITraitDisplayScale.self) else { return }
            window.traitOverrides.displayScale = 1
        }
    }
}
#endif

extension View {
    /// The interface drawn at 1× on Apple TV (``TVInterfaceScale``); elsewhere nothing.
    public func tvInterfaceScale() -> some View {
        #if os(tvOS)
        environment(\.displayScale, 1)
            .background(TVInterfaceScale().frame(width: 0, height: 0).allowsHitTesting(false))
        #else
        self
        #endif
    }
}
