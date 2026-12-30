#if os(macOS)
import CoreGraphics
import DelosData
import Testing
@testable import DelosUI

/// R1 to the next tab of a settings list: the controller walks the new tab's rows only. The rows of the tab before stay
/// registered while they fade out (and a drawing may never report its leaving); Down from the new tab's last row once landed
/// on one of them, out of sight (PlayStation settings, Controls to Audio).
@MainActor @Suite struct SettingsTabSwitchTests {
    private func turns(_ shell: ShellHarness, _ count: Int) async {
        var n = 0
        await shell.host.until { n += 1; return n > count }
    }

    /// Down until the focus stays, a few turns of the main loop apart (the old tab is still fading): the rows it went through.
    private func walkDown(_ shell: ShellHarness) async -> [String] {
        var seen: [String] = []
        for _ in 0..<40 {
            let was = shell.focused
            shell.press(.down)
            await turns(shell, 4)
            guard let now = shell.focused, now != was else { break }
            seen.append(now)
        }
        return seen
    }

    /// Walks every tab down after an R1 and checks it never reaches a row of a tab before it.
    private func switchTabs(_ shell: ShellHarness, tabs: Int, _ name: String) async {
        shell.letGatesPass()
        await turns(shell, 20)
        var before = Set(await walkDown(shell))
        for tab in 1..<tabs {
            shell.press(.nextTab)
            // While the tab before leaves (``TabTurn``, Motion.infoOut) the moves wait: Down neither reaches its rows nor the header.
            // Down goes right after R1, while the leave surely runs: a few turns of the loop in between outlast the 120 ms leave on
            // a busy machine, and Down then rightly reached the new tab's rows
            let was = shell.focused
            shell.press(.down)
            await turns(shell, 4)
            #expect(shell.focused == was, "\(name) tab \(tab): a move while the tab before leaves went to \(String(describing: shell.focused))")
            // The new tab's content in, its rows take the moves
            try? await Task.sleep(for: .milliseconds(Int(Motion.infoOut) * 3))
            await turns(shell, 4)
            let rows = await walkDown(shell)
            // A console's Devices has one row
            #expect(!rows.isEmpty || shell.focused == "console_add", "\(name) tab \(tab): no row of the new tab reached")
            let stale = rows.filter(before.contains)
            #expect(stale.isEmpty, "\(name) tab \(tab): reached \(stale) of the tab before")
            before = Set(rows)
        }
    }

    @Test func playStationSettingsWalkOnlyTheTabShown() async {
        let shell = ShellHarness(device: TestDevice.all.first { $0.name == "iPhone landscape" } ?? TestDevice.all[0],
                                 root: .playStationSettings(ps5: true))
        await shell.host.until { shell.focused == "list_resolution" }
        await switchTabs(shell, tabs: SettingsTab.on(.playStation).count, "PlayStation settings")
    }

    @Test func pcSettingsWalkOnlyTheTabShown() async {
        let shell = ShellHarness(root: .settings)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) }
        await switchTabs(shell, tabs: 4, "Settings")
    }

    @Test func appSettingsWalkOnlyTheTabShown() async {
        let shell = ShellHarness(root: .appSettings(hostID: ShellFixture.hostID, appID: 10))
        await shell.host.until { shell.focused == GameSettingsScreen.firstFocus() }
        await switchTabs(shell, tabs: GameSettingsModel.tabs.count, "App settings")
    }

    /// The model's side: an item a list names unreachable keeps its registration but is never a move's target.
    @Test func anUnreachableItemIsNeverAMovesTarget() {
        let model = FocusModel(initial: AnyHashable("a"))
        model.register("a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) {}
        model.register("old", frame: CGRect(x: 0, y: 20, width: 10, height: 10)) {}
        model.register("b", frame: CGRect(x: 0, y: 40, width: 10, height: 10)) {}
        model.setUnreachable { $0 == AnyHashable("old") }
        #expect(model.handle(.down))
        #expect(model.focused == AnyHashable("b"))
        #expect(model.registeredFrames[AnyHashable("old")] != nil)
        model.setUnreachable(nil)
        #expect(model.handle(.up))
        #expect(model.focused == AnyHashable("old"))
    }
}
#endif
