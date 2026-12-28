#if DEBUG
import Foundation
import SwiftUI

/// iPhone Duo's window as -DelosDuoPose and the `duo-…` commands say it, reported in the real one's place (``DuoProbe``): `simctl` folds no device.
/// The windows are the device's as measured (iOS 27.2).
@MainActor enum DemoDuo {
    static var window: DuoWindow? = DemoHarness.on ? UserDefaults.standard.string(forKey: "DelosDuoPose").flatMap { window($0) } : nil

    static func window(_ pose: String) -> DuoWindow? {
        func inner(_ width: Double, _ height: Double, active: Bool) -> DuoWindow {
            let fold = width > height ? CGRect(x: 455.5, y: 0, width: 40, height: 669) : CGRect(x: 0, y: 455.5, width: 669, height: 40)
            return DuoWindow(size: CGSize(width: width, height: height), safe: SwiftUI.EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
                             fold: DuoFold(rect: fold, active: active))
        }
        switch pose {
        case "closed": return DuoWindow(size: CGSize(width: 466, height: 678), safe: SwiftUI.EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), cameraBottom: 82)
        case "tent": return DuoWindow(size: CGSize(width: 678, height: 466), safe: SwiftUI.EdgeInsets(top: 0, leading: 84, bottom: 21, trailing: 0))
        case "open": return inner(951, 669, active: false)
        case "book": return inner(951, 669, active: true)
        case "clamshell": return inner(669, 951, active: true)
        case "tall": return inner(669, 951, active: false)
        default: return nil
        }
    }
}

#if os(iOS)
/// The said window at the real one's top left, as large as it: the travel between two poses reckons from the window's corner.
struct DemoDuoFrame: ViewModifier {
    func body(content: Content) -> some View {
        let size = DemoDuo.window == nil ? nil : DuoDevice.shared.window?.size
        content
            .frame(width: size?.width, height: size?.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: size == nil ? .center : .topLeading)
            .ignoresSafeArea(edges: size == nil ? [] : .all)
    }
}
#endif
#endif
