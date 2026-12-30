import DelosCore
import DelosData
import DelosInput
import DelosPlayStation
import Testing
@testable import DelosUI

/// The stream menu's recorded buttons on a console stream: the profile's, as on a PC stream (the owner's iPad with a Razer
/// Kishi V3 Pro XL and its right back paddle as the menu button opened the menu on a PC and not on a PlayStation).
@MainActor @Suite struct PlayStationMenuButtonsTests {
    private final class Console: @unchecked Sendable {
        var buttons: [UInt32] = []
    }

    private static var profile: StreamSettings {
        var profile = StreamSettings()
        profile.streamMenuButtons = ["paddle1"]
        profile.streamMenuSwipe = false
        return profile
    }

    @Test func aConsoleStreamKeepsTheProfilesWayToOpenTheMenu() {
        // A console's own settings: what PlayStationSettings.streamSettings starts from, no recorded buttons
        var console = StreamSettings(fps: 60, bitrateKbps: 30000)
        console.streamMenuButtons = []
        let settings = StreamScreen.streamSettings(profile: Self.profile, console: console)
        #expect(settings.streamMenuButtons == ["paddle1"])
        #expect(!settings.streamMenuSwipe)
        // The rest stays the console's
        #expect(settings.bitrateKbps == 30000)
        #expect(StreamScreen.streamSettings(profile: Self.profile, console: nil) == Self.profile)
    }

    /// A fake controller's back paddle on a console stream, the way ``GameInput`` hands it on: the menu opens once it is let
    /// go, and the console never sees a press.
    @Test func theRecordedBackPaddleOpensTheMenuOnAConsoleWithoutReachingIt() throws {
        let settings = StreamScreen.streamSettings(profile: Self.profile, console: StreamSettings())
        var shortcut = MenuShortcut(buttons: ShortcutButton.parse(settings.streamMenuButtons))
        let seen = Console()
        let input = PlayStationInput(observeButtons: { seen.buttons.append($0) })
        try input.sendControllerArrival(
            number: 0, activeGamepadMask: 1, type: .xbox, supportedButtons: [.paddle1], capabilities: [])
        var opened = 0

        func send(_ pad: GamepadSnapshot) throws {
            let (swallowed, open) = shortcut.update(ShortcutButton.pressed(pad))
            var state = GamepadMapping.state(pad)
            ShortcutButton.remove(swallowed, from: &state)
            try input.sendController(number: 0, activeGamepadMask: 1, state: state)
            if open { opened += 1 }
        }

        var pad = GamepadSnapshot()
        pad.paddle1 = true
        try send(pad)
        #expect(opened == 0)
        pad.paddle1 = false
        try send(pad)
        #expect(opened == 1)
        #expect(seen.buttons.allSatisfy { $0 == 0 })
    }

    #if DELOS_XBOX
    /// An XBOX stream takes how the menu opens from the current profile too, and nothing else (the recorded buttons did nothing there; owner,
    /// 2026-12-30). The same for a console, the cloud and the demo, whose targets all come through here; read once per stream.
    @Test func anXboxStreamTakesTheProfilesWayToOpenTheMenuAndNothingElse() throws {
        let fixture = ShellFixture()
        var profile = Self.profile
        profile.bitrateKbps = 77_000
        fixture.actions.streams.save(profile, profile: try #require(fixture.profiles.current?.id))
        defer { fixture.actions.streams.remove(profile: fixture.profiles.current!.id) }
        let cache = StreamRouteCache(), entry = FocusModel()
        var made = 0
        func screen() -> StreamScreen {
            let (target, settings) = cache.console(for: entry, hostID: "xbox-1", actions: fixture.actions) {
                made += 1
                return ConsoleStreamTarget(name: "XBOX", side: .xbox, settings: StreamSettings(fps: 60, bitrateKbps: 30_000), store: fixture.playStationSettings) { _ in
                    fatalError("nothing starts here")
                }
            }
            return StreamScreen(hostID: "xbox-1", appID: 0, settings: settings, console: target)
        }
        var expected = StreamSettings(fps: 60, bitrateKbps: 30_000)
        (expected.streamMenuButtons, expected.streamMenuSwipe) = (["paddle1"], false)
        #expect(screen().settings == expected)
        #expect(screen().settings == expected && made == 1)
    }
    #endif
}
