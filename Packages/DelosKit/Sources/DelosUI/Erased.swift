import SwiftUI

extension View {
    /// Ends the type of a long body here. The Swift runtime decodes a body's whole nested type on the main thread's stack, 1 MB on a
    /// device: one body nested too deep ends DELOS at launch. Used at fixed places of the largest bodies; the view's identity stays.
    func erased() -> AnyView { AnyView(self) }
}
