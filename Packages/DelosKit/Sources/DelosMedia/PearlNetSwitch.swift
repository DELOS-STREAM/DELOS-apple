import Synchronization

/// DELOS Pearl's net comparison switch, debug builds only (Android `PearlNetSwitch.kt`, docs/PEARL.md "Nacre" there): the
/// stream menu's DELOS Pearl page offers "Pearl net: Nacre 2 / Nacre 2 faithful / gq1 (old)" so the owner can compare the
/// shipped net with the faithful variant and the previous net, gq1, live in a stream. Pearl starts again with the chosen
/// net at its next picture. Nacre 2 at every start; release builds have neither of the other two and always run Nacre 2.
/// To be removed once the comparison is done.
public enum PearlNetSwitch {
    /// The nets the switch offers, in the row's order (Android `NACRE`, `FAITHFUL`, `OLD`).
    public static let nacre = 0, faithful = 1, old = 2

    private static let choice = Mutex(nacre)

    /// The net Pearl runs (``nacre``, ``faithful`` or ``old``): always ``nacre`` in a release build.
    public static var net: Int {
        #if DEBUG
        choice.withLock { $0 }
        #else
        nacre
        #endif
    }

    /// Picks the net Pearl runs; ignored in a release build.
    public static func setNet(_ net: Int) { choice.withLock { $0 = min(max(net, nacre), old) } }
}
