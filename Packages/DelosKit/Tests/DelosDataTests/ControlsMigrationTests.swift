import DelosInput
import Foundation
import Testing
@testable import DelosData

/// The rows of Controls that became one keep what the player had set, in every place an older version stored it (`ControlsMigrationTest` of DELOS for Android).
@Suite struct ControlsMigrationTests {
    private static let fallback = "checkbox_vibrate_fallback", always = "checkbox_enable_device_rumble", vibration = "list_device_vibration"
    private static let gyroFallback = "checkbox_gamepad_motion_fallback", gyroAlways = "checkbox_force_device_motion", gyro = "list_device_motion"

    private func after(_ stored: [String: StoredSetting], profile: [String: StoredSetting]? = nil) -> [String: StoredSetting] {
        var next = stored
        for (key, value) in ControlsMigration.changes(stored, profile: profile) { next[key] = value }
        #expect(ControlsMigration.changes(next, profile: profile).isEmpty, "a second run changes nothing")
        return next
    }

    @Test func theHorizontalSpeedIsKeptForBothDirections() {
        #expect(after(["seekbar_trackpad_sensitivity_x": .int(-80), "seekbar_trackpad_sensitivity_y": .int(40), "seekbar_touchpad_sensitivity_opacity": .int(150),
                       "seekbar_touchpad_sensitivity_y_opacity": .int(60), "seekbar_touch_sensitivity_opacity_x": .int(200), "seekbar_touch_sensitivity_opacity_y": .int(90)])
            == ["seekbar_trackpad_sensitivity_x": .int(-80), "seekbar_touchpad_sensitivity_opacity": .int(150), "seekbar_touch_sensitivity_opacity_x": .int(200)])
        #expect(after(["seekbar_trackpad_sensitivity_y": .int(40)]).isEmpty, "only the vertical one was changed: the horizontal one's default stands")
        #expect(ControlsMigration.old.allSatisfy { SettingKey(rawValue: $0) == nil && GameSettingsOverride.Key(rawValue: $0) == nil })
    }

    @Test func twoSwitchesBecomeOneChoice() {
        for (one, two, vibrates, moves) in [(false, false, "off", "off"), (true, false, "fallback", "fallback"), (true, true, "always", "always"),
                                            // The second switch without the first: the device vibrated all the same, its gyroscope did nothing
                                            (false, true, "always", "off")] {
            #expect(after([Self.fallback: .bool(one), Self.always: .bool(two), Self.gyroFallback: .bool(one), Self.gyroAlways: .bool(two)])
                == [Self.vibration: .text(vibrates), Self.gyro: .text(moves)])
        }
    }

    @Test func aGameThatChangedOneSwitchKeepsWhatItsStreamDid() {
        let profile: [String: StoredSetting] = [Self.fallback: .bool(true), Self.always: .bool(false), Self.gyroFallback: .bool(true), Self.gyroAlways: .bool(true)]
        #expect(after([Self.always: .bool(true), Self.gyroFallback: .bool(false)], profile: profile) == [Self.vibration: .text("always"), Self.gyro: .text("off")])
        #expect(after([Self.fallback: .bool(false)], profile: profile) == [Self.vibration: .text("off")])
        // The profile went over before
        #expect(after([Self.gyroAlways: .bool(true)], profile: [Self.gyro: .text("fallback")]) == [Self.gyro: .text("always")])
        #expect(after([Self.fallback: .bool(true)], profile: [Self.vibration: .text("off")]) == [Self.vibration: .text("fallback")])
    }

    @Test func aChoiceThatIsMadeWinsAndNothingOldChangesNothing() {
        #expect(after([Self.vibration: .text("off"), Self.fallback: .bool(true), Self.always: .bool(true)]) == [Self.vibration: .text("off")])
        #expect(ControlsMigration.changes([Self.vibration: .text("always"), "seekbar_trackpad_sensitivity_x": .int(50)]).isEmpty)
    }

    /// A profile keeps the vibration with its rumble, a game among its values: both come over, the game with what its profile said before.
    @MainActor @Test func everyProfileAndItsGamesGoOverOnce() throws {
        let suite = "controls-migration-test", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func store(_ name: String, _ values: [String: StoredSetting], rumble: [String: Any]? = nil) throws {
            var object: [String: Any] = ["fps": 120, "values": try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))]
            object["rumble"] = rumble
            defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: name)
        }
        try store("stream.a", [Self.gyroFallback: .bool(true), "seekbar_trackpad_sensitivity_x": .int(120), "seekbar_trackpad_sensitivity_y": .int(50),
                               "seekbar_geranos_size": .int(100)],
                  rumble: ["enabled": true, "deviceFallback": true, "deviceEnabled": false, "deviceStrength": 150])
        try store("gamesettings.a.host.1", [Self.always: .bool(true), Self.gyroAlways: .bool(true)])
        try store("gamesettings.a.host.2", [Self.fallback: .bool(false)])
        for _ in 0..<2 {
            _ = ProfileStore(suiteName: suite)
            let a = StreamSettingsStore(suiteName: suite).load(profile: "a"), games = GameSettingsStore(suiteName: suite)
            #expect(a.rumble.device == .fallback && a.rumble.deviceStrength == 150 && a.fps == 120)
            #expect(a.values == [Self.gyro: .text("fallback"), "seekbar_trackpad_sensitivity_x": .int(120), "seekbar_geranos_scale": .int(100)])
            #expect(games.load(profile: "a", hostID: "host", appID: 1).values == [Self.vibration: .text("always"), Self.gyro: .text("always")])
            #expect(games.load(profile: "a", hostID: "host", appID: 2).values == [Self.vibration: .text("off")])
        }
        // The player's later choice stays
        var a = StreamSettingsStore(suiteName: suite).load(profile: "a")
        a.rumble.device = .off
        a.set(.deviceMotion, .text("off"))
        StreamSettingsStore(suiteName: suite).save(a, profile: "a")
        _ = ProfileStore(suiteName: suite)
        #expect(StreamSettingsStore(suiteName: suite).load(profile: "a") == a)
    }

    @MainActor @Test func theConsolesSettingsGoOverAndNewOnesVibrateForAPadWithoutAMotor() throws {
        let suite = "controls-migration-console", ps4 = suite + "-ps4", defaults = try #require(UserDefaults(suiteName: suite))
        for name in [suite, ps4] { defaults.removePersistentDomain(forName: name) }
        defer { for name in [suite, ps4] { defaults.removePersistentDomain(forName: name) } }
        #expect(PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: true, ps5Suite: suite, ps4Suite: ps4)).streamSettings.rumble.device == .fallback)
        defaults.set(false, forKey: Self.fallback)
        defaults.set(true, forKey: Self.gyroFallback)
        for ps5 in [true, false] {
            let stream = PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: ps5, ps5Suite: suite, ps4Suite: ps4)).streamSettings
            #expect(stream.rumble.device == .off && stream.text(.deviceMotion) == "fallback", "\(ps5)")
        }
        #expect(defaults.persistentDomain(forName: suite)?[Self.fallback] == nil)
    }
}
