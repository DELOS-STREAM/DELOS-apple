#if DELOS_XBOX
import Foundation
import Synchronization

/// Which region of the cloud plays (XboxRegions.kt): the service's default, or the one the player chose (``XboxStore/server``) among those his login
/// lists. The login states that no region may be chosen, and the service starts and plays there all the same (a stream in Virginia, 2026-12-29). One that
/// refuses a start is left alone for ``refusedMs``, and the default plays; that is known for this run of the app only.
enum XboxRegions {
    static let refusedMs: Int64 = 30 * 60_000
    /// What may only be true of a region that was chosen: the service's default gets a try.
    static let refusals: Set<XboxFailure> = [.refused, .cannotStart, .serviceDown, .unreadable]
    private static let refused = Mutex<[String: Int64]>([:])

    static func home(_ regions: [XboxRegion]) -> XboxRegion { regions.first(where: \.isDefault) ?? regions[0] }

    static func of(_ regions: [XboxRegion], _ chosen: String?, _ now: Int64) -> XboxRegion {
        regions.first { $0.name == chosen }.flatMap { rests($0.name, now) ? nil : $0 } ?? home(regions)
    }

    static func refuse(_ region: XboxRegion, _ now: Int64) { refused.withLock { $0[region.name] = now } }

    /// Whether `name` refused a start a short while ago.
    static func rests(_ name: String, _ now: Int64) -> Bool { refused.withLock { $0[name].map { now < $0 + refusedMs } ?? false } }

    /// The player chose anew: every region may be tried again.
    static func rested() { refused.withLock { $0 = [:] } }
}
#endif
