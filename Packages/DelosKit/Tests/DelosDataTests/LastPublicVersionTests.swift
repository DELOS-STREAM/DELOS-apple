import DelosInput
import Foundation
import Testing
@testable import DelosData

/// What DELOS 1.7.4 stored, the public version before the shared rows and DELOS Geranos, with every setting at a value of the player's own: this version
/// reads each of them, but for the rows that were taken away.
@MainActor @Suite struct LastPublicVersionTests {
    /// Every key of its `SettingKey` but `controller_rumble_intensity`, which it kept with the rumble, and a value that is not the default.
    private static let stored: [String: StoredSetting] = [
        "list_aspect_ratio": .text(AspectRatios.choices.last!), "seekbar_metered_bitrate_kbps": .int(9000), "checkbox_async_decode": .bool(true),
        "list_frame_generation": .text("3"), "checkbox_ignore_gpu_fit": .bool(true), "checkbox_sgsr": .bool(true), "list_sgsr_quality": .text("sharpen"),
        "list_pearl_net": .text("nacre-1.2"), "seekbar_sgsr_sharpness": .int(35), "ui_sharpness_pearl": .int(15), "ui_sharpness_sharpen": .int(55),
        "list_sgsr_supersampling_level": .text("2"), "checkbox_use_virtual_display": .bool(true), "checkbox_enable_view_top_center": .bool(true),
        "seekbar_resolution_scale_factor": .int(150), "list_video_scale_mode": .text("fill"), "list_display_cutout": .text(CameraCutout.beside),
        "list_vrr": .text("off"), "edit_diy_w_h": .text("1600x1200"), "edit_diy_bitrate": .text("33"), "custom_refresh_rate": .text("71.9"),
        "checkbox_enforce_display_mode": .bool(true), "checkbox_enable_fullexdisplay": .bool(true), "list_audio_config": .text("51"),
        "checkbox_sound_on_device": .bool(false), "seekbar_deadzone": .int(-7), "checkbox_multi_controller": .bool(false),
        "checkbox_back_game_bar": .bool(true), "checkbox_mouse_emulation": .bool(false), "analog_scrolling": .text("left"),
        "checkbox_flip_face_buttons": .bool(true), "checkbox_gamepad_touchpad_as_mouse": .bool(true), "checkbox_gamepad_motion_sensors": .bool(false),
        "checkbox_gamepad_motion_other_pads": .bool(true), "checkbox_gamepad_motion_fallback": .bool(true), "checkbox_force_device_motion": .bool(true),
        "seekbar_gyro_smoothing": .int(45), "checkbox_gamepad_enable_battery_report": .bool(false), "mouse_mode_list": .text("4"),
        "checkbox_mouse_local_cursor": .bool(true), "checkbox_multi_touch_gestures": .bool(true), "checkbox_mouse_nav_buttons": .bool(true),
        "checkbox_absolute_mouse_mode": .bool(true), "seekbar_trackpad_sensitivity_x": .int(-120), "seekbar_trackpad_sensitivity_y": .int(60),
        "checkbox_trackpad_swap_axis": .bool(true), "checkbox_right_alt_as_meta": .bool(true), "checkbox_enable_commit_text": .bool(true),
        "checkbox_smart_clipboard_sync": .bool(true), "checkbox_smart_clipboard_sync_toast": .bool(false), "checkbox_hide_clipboard_content": .bool(false),
        "seekbar_keyboard_axi_opacity": .int(65), "onscreen_keyboard_autofit": .bool(true), "seekbar_onscreen_keyboard_height": .int(300),
        "seekbar_onscreen_keyboard_width": .int(700), "list_onscreen_keyboard_align_mode": .text("left"),
        "checkbox_enable_sticky_modifier_key_virtual_keyboard": .bool(false), "checkbox_disable_warnings": .bool(true),
        "checkbox_remember_zoom_pan": .bool(true), "checkbox_enable_pip": .bool(true), "checkbox_show_onscreen_controls": .bool(true),
        "checkbox_hide_osc_when_has_gamepad": .bool(false), "checkbox_vibrate_osc": .bool(false), "checkbox_only_show_L3R3": .bool(true),
        "checkbox_show_guide_button": .bool(false), "seekbar_osc_opacity": .int(55), "checkbox_enable_analog_stick_new": .bool(true),
        "seekbar_osc_free_analog_stick_opacity": .int(40), "checkbox_enable_clear_default_special_button": .bool(true),
        "checkbox_vibrate_keyboard": .bool(true), "checkbox_enable_touch_sensitivity": .bool(true), "checkbox_enable_global_touch_sensitivity": .bool(true),
        "checkbox_enable_touch_sensitivity_rotation_auto": .bool(false), "seekbar_touch_sensitivity_opacity_x": .int(180),
        "seekbar_touch_sensitivity_opacity_y": .int(190), "seekbar_touchpad_sensitivity_opacity": .int(220), "seekbar_touchpad_sensitivity_y_opacity": .int(230),
        "list_pyrowave_chroma": .text("444"), "checkbox_unlock_fps": .bool(true), "checkbox_reduce_refresh_rate": .bool(true),
        "checkbox_full_range": .bool(true), "checkbox_prevent_packet_loss": .bool(true), "ui_stats_position": .text("BOTTOM_RIGHT"),
        "seekbar_stats_size": .int(110), "checkbox_ambient_mode": .bool(true), "list_ambient_style": .text("glow"), "seekbar_ambient_opacity": .int(35),
        "seekbar_ambient_blur": .int(80), "checkbox_ambient_remove_letterbox": .bool(true),
    ]

    /// Taken away, each by a decision of the owner's: Back as Guide and Task View is the rule, the full keyboard has its designed size, a speed is one value
    /// for both directions, and the free touch gamepad gave way to DELOS Geranos, whose layout has its own buttons.
    private static let gone: Set<String> = [
        "checkbox_back_game_bar", "onscreen_keyboard_autofit", "seekbar_onscreen_keyboard_height", "seekbar_onscreen_keyboard_width",
        "list_onscreen_keyboard_align_mode", "seekbar_trackpad_sensitivity_y", "seekbar_touch_sensitivity_opacity_y", "seekbar_touchpad_sensitivity_y_opacity",
        "checkbox_only_show_L3R3", "checkbox_show_guide_button", "checkbox_enable_analog_stick_new", "seekbar_osc_free_analog_stick_opacity",
    ]
    /// Read under another key.
    private static let renamed: Set<String> = [
        "checkbox_gamepad_motion_fallback", "checkbox_force_device_motion", "checkbox_show_onscreen_controls", "checkbox_hide_osc_when_has_gamepad",
        "checkbox_vibrate_osc", "seekbar_osc_opacity",
    ]
    private static let instead: [String: StoredSetting] = [
        "list_device_motion": .text("always"), "checkbox_geranos": .bool(true), "checkbox_geranos_only_without_controller": .bool(false),
        "checkbox_geranos_haptics": .bool(false), "checkbox_geranos_rumble": .bool(false), "seekbar_geranos_opacity": .int(55),
    ]
    private static var expected: [String: StoredSetting] {
        stored.filter { !gone.contains($0.key) && !renamed.contains($0.key) }.merging(instead) { own, _ in own }
    }

    private func json(_ values: [String: StoredSetting]) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(values)) }

    @Test func aProfileAndItsGamesKeepEveryValue() throws {
        #expect(Self.stored.count == 89)
        let suite = "last-public-version", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"all":[{"id":"one","name":"Player","avatar":4}],"currentID":"one"}"#.utf8), forKey: "profiles")
        let rumble: [String: Any] = ["enabled": true, "profile": "PULSE_25", "deviceStrength": 160, "deviceFallback": true, "deviceEnabled": false,
                                     "adaptiveTriggers": false, "controller_rumble_intensity": 45]
        defaults.set(try JSONSerialization.data(withJSONObject: [
            "resolution": ["width": 2560, "height": 1600], "fps": 72, "customFrameRateChosen": true, "bitrateKbps": 41_000, "codec": "forceav1", "hdr": true,
            "playAudioOnHost": true, "framePacing": "warp", "statisticsOverlay": "compact", "values": json(Self.stored), "codecBitrates": ["forceh265": 38_000],
            "rumble": rumble, "streamMenuButtons": ["l3", "r3"], "streamMenuSwipe": false,
        ]), forKey: "stream.one")
        // One game with everything of its own, one with a switch alone
        let game = Self.stored.merging(["checkbox_enable_rumble": .bool(false), "list_rumble_feel": .text("GENTLE"), "controller_rumble_intensity": .int(30),
                                        "checkbox_enable_device_rumble": .bool(true), "seekbar_vibrate_fallback_strength": .int(70)]) { own, _ in own }
        defaults.set(try JSONSerialization.data(withJSONObject: ["fps": 90, "hdr": false, "values": json(game)]), forKey: "gamesettings.one.host.7")
        defaults.set(try JSONSerialization.data(withJSONObject: ["values": json(["checkbox_vibrate_fallback": .bool(false)])]), forKey: "gamesettings.one.host.8")

        #expect(ProfileStore(suiteName: suite).current == Profile(id: "one", name: "Player", avatar: 4))
        let own = StreamSettingsStore(suiteName: suite).load(profile: "one")
        for (key, value) in Self.expected { #expect(own.values[key] == value, "\(key)") }
        #expect(Set(own.values.keys) == Set(Self.expected.keys))
        #expect(own.resolution == StreamResolution(width: 2560, height: 1600) && own.fps == 72 && own.customFrameRateChosen && own.bitrateKbps == 41_000)
        #expect(own.codec == .av1 && own.hdr && own.playAudioOnHost && own.framePacing == .warp && own.statisticsOverlay == .compact)
        #expect(own.codecBitrates == ["forceh265": 38_000] && own.streamMenuButtons == ["l3", "r3"] && !own.streamMenuSwipe)
        #expect(own.rumble.enabled && own.rumble.profile == .pulsing && own.rumble.device == .fallback && own.rumble.deviceStrength == 160)
        #expect(own.rumble.controllerIntensity == 45 && !own.rumble.adaptiveTriggers)

        let games = GameSettingsStore(suiteName: suite), seven = games.load(profile: "one", hostID: "host", appID: 7)
        #expect(seven.fps == 90 && seven.hdr == false)
        // What a game never had a row for is the profile's
        for key in GameSettingsOverride.Key.stored {
            guard let value = Self.expected[key.rawValue] else { continue }
            #expect(seven.values[key.rawValue] == value, "\(key.rawValue)")
        }
        let played = seven.merged(onto: own).rumble
        #expect(!played.enabled && played.profile == .soft && played.controllerIntensity == 30 && played.device == .always && played.deviceStrength == 70)
        #expect(games.load(profile: "one", hostID: "host", appID: 8).merged(onto: own).rumble.device == .off)
    }

    /// Everything the console's settings screen of that version had a row for, on a PS5 and on a PS4, next to a profile with other values.
    @Test func aConsolesStreamStaysAsItWas() throws {
        let own: [String: Any] = [
            "list_resolution": "960x540", "list_fps": "30", "video_format": "neverh265", "seekbar_bitrate_kbps": 9000, "ps_auto_bitrate": false,
            "ps_visible_loss": false, "ps_audio_buffer": "high", "ps_gyro_aim": "aim", "ps_gyro_aim_h": 140, "ps_gyro_aim_v": 90, "ps_touchscreen_touchpad": false,
            "frame_pacing": "cap-fps", "checkbox_enable_rumble": true, "list_rumble_feel": "PULSE_25", "checkbox_vibrate_fallback": false, "ps_sound_on_device": false,
            "ps_metered_bitrate": 7000, "ps_metered_auto_bitrate": false, "ps_internet_handover": true, "ps_keyframe_on_loss": true, "ps_swap_channels": true,
            "ps_microphone": true, "list_video_scale_mode": "fill", "list_display_cutout": CameraCutout.beside, "checkbox_sgsr": true, "list_sgsr_quality": "sharpen",
            "seekbar_sgsr_sharpness": 35, "ui_sharpness_pearl": 15, "list_sgsr_supersampling_level": "2", "list_frame_generation": "3",
            "checkbox_ignore_gpu_fit": true, "checkbox_enable_pip": true, "checkbox_enable_perf_overlay": true, "checkbox_enable_perf_overlay_lite": true,
            "seekbar_stats_size": 110, "checkbox_prevent_packet_loss": true, "seekbar_deadzone": -7, "checkbox_flip_face_buttons": true,
            "checkbox_gamepad_motion_fallback": true, "checkbox_force_device_motion": true, "seekbar_gyro_smoothing": 45, "checkbox_ambient_mode": true,
            "list_ambient_style": "glow", "seekbar_ambient_opacity": 35, "seekbar_ambient_blur": 80, "checkbox_ambient_remove_letterbox": true,
        ]
        let id = "last-public-version-console", suites = ["\(id).5", "\(id).4"]
        defer { for suite in [id] + suites + suites.map(ConsoleStorage.backup) { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        let store = StreamSettingsStore(suiteName: id, consoles: suites)
        var profile = StreamSettings()
        profile.rumble.controllerIntensity = 65
        store.save(profile, profile: "one")
        for suite in suites {
            let defaults = try #require(UserDefaults(suiteName: suite))
            for (key, value) in own { defaults.set(value, forKey: key) }
            StoredSettings.migrate(suite: suite)
            ConsoleStorage.carry(suite: suite, profiles: [profile])
            let console = PlayStationSettings(defaults: defaults, profileID: "one", streamStore: store), stream = console.streamSettings
            let changed = ["frame_pacing": "smoothness", "checkbox_vibrate_fallback": nil, "checkbox_gamepad_motion_fallback": nil, "checkbox_force_device_motion": nil]
            for (key, value) in own where changed[key] == nil {
                #expect(console.stored(key) == StoredSettings.setting(value), "\(key)")
                if let setting = SettingKey(rawValue: key) { #expect(stream.value(setting) == StoredSettings.setting(value), "\(key)") }
            }
            #expect(stream.framePacing == .smoothness, "as its stream always ran")
            #expect(stream.rumble.device == .off && stream.text(.deviceMotion) == "always" && stream.rumble.profile == .pulsing)
            #expect(stream.rumble.controllerIntensity == 65, "the profile's was every stream's")
            #expect(stream.statisticsOverlay == .compact && !stream.bool(.geranos))
        }
    }
}
