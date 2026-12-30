#if os(macOS)
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The settings lists as a controller walks them, on an iPad 13" and on iPhones (owner, 2026-12-13): a list opens at its
/// top with the first row and its heading in view, every focused row stays inside the list, and the last row brings the
/// list to its very end, so no fade lies over its glow.
@MainActor @Suite struct SettingsListScrollTests {
    nonisolated static let devices = TestDevice.all.filter { $0.name == "iPad landscape" || $0.name.hasPrefix("iPhone") }

    /// Runs the main loop until the list has laid out and scrolled after a press (reduced motion: at once): the focused row's
    /// frame has stayed the same for several turns. A fixed number of turns was too few on a loaded machine, where the
    /// scroll's jump landed after the check.
    private func layout(_ shell: ShellHarness) async {
        var last: CGRect?
        var stable = 0
        await shell.host.until {
            let now = frame(shell)?.row
            stable = now != nil && now == last ? stable + 1 : 0
            last = now
            return stable >= 6
        }
    }

    private func frame(_ shell: ShellHarness) -> (row: CGRect, list: CGRect)? {
        guard let id = shell.navigator.focus.focused, let row = shell.navigator.focus.registeredFrames[id],
              let list = shell.navigator.focus.registeredClips[id] else { return nil }
        return (row, list)
    }

    /// Walks the tab's rows from its first to its last and back: each focused row lies inside the list, the last one with the
    /// list scrolled to its end (more room under it than the scroll's margin), the first one where it opened.
    private func walk(_ shell: ShellHarness, _ name: String, heading: Bool = true) async {
        let scale = shell.host.stage.scale
        let after = SettingsLayout.listRoom(shell.host.stage.compact) * scale
        guard let first = frame(shell) else { Issue.record("\(name): no focused row"); return }
        // A tab's entries and a page named after its rows have no heading
        let over = heading ? SettingsLayout.sectionHeading : SettingsRowsRoom.top
        #expect(first.row.minY - first.list.minY >= over * scale - 1, "\(name): the first row opens under its heading")
        var last = first
        while true {
            let was = shell.focused
            shell.press(.down)
            await layout(shell)
            guard shell.focused != was, let now = frame(shell) else { break }
            #expect(now.row.minY >= now.list.minY - 1 && now.row.maxY <= now.list.maxY + 1, "\(name): \(shell.focused ?? "") inside the list")
            last = now
        }
        if last.row != first.row {
            #expect(last.list.maxY - last.row.maxY > after + 1, "\(name): the last row brings the list to its end")
        }
        while true {
            let was = shell.focused
            shell.press(.up)
            await layout(shell)
            guard shell.focused != was, let now = frame(shell) else { break }
            last = now
        }
        #expect(abs(last.row.minY - first.row.minY) < 1, "\(name): back at the first row, the list is at its top")
    }

    @Test(arguments: devices) func thePlayStationSettingsOpenAtTheTopAndReachEveryRow(_ d: TestDevice) async {
        let shell = ShellHarness(device: d, root: .playStationSettings(ps5: true))
        await shell.host.until { shell.focused == "list_resolution" && frame(shell) != nil }
        shell.letGatesPass()
        // The scroll has had its time: the first row is still where the list opened it
        let opened = frame(shell)
        await layout(shell)
        #expect(frame(shell)?.row == opened?.row, "\(d.name): the list did not scroll when it opened")
        for tab in PlayStationSettingsScreen.tabSections.indices {
            await walk(shell, "\(d.name) PS tab \(tab)", heading: tab != 3)
            shell.press(.nextTab)
            await layout(shell)
        }
    }

    /// Controls: an entry opens its page on the first row, the switch opens the advanced rows under it, and B leads back to the entry and then out.
    @Test(arguments: devices) func aSubpageOpensItsAdvancedRowsAndBackLeadsToItsEntry(_ d: TestDevice) async throws {
        let shell = ShellHarness(device: d, root: .settings)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) && frame(shell) != nil }
        shell.letGatesPass()
        shell.press(.nextTab)
        shell.press(.nextTab)
        shell.press(.nextTab)
        await layout(shell)
        #expect(shell.focused == ControlsPages.pc[0].entry)
        await walk(shell, "\(d.name) Controls", heading: false)
        let mouse = try #require(ControlsPages.pc.first { $0.id == ControlsPages.mouse })
        while shell.focused != mouse.entry {
            let was = shell.focused
            shell.press(.down)
            try #require(shell.focused != was, "\(d.name): the entry is there")
        }
        await layout(shell)
        shell.press(.accept)
        await layout(shell)
        #expect(shell.focused.map(mouse.keys.contains) == true, "\(d.name): on the page's first row, \(shell.focused ?? "")")
        while shell.focused != SettingsPage.advancedID {
            let was = shell.focused
            shell.press(.down)
            try #require(shell.focused != was)
        }
        await layout(shell)
        shell.press(.down)
        #expect(shell.focused == SettingsPage.advancedID, "\(d.name): closed, nothing is under the switch")
        shell.press(.accept)
        await layout(shell)
        #expect(shell.focused == SettingsPage.advancedID, "\(d.name): the focus stays on the switch")
        shell.press(.down)
        #expect(shell.focused.map(mouse.advanced.contains) == true, "\(d.name): open, the rows follow")
        await walkDown(shell, d.name)
        #expect(shell.focused == mouse.advanced.last, "\(d.name)")
        shell.press(.back)
        await layout(shell)
        #expect(shell.focused == mouse.entry, "\(d.name): back on the entry")
        let now = try #require(frame(shell))
        #expect(now.row.minY >= now.list.minY - 1 && now.row.maxY <= now.list.maxY + 1, "\(d.name): which is in sight")
        shell.press(.previousTab)
        shell.press(.nextTab)
        await layout(shell)
        #expect(shell.focused == ControlsPages.pc[0].entry, "\(d.name): Controls opens at its entries again")
    }

    private func walkDown(_ shell: ShellHarness, _ name: String) async {
        while true {
            let was = shell.focused
            shell.press(.down)
            await layout(shell)
            guard shell.focused != was, let now = frame(shell) else { break }
            #expect(now.row.minY >= now.list.minY - 1 && now.row.maxY <= now.list.maxY + 1, "\(name): \(shell.focused ?? "") inside the list")
        }
    }

    @Test(arguments: devices) func settingsOnAPCReachEveryRowOfItsStreamTab(_ d: TestDevice) async {
        let shell = ShellHarness(device: d, root: .settings)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) && frame(shell) != nil }
        shell.letGatesPass()
        await walk(shell, "\(d.name) Settings")
    }

    /// Every row of a console's settings has its title and its text, on a PS5 and on a PS4 (Controls → Rumble once showed an
    /// empty row under Controller rumble intensity).
    @Test func everyPlayStationRowHasATitle() {
        for ps5 in [true, false] {
            let screen = PlayStationSettingsScreen(focus: FocusModel(), navigator: Navigator(root: .start), ps5: ps5, supportsHDR: true)
            for tab in PlayStationSettingsScreen.tabSections.indices {
                for row in screen.rows(tab: tab) {
                    #expect(!row.label.isEmpty && !row.label.contains("_"), "PS\(ps5 ? 5 : 4) \(row.id)")
                    #expect(!row.help.isEmpty, "PS\(ps5 ? 5 : 4) \(row.id)")
                }
            }
        }
    }
}
#endif
