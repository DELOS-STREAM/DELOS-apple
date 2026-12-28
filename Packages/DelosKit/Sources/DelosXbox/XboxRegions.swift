#if DELOS_XBOX
import Foundation
import Synchronization

/// Which region of the cloud plays (XboxRegions.kt): the service's default, or the one the player chose among those his login lists. One that
/// refuses a start is left alone for ``refusedMs``, and the default plays. Kept for this run of the app only.
package enum XboxRegions {
    static let refusedMs: Int64 = 30 * 60_000

    private struct State {
        var chosen: String?
        var refused: [String: Int64] = [:]
    }

    private static let state = Mutex(State())

    /// The chosen region's name; nil: the service's default.
    package static var chosen: String? {
        get { state.withLock { $0.chosen } }
        set { state.withLock { $0 = State(chosen: newValue) } }
    }

    static func of(_ regions: [XboxRegion], _ now: Int64) -> XboxRegion {
        let standard = regions.first(where: \.isDefault) ?? regions[0]
        return state.withLock { state in
            guard let wanted = regions.first(where: { $0.name == state.chosen }) else { return standard }
            return state.refused[wanted.name].map { now < $0 + refusedMs } == true ? standard : wanted
        }
    }

    static func refuse(_ region: XboxRegion, _ now: Int64) { state.withLock { $0.refused[region.name] = now } }
}
#endif
