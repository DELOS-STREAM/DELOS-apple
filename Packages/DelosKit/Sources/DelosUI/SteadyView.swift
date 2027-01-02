import SwiftUI

extension View where Self: Equatable {
    /// This view, drawn again only when it is another one by its `==` (or what it reads has changed).
    ///
    /// `equatable()` does not promise that: SwiftUI takes the view out of its wrapper and compares it once more by its bytes, in which an unset
    /// optional's rest or a new object behind a `@State` differs though `==` says it is the same. On an iPhone every step of the focus drew all
    /// covers of the library again that way, in some runs of the app and not in others.
    func steady() -> some View { SteadyView(content: self) }
}

private struct SteadyView<Content: View & Equatable>: View {
    let content: Content
    @State private var held = Held()

    final class Held {
        private(set) var content: Content?
        private var version = 0

        /// The number of [next]: another one for another view.
        func take(_ next: Content) -> Int {
            if content != next {
                content = next
                version += 1
            }
            return version
        }
    }

    var body: some View { Drawn(held: held, version: held.take(content)) }

    /// A reference and a number: their bytes are the same while the view is.
    private struct Drawn: View {
        let held: Held
        let version: Int

        var body: some View { held.content }
    }
}
