import Foundation

/// Which games Home's info block and game background follow the focus to (`HomeScreen.kt · GameLibrary`'s `rested`, `FocusedGameInfo`):
///
/// - A held direction runs through the row (``HoldPace/holding``): both stay at the game it left, so nothing is looked up, decoded,
///   blurred or laid out for the games it passes, and quiet bars stand in place of the block (``passing``); the released game enters.
/// - Quick single presses (``Motion/infoHoldStep``): the block keeps its game until no step came for ``Motion/infoHoldSettle`` ms
///   (owner, 2026-12-21, DELOS-apple#102), without bars.
///
/// The library's body asks it (``update(focused:index:ids:holding:now:)``), so a passed game is not even drawn once.
@MainActor
final class HomeFollow {
    /// The game the focus rests on: what is looked up, and whose background shows (`rested`).
    private(set) var rested: Int?
    /// The game of the info block.
    private(set) var shown: Int?
    /// The focus runs past games: bars instead of the block's content.
    private(set) var passing = false
    /// Which way the title and the info row slide to the shown game (``Motion/infoTravel(from:to:slides:)``).
    private(set) var travel = 0
    /// A run of quick single presses is going on.
    private(set) var settling = false
    private var focused: Int?
    private var shownIndex = -1
    private var lastStep = Date.distantPast

    /// The focus is moving on and has not come to rest: what follows it with an animation of its own waits (``EnvironmentValues/focusRun``).
    var running: Bool { passing || settling }

    /// The focus is on the game [focused], cover [index] of the library [ids].
    func update(focused: Int, index: Int, ids: [Int], holding: Bool, slides: Bool, now: Date = .now) {
        if let old = self.focused, old != focused {
            settling = !holding && ids.contains(old) && now.timeIntervalSince(lastStep) * 1000 < Motion.infoHoldStep
            lastStep = now
        }
        self.focused = focused
        if !holding || rested.map({ !ids.contains($0) }) ?? true { rested = focused }
        if holding, let shown, ids.contains(shown) {
            if shown != focused { passing = true }
            return
        }
        passing = false
        guard !settling else { return }
        if shown != focused { travel = Motion.infoTravel(from: shown == nil ? -1 : shownIndex, to: index, slides: slides) }
        shown = focused
        shownIndex = index
    }

    /// No quick press came for a while: the next ``update(focused:index:ids:holding:slides:now:)`` shows the focused game.
    func settle() { settling = false }
}
