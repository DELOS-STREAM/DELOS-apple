#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// Liquid Glass in a layer of the edge dissolve sees no backdrop and turns grey (docs/ARCHITECTURE.md, "Edge dissolve"): the glass of a row
/// that scrolls stays out of every such layer. Counted, not looked at: what a layer makes of the glass differs by machine.
@MainActor @Suite struct DissolvingGlassTests {
    /// What glass [content] draws until its [focus] is laid out.
    private func glass(_ focus: FocusModel, items: Int, @ViewBuilder _ content: () -> some View) async -> GlassProbe {
        let phone = TestDevice.all[2], probe = GlassProbe()
        let host = ScreenHost(size: phone.size, safeArea: phone.safe, sizing: phone.sizing) {
            content().environment(\.delosColors, .playStation(dark: false)).environment(\.edgeBlur, 8).environment(\.glassProbe, probe)
        }
        _ = await host.settle(focus, atLeast: items)
        return probe
    }

    private func circles(_ focus: FocusModel, beside: Bool) -> some View {
        ForEach(0..<7, id: \.self) { index in
            FocusItem(id: "circle-\(index)", model: focus, action: {}) { focused in
                CircleItem(icon: Symbols.consolePs5, label: "PS5 \(index)", meta: "Paired", beside: beside, focused: focused)
            }
        }
    }

    /// The start screen's row with the labels beside the circles, and the plain row with them under.
    @Test(arguments: [true, false]) func aScrollingRowOfCirclesKeepsItsGlassLive(beside: Bool) async {
        let focus = FocusModel()
        let found = await glass(focus, items: 7) { CircleRow(beside: beside ? 132 : nil) { circles(focus, beside: beside) } }
        if #available(macOS 26, *) { #expect(found.live >= 7) }
        #expect(found.layered == 0)
    }

    /// The counter sees the fault: the same circles in a scroll view that dissolves its content as one.
    @Test func glassInAWholeDissolvingRowIsFound() async {
        guard #available(macOS 26, *) else { return }
        let focus = FocusModel()
        let found = await glass(focus, items: 7) { FocusScroll(axis: .horizontal) { HStack { circles(focus, beside: true) } } }
        #expect(found.layered >= 7)
    }
}
#endif
