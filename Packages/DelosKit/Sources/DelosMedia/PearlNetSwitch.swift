import Synchronization

/// DELOS Pearl's net comparison switch, debug builds only (Android `PearlNetSwitch.kt`, docs/PEARL.md "Nacre" there): the
/// stream menu's DELOS Pearl page offers "Pearl net: Nacre / gq1 (old)" so the new net can be compared with the previous
/// one, gq1, live in a stream. Pearl starts again with the chosen net at its next picture. Off (Nacre) at every start;
/// release builds have no gq1 and always run Nacre. To be removed once the comparison is done.
public enum PearlNetSwitch {
    private static let old = Mutex(false)

    /// Whether Pearl runs gq1 instead of Nacre: never in a release build.
    public static var oldNet: Bool {
        #if DEBUG
        old.withLock { $0 }
        #else
        false
        #endif
    }

    /// Picks gq1 (`oldNet` true) or Nacre; ignored in a release build.
    public static func setOldNet(_ oldNet: Bool) { old.withLock { $0 = oldNet } }
}
