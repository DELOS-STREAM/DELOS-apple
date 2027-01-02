import SwiftUI

/// Keeps the stream menu's views while the game plays. Building eleven tiles and their glass in the frame the menu opens in held an iPhone 14 Pro Max
/// for 100 ms, over a running stream. The menu is made once the stream has settled, a part at a time, and stays after it closed.
///
/// Unseen it is a hidden view in a graph of its own (``OwnGraph/asleep``): it is not drawn, samples no glass, has nothing that moves and hears nothing of
/// the stream screen. Shown, its movement is not charged for the stream's views, nor they for its.
///
/// Apple TV's focus engine moves through one view tree, iPhone Duo's menu travels with the window and an older device has little memory (``LightLook``):
/// there the menu is made as it opens. So it is after a memory warning.
struct StreamMenuKeeper: View {
    /// It is open, or leaves.
    let shown: Bool
    /// The picture stands.
    let settled: Bool
    /// How long the stream has the device for itself first.
    var wait = Duration.seconds(5)
    let menu: StreamMenu
    @State private var parts = StreamMenuParts()
    @State private var kept = false
    @State private var short = false

    private var keeps: Bool {
        #if os(tvOS)
        false
        #else
        menu.duo == nil && !LightLook.on
        #endif
    }

    private struct Ahead: Equatable {
        let settled: Bool
        let shown: Bool
    }

    var body: some View {
        ZStack {
            if !keeps {
                if shown { menu }
            } else if shown || kept {
                OwnGraph(fills: true, hidden: !shown) { waiting(menu) }
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
            }
        }
        .onChange(of: shown, initial: true) { _, now in
            if now {
                if parts.count != .max { parts.count = .max }
                if parts.page { parts.page = false }
                kept = !short
            }
            if parts.sight.seen != now { parts.sight.seen = now }
        }
        .onReceive(NotificationCenter.default.publisher(for: MemoryWarning.name)) { _ in (short, kept) = (true, false) }
        .task(id: Ahead(settled: settled, shown: shown)) {
            guard keeps, settled, !shown, !short, parts.count != .max, (try? await Task.sleep(for: wait)) != nil else { return }
            kept = true
            let last = StreamMenuParts.caption(tiles: menu.controller.tiles.count) + 1
            while parts.count < last {
                // It may have been opened meanwhile
                guard (try? await Task.sleep(for: PlayerRest.step)) != nil, parts.count < last else { return }
                parts.count += 1
            }
            // A page's card and rows once, for what its first opening would load
            parts.page = true
            guard (try? await Task.sleep(for: .milliseconds(600))) != nil, parts.page else { return }
            parts.page = false
            parts.count = .max
        }
    }

    private func waiting(_ menu: StreamMenu) -> some View {
        var menu = menu
        menu.parts = parts
        return menu.environment(\.pageSight, parts.sight)
    }
}

/// What of the stream menu is there while it is made ahead: the tiles in their order, then the rest.
@MainActor @Observable
final class StreamMenuParts {
    var count = 0
    /// A page of it too.
    var page = false
    /// What moves by itself asks it (``Unseen``).
    @ObservationIgnored let sight = PageSight(seen: false)

    static func plates(tiles: Int) -> Int { tiles }
    static func head(tiles: Int) -> Int { tiles + 1 }
    static func caption(tiles: Int) -> Int { tiles + 2 }
}
