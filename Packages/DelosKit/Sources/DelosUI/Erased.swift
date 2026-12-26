import SwiftUI

extension View {
    /// Ends the type of a long body here. SwiftUI resolves a body's whole nested type on the main thread's stack, which has 1 MB on a
    /// device: one body nested too deep ends DELOS at launch. Used at fixed places of ``DelosRoot``'s body; the view's identity stays.
    func erased() -> AnyView { AnyView(self) }
}
