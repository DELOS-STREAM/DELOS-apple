import Testing
@testable import DelosUI

/// A settings list fades alike at its top and bottom (Android SettingsListFadeTest; owner, 2026-12-15), and the focused row it
/// brings into view stays clear of both fades, at least 20 px from where each fade ends, on the tall lists and the compact ones.
@Suite struct SettingsListFadeTests {
    private let container = 688.0
    private let row = 90.0

    /// Where a row at [offset] (in the viewport) lies once the list, resting in the middle of a long content, has brought it into view.
    private func shown(_ offset: Double, compact: Bool) -> Double {
        let room = SettingsLayout.listRoom(compact)
        let current = 1000.0
        let next = SettingsScrollMotion.target(rowTop: current + offset, rowBottom: current + offset + row, current: current,
                                               viewport: container, maxOffset: 5000, before: room, after: room) ?? current
        return offset - (next - current)
    }

    @Test func aRowFocusedUnderEitherFadeIsBroughtClearOfIt() {
        for compact in [false, true] {
            let fade = SettingsLayout.listFade(compact)
            // From under the top fade (going up) and from under the bottom fade (going down)
            for offset in [-40, 0, fade / 2, container - fade / 2 - row, container - row, container + 40] {
                let at = shown(offset, compact: compact)
                #expect(at >= fade + 20, "compact \(compact), from \(offset): top \(at)")
                #expect(at + row <= container - fade - 20, "compact \(compact), from \(offset): bottom \(at + row)")
            }
        }
    }

    @Test func aRowClearOfTheFadesStaysWhereItIs() {
        for compact in [false, true] {
            let room = SettingsLayout.listRoom(compact)
            #expect(shown(room, compact: compact) == room)
            #expect(shown(container - room - row, compact: compact) == container - room - row)
        }
    }
}
