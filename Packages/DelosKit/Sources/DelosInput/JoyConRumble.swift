import Foundation
import GameController

/// Rumble for a left and a right Joy-Con played as one controller (`JoyConRumble`, JoyConRumble.java of DELOS for
/// Android): two halves with the same controller number, or the system's combined Joy-Con pair (one ``GCController``
/// whose left and right handles are the two halves). Each half has one motor, and the host's low value drives one hand and
/// the high value the other, so a game that rumbles mostly one motor shook only one hand. Each half instead gets the
/// stronger of the two values: both vibrate whenever the game rumbles. A single Joy-Con and every other controller keep
/// the host's values.
enum JoyConRumble {
    enum Half: Equatable { case left, right, pair }

    /// Which Joy-Con [productCategory] or [vendorName] names (the system calls them "Joy-Con (L)", "Joy-Con (R)" and
    /// "Joy-Con (L/R)", with or without "Nintendo Switch" before; Apple publishes no constant for them), nil for any other
    /// controller. Android tells them by USB ids (Nintendo 0x057e, 0x2006 and 0x2007), which GameController does not expose.
    static func half(productCategory: String, vendorName: String?) -> Half? {
        for name in [productCategory, vendorName ?? ""] {
            let text = name.lowercased()
            guard text.contains("joy-con") || text.contains("joycon") else { continue }
            if text.contains("(l/r)") || text.contains("(l+r)") { return .pair }
            if text.contains("(l)") { return .left }
            if text.contains("(r)") { return .right }
        }
        return nil
    }

    @MainActor static func half(of controller: GCController) -> Half? {
        half(productCategory: controller.productCategory, vendorName: controller.vendorName)
    }

    /// The pads of one controller number play as a Joy-Con pair (`isJoyConPair`, ControllerHandler.java:2495-2506): a left
    /// and a right half, or the combined pair.
    static func isPair(_ halves: [Half?]) -> Bool {
        halves.contains(.pair) || (halves.contains(.left) && halves.contains(.right))
    }

    /// The stronger of the low and high motor values, for both motors of a pair's half (`stronger`).
    static func stronger(_ low: UInt16, _ high: UInt16) -> UInt16 { max(low, high) }
}
