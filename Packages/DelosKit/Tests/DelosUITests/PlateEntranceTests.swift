#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// The plate of a settings list that comes in with its focused row (owner, 2026-12-30: the first row's plate was dark at first and then changed to the
/// palette's): Liquid Glass sees no background in a row's fading layer, so none is drawn there.
@MainActor @Suite struct PlateEntranceTests {
    @Test func thePlateOfAnEnteringRowIsLiveGlassFromTheStart() async {
        guard #available(macOS 26, *), !LightLook.on else { return }
        let device = TestDevice.all[0], probe = GlassProbe(), focus = FocusModel(initial: "row-0")
        let rows = (0..<3).map { SettingRow(id: "row-\($0)", tab: .stream, section: "", icon: Symbols.info, label: "Row \($0)", value: .toggle(true), help: "", note: nil) }
        let host = ScreenHost(size: device.size, safeArea: device.safe, sizing: device.sizing) {
            SettingsRows(rows: rows, focus: focus) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    FocusItem(id: row.id, model: focus, action: {}) { SettingRowView(row: row, focused: $0, hostedPlate: true, entrance: index) }
                }
            }
            .entranceScope()
            .environment(\.glassProbe, probe)
        }
        _ = await host.settle(focus, atLeast: 3)
        #expect(probe.live > 0 && probe.layered == 0)
        // To the end of the entrance: the same plate stays, nothing takes over from it
        try? await Task.sleep(for: .milliseconds(900))
        #expect(await host.until { probe.live > 0 } && probe.layered == 0)
    }

    /// The plate comes in on the row's clock: with nobody's entrance it is there, with one from when that begins, and a finished one never hides it.
    @Test func thePlateComesWithItsRow() {
        let entrance = EntrancePresentation()
        #expect(entrance.active && !entrance.entered)
        entrance.enter()
        #expect(entrance.active && entrance.entered)
        let late = EntrancePresentation()
        late.finish()
        #expect(!late.active && late.entered)
    }
}
#endif
