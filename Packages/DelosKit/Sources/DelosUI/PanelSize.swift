import Foundation
#if os(iOS)
import UIKit
#endif

/// The physical size of a point on the window's panel, for the stage's physical sizing (``Stage``,
/// ``StageSizing/mmPerPoint``; Android `ui/PanelSize.kt`, `ui/PanelFacts.android.kt`). Only a panel held in the hands
/// counts: an iPhone or an iPad. Apple TV and a Mac are looked at from further away and keep the stage of points alone.
///
/// Android reads the panel's real dpi. Apple publishes no API for it, so the size comes from the panel's published pixel
/// density (Apple's tech specs) by model identifier, and a point is `nativeScale` of those pixels:
///
/// | Panel | ppi | Models (iOS 18 and later) |
/// |---|---|---|
/// | iPhone @3x, 5.4 in | 476 | 12 mini, 13 mini |
/// | iPhone @3x, 5.8 / 6.5 in and 6.7 in until 2022 | 458 | XS, XS Max, 11 Pro, 11 Pro Max, 12 Pro Max, 13 Pro Max, 14 Plus |
/// | iPhone @3x, every other | 460 | 12, 12 Pro, 13, 13 Pro, 14, 14 Pro, 14 Pro Max and every later one |
/// | iPhone @2x | 326 | XR, 11, SE 2nd and 3rd generation |
/// | iPad mini | 326 | 5th, 6th generation, A17 Pro, A20 Pro |
/// | iPad | 264 | every other |
///
/// A model the table does not name (a later one) takes the most common panel of its class: 460 ppi for an @3x iPhone,
/// 326 for an @2x one, 264 for an iPad.
///
/// Android's believability checks (``PanelSize`` there: 2.5–13 in across, axes and reported density agreeing) guard
/// against wrong vendor reports and have nothing to check here; the 13-inch iPad Pro (13.03 in by its pixels) counts as
/// held in the hands.
enum PanelSize {
    static let mmPerInch = 25.4

    /// The most common panel of each class, for a model the tables do not name.
    static let phone3xPpi = 460.0
    static let phone2xPpi = 326.0
    static let padPpi = 264.0

    /// The iPhones whose panel is not ``phone3xPpi`` or ``phone2xPpi`` (the table above).
    static let phonePpi: [String: Double] = [
        // 12 mini, 13 mini
        "iPhone13,1": 476, "iPhone14,4": 476,
        // XS, XS Max, 11 Pro, 11 Pro Max, 12 Pro Max, 13 Pro Max, 14 Plus
        "iPhone11,2": 458, "iPhone11,4": 458, "iPhone11,6": 458, "iPhone12,3": 458, "iPhone12,5": 458, "iPhone13,4": 458,
        "iPhone14,3": 458, "iPhone14,8": 458,
    ]

    /// The iPad mini models that run iPadOS 18 (5th generation, 6th generation, A17 Pro, A20 Pro): their panel has the iPhone's
    /// 326 ppi, so a point is smaller than on every other iPad.
    static let padMiniModels: Set<String> = ["iPad11,1", "iPad11,2", "iPad14,1", "iPad14,2", "iPad16,1", "iPad16,2", "iPad19,1", "iPad19,2"]

    /// The device classes that size the stage physically.
    enum DeviceClass: Equatable, Sendable {
        case phone, pad, other
    }

    /// Pixels per inch of the panel of a [device] of model identifier [model] (`iPhone15,3`) whose points are
    /// [pixelsPerPoint] of its pixels (`UIScreen.nativeScale`); nil where the panel is not held in the hands.
    static func ppi(_ device: DeviceClass, model: String, pixelsPerPoint: Double) -> Double? {
        switch device {
        case .phone: phonePpi[model] ?? (pixelsPerPoint >= 3 ? phone3xPpi : phone2xPpi)
        case .pad: padMiniModels.contains(model) ? phone2xPpi : padPpi
        case .other: nil
        }
    }

    /// Millimetres per point of a [device] of model [model] whose points are [pixelsPerPoint] panel pixels.
    static func mmPerPoint(_ device: DeviceClass, model: String, pixelsPerPoint: Double) -> Double? {
        ppi(device, model: model, pixelsPerPoint: pixelsPerPoint).map { mmPerInch * pixelsPerPoint / $0 }
    }

    /// Millimetres per point on this device's panel; [displayScale] (the window's, from the environment) re-reads it when the
    /// window moves to another screen. A point is `nativeScale` panel pixels (Display Zoom and a downsampled panel draw a
    /// point at more or fewer pixels than `displayScale`).
    @MainActor
    static func current(displayScale: Double) -> Double? {
        #if os(iOS)
        // The iPhone and iPad app running on a Mac reports the iPad's class, its window is on a monitor
        let device: DeviceClass = if ProcessInfo.processInfo.isiOSAppOnMac { .other } else {
            switch UIDevice.current.userInterfaceIdiom {
            case .phone: .phone
            case .pad: .pad
            default: .other
            }
        }
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        let native = scene?.screen.nativeScale ?? 0
        return mmPerPoint(device, model: modelIdentifier, pixelsPerPoint: native > 0 ? native : displayScale)
        #else
        return nil
        #endif
    }

    /// The short side of the device's own screen, millimetres, known before any window is there; nil as ``current(displayScale:)``.
    @MainActor
    static var shortSide: Double? {
        #if os(iOS)
        let size = UIScreen.main.nativeBounds.size, scale = UIScreen.main.nativeScale
        return scale > 0 ? current(displayScale: scale).map { min(size.width, size.height) / scale * $0 } : nil
        #else
        return nil
        #endif
    }

    /// The model identifier (`iPhone15,3`, `iPad16,1`); a simulator reports the simulated device's.
    static let modelIdentifier: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()
}
