import SwiftUI

/// The scroll of iPhone Duo's settings list with its focus (``DuoRows``). The rows' layout takes it over: it puts them, the plate among them, where
/// they will be seen once the list has scrolled, so the scroll is part of the one way each of them goes. The scroll view then moves there at once
/// (``land(_:)``), and the rows back by as much, which nobody sees.
@MainActor @Observable
final class SettingsListTravel {
    /// How far the layout has taken the rows and the scroll view has followed, all moves added up.
    private(set) var distance = 0.0
    /// The times the player took the list: until the focus moves again, its layout leaves it where it is.
    private(set) var touches = 0
    /// Where the scroll view is and how high.
    @ObservationIgnored private(set) var offset = 0.0
    @ObservationIgnored private(set) var viewport = 0.0
    /// The focus moves the list, not the player.
    @ObservationIgnored var leads = false
    /// Moved directly: SwiftUI's scroll position reaches it a frame later than the rows.
    @ObservationIgnored weak var scroll: PlatformScrollView?

    /// The layout has the rows [taken] further up, all moves added up: the scroll view follows.
    func land(_ taken: Double) {
        let way = taken - distance
        guard abs(way) > 0.01 else { return }
        scroll?.scroll(down: way)
        offset += way
        distance = taken
    }

    /// The scroll view reports where it is. Where nobody scrolled it, a list that got shorter took it along: the rows stay where they are seen.
    func report(_ metrics: SettingsScrollMetrics) {
        if leads, abs(metrics.offset - offset) > 0.01 { distance += metrics.offset - offset }
        offset = metrics.offset
        viewport = metrics.viewport
    }

    /// The player scrolls the list.
    func playerScrolls() {
        leads = false
        touches += 1
    }
}

extension EnvironmentValues {
    /// The scroll of the list these rows lie in, where their layout takes it over (``SettingsListTravel``).
    @Entry var settingsListTravel: SettingsListTravel?
}
