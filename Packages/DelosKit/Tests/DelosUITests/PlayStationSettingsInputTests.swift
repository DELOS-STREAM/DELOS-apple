#if os(macOS)
import DelosData
import Testing
@testable import DelosUI

/// A controller on the settings rows that depend on another (Ambient mode's style, opacity, blur and Remove letterboxing): A flips the switch every
/// time and the D-pad reaches every row whether they are switched on or off, on a console's settings as on a PC's.
@MainActor @Suite struct PlayStationSettingsInputTests {
    private static let ambient = [
        "checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur", "checkbox_ambient_remove_letterbox",
    ]

    /// Down from the Ambient mode switch walks its four rows and Up comes back, with the rows switched on or off (a row that
    /// is off is still focused for its help, as in Settings on a PC; A on it changes nothing).
    private func walk(_ shell: ShellHarness, _ state: String) async {
        for id in Self.ambient.dropFirst() {
            shell.press(.down)
            #expect(shell.focused == id, "Down to \(id) with Ambient mode \(state)")
        }
        for id in Self.ambient.dropLast().reversed() {
            shell.press(.up)
            #expect(shell.focused == id, "Up to \(id) with Ambient mode \(state)")
        }
    }

    /// The screen is drawn again after a change and every Ambient row is still registered: flipping the switch must not take
    /// the rows under it out of the D-pad.
    private func settle(_ shell: ShellHarness) async {
        await layout(shell)
        await shell.host.until { Self.ambient.allSatisfy { shell.navigator.focus.registeredFrames[AnyHashable($0)] != nil } }
    }

    /// A few turns of the main loop: the screen is drawn again after a change.
    private func layout(_ shell: ShellHarness) async {
        var turns = 0
        await shell.host.until { turns += 1; return turns > 10 }
    }

    @Test func aControllerFlipsTheConsolesAmbientModeEveryTimeAndReachesItsRows() async {
        let shell = ShellHarness(root: .playStationSettings(ps5: true))
        let settings = shell.fx.playStationSettings
        await shell.host.until { shell.focused == "list_resolution" }
        shell.letGatesPass()
        // L1 from the first tab, round past About and Devices to Appearance, then down past the theme
        for first in ["about_version", "console_add", "ui_dark"] {
            shell.press(.previousTab)
            await shell.host.until { shell.focused == first }
            shell.letGatesPass()
        }
        await layout(shell)
        shell.press(.down)
        #expect(shell.focused == "checkbox_ambient_mode")
        await settle(shell)
        #expect(!settings.bool("checkbox_ambient_mode"))
        await walk(shell, "off")

        for expected in [true, false, true] {
            shell.press(.accept)
            #expect(settings.bool("checkbox_ambient_mode") == expected, "A sets Ambient mode to \(expected)")
            #expect(settings.streamSettings.ambientSettings.enabled == expected, "the stream's More → Visuals reads \(expected)")
            await settle(shell)
            #expect(shell.focused == "checkbox_ambient_mode")
            await walk(shell, expected ? "on" : "off")
            // The style row is switched on with the switch: A steps it; off, it stays
            shell.press(.down)
            let style = settings.string("list_ambient_style")
            shell.press(.accept)
            await layout(shell)
            #expect((settings.string("list_ambient_style") != style) == expected, "the style row is \(expected ? "on" : "off")")
            shell.press(.up)
            #expect(shell.focused == "checkbox_ambient_mode")
        }
    }

    @Test func aControllerReachesTheAmbientRowsOfAPCAfterTheSwitchFlips() async {
        let shell = ShellHarness(root: .settings)
        await shell.host.until { shell.navigator.focus.registeredFrames.count > 3 }
        shell.letGatesPass()
        // Stream, Display, Audio, Controls, Appearance
        for _ in 0..<4 {
            shell.press(.nextTab)
            await layout(shell)
        }
        await shell.waitFor("checkbox_ambient_mode")
        // The rows of the tabs on the way have left
        await shell.host.until {
            shell.navigator.focus.registeredFrames.keys.allSatisfy { SettingsCatalog.spec("\($0)").map { $0.tab == .appearance } ?? true }
        }
        shell.navigator.focus.focus("checkbox_ambient_mode")
        await settle(shell)
        await walk(shell, "off")
        for state in ["on", "off", "on"] {
            shell.press(.accept)
            await settle(shell)
            await walk(shell, state)
        }
    }
}
#endif
