#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// A placed ``TabRow`` is placed by its labelled width whatever form it was drawn in before: on the iPhone the artwork's tabs, first
/// drawn collapsed and scrolling while the stage settled, kept the collapsed width's placement when they showed their labels in a room
/// they fit and ran past the screen's right edge with Logo and R1 (2026-12-19). Each row goes from one form to the other (collapsed
/// and scrolling, then labelled in a wide room; and back) and is checked against the same tabs laid out at their own width, both as a
/// free-standing and as an anchored row.
@MainActor @Suite struct TabRowPlacementTests {
    /// The largest iPhone in landscape (``TestPanels/iPhones``): a compact stage, where a free-standing row scrolls in its room
    /// rather than spilling.
    static let panel = TestPanels.iPhones[0]
    static let sizing = StageSizing(mmPerPoint: PanelSize.mmPerPoint(panel.device, model: panel.model, pixelsPerPoint: panel.pixelsPerPoint))
    static let stage = panel.stage()
    static let tabs = ArtworkTab.allCases.map { TabSpec(id: $0, icon: $0.icon, label: $0.label) }

    @Observable final class Row {
        var collapse = true
        var left: Double
        var placement: TabRowLayout.Placement?
        init(left: Double) { self.left = left }
    }

    /// The labelled row's own width in stage px.
    private func labelledWidth() async -> Double {
        var width = 0.0
        let host = ScreenHost(size: Self.panel.points, safeArea: Self.panel.safe, sizing: Self.sizing) {
            TabRow(tabs: Self.tabs, selected: .cover, focus: FocusModel(), focusID: { "t\($0)" }, inline: true) { _ in }
                .fixedSize()
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        }
        #expect(await host.until { width > 0 })
        return width / host.stage.scale
    }

    /// The placement of a row ending at [right] (stage px), drawn collapsed from [from] first and then with its labels from [left],
    /// once [expected] holds and a few turns of the main loop later (a stale measurement would place it again there).
    private func placement(from: Double, left: Double, right: Double, anchored: Bool,
                           expected: @escaping (TabRowLayout.Placement) -> Bool) async -> TabRowLayout.Placement? {
        let row = Row(left: from)
        let host = ScreenHost(size: Self.panel.points, safeArea: Self.panel.safe, sizing: Self.sizing) {
            TabRowHost(row: row, right: right, anchored: anchored)
        }
        #expect(await host.until { row.placement != nil })
        var settle = 0
        _ = await host.until { settle += 1; return settle > 10 }
        row.collapse = false
        row.left = left
        #expect(await host.until { row.placement.map(expected) ?? false }, "placed \(String(describing: row.placement))")
        var turns = 0
        _ = await host.until { turns += 1; return turns > 30 }
        return row.placement
    }

    @Test(arguments: [false, true]) func aRowThatFitsEndsAtItsRightEdge(anchored: Bool) async throws {
        #expect(Self.stage.compact)
        let width = await labelledWidth()
        let right = Self.stage.width - 60, left = right - width - 100
        // Collapsed in a room too narrow even for the icons: it scrolls first
        let from = right - width * 0.2
        func flush(_ p: TabRowLayout.Placement) -> Bool { !p.scrolls && abs(p.x + width - ShoulderLabel.outset - right) < 1 }
        let placed = try #require(await placement(from: from, left: left, right: right, anchored: anchored, expected: flush))
        #expect(flush(placed), "x \(placed.x), row \(width)")
    }

    @Test(arguments: [false, true]) func aRowWiderThanItsRoomScrollsInIt(anchored: Bool) async throws {
        let width = await labelledWidth()
        let right = Self.stage.width - 60, left = right - width * 0.6
        // Collapsed in a wide room: it fits first
        let from = right - width - 100
        func scrolls(_ p: TabRowLayout.Placement) -> Bool {
            p.scrolls && abs(p.x - (left - ShoulderLabel.outset)) < 1 && p.x + p.width <= right + ShoulderLabel.outset + 1
        }
        let placed = try #require(await placement(from: from, left: left, right: right, anchored: anchored, expected: scrolls))
        #expect(scrolls(placed), "x \(placed.x), width \(placed.width), row \(width)")
    }
}

private struct TabRowHost: View {
    let row: TabRowPlacementTests.Row
    let right: Double
    let anchored: Bool
    @State private var focus = FocusModel()

    var body: some View {
        TabRow(tabs: TabRowPlacementTests.tabs, selected: .cover, focus: focus, focusID: { "t\($0)" }, collapse: row.collapse,
               left: row.left, right: right, centred: false, onPlace: { row.placement = $0 }, anchored: anchored) { _ in }
    }
}
#endif
