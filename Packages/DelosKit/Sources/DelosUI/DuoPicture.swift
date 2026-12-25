import SwiftUI

/// A picture of a part of the window as it is on the screen now, for what is laid out anew at once while iPhone Duo's picture unfolds: the old one
/// leaves as a picture, as the system does it when an app's window changes. No other device has one.
@MainActor
struct DuoPicture {
    let id = UUID()
    /// Points of the window.
    let rect: CGRect
    #if os(iOS)
    fileprivate let view: UIView
    #endif
}

#if os(iOS)
/// Takes the pictures: it knows the window from a view of its own in it (``DuoCameraView``).
@MainActor final class DuoCamera {
    fileprivate weak var eye: UIView?

    func picture(of rect: CGRect) -> DuoPicture? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        // What was last drawn: the new layout is not on the screen yet
        return eye?.window?.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero).map { DuoPicture(rect: rect, view: $0) }
    }
}

struct DuoCameraView: UIViewRepresentable {
    let camera: DuoCamera

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        camera.eye = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

struct DuoPictureView: UIViewRepresentable {
    let picture: DuoPicture

    func makeUIView(context: Context) -> UIView { picture.view }
    func updateUIView(_ view: UIView, context: Context) {}
}
#else
@MainActor final class DuoCamera {
    func picture(of rect: CGRect) -> DuoPicture? { nil }
}

struct DuoCameraView: View {
    let camera: DuoCamera
    var body: some View { Color.clear }
}

struct DuoPictureView: View {
    let picture: DuoPicture
    var body: some View { Color.clear }
}
#endif
