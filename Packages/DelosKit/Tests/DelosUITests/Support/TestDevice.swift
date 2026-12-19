#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// A device's window: its size and safe area in points, and its panel's size (``StageSizing``) as the app reads it there, so the
/// stage is the device's own: an iPhone's landscape stage is compact, as on the iPhone, not a short window of unknown size.
struct TestDevice: Sendable, CustomTestStringConvertible {
    let name: String
    let size: CGSize
    let safe: EdgeInsets
    var sizing = StageSizing()
    var testDescription: String { name }

    /// The 13 in iPad Pro (iPad16,5) and the 6.7 in iPhone 15 Pro Max (iPhone16,2); Apple TV's panel size is unknown.
    private static let iPad = StageSizing(mmPerPoint: PanelSize.mmPerPoint(.pad, model: "iPad16,5", pixelsPerPoint: 2))
    private static let iPhone = StageSizing(mmPerPoint: PanelSize.mmPerPoint(.phone, model: "iPhone16,2", pixelsPerPoint: 3))

    static let all = [
        TestDevice(name: "iPad landscape", size: CGSize(width: 1376, height: 1032), safe: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), sizing: iPad),
        TestDevice(name: "iPad portrait", size: CGSize(width: 1032, height: 1376), safe: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), sizing: iPad),
        TestDevice(name: "iPhone landscape", size: CGSize(width: 932, height: 430), safe: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59), sizing: iPhone),
        TestDevice(name: "iPhone portrait", size: CGSize(width: 430, height: 932), safe: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0), sizing: iPhone),
        TestDevice(name: "Apple TV", size: CGSize(width: 1920, height: 1080), safe: EdgeInsets(top: 60, leading: 90, bottom: 60, trailing: 90)),
    ]
}

#endif
