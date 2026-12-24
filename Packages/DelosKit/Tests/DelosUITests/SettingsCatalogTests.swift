import DelosData
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// The settings catalog against DELOS for Android 1.2.0's `res/xml/preferences.xml` and `nativeSettings`.
@Suite struct SettingsCatalogTests {
    @Test func everyCatalogChoiceIsAcceptedByItsStoredKey() throws {
        for spec in SettingsCatalog.all {
            guard case .choice(let choices) = spec.kind else { continue }
            let key = try #require(spec.key)
            for choice in choices { #expect(key.accepts(.text(choice.value)), "\(spec.id): \(choice.value)") }
        }
        #expect(SettingKey.upscalerMode.choices == ["pearl", "sharpen"])
    }

    /// Every key of Android's preferences.xml, in its order.
    static let androidXMLKeys = """
        list_aspect_ratio list_resolution list_fps seekbar_bitrate_kbps seekbar_metered_bitrate_kbps frame_pacing checkbox_async_decode checkbox_sgsr \
        list_sgsr_quality list_pearl_net seekbar_sgsr_sharpness list_sgsr_supersampling_level list_frame_generation checkbox_ignore_gpu_fit pref_low_latency_frame_balance checkbox_ultra_low_latency \
        checkbox_use_virtual_display checkbox_auto_orientation checkbox_auto_invert_video_resolution checkbox_enable_view_top_center \
        seekbar_resolution_scale_factor list_video_scale_mode list_display_cutout list_vrr edit_diy_w_h edit_diy_bitrate custom_refresh_rate \
        checkbox_enforce_display_mode checkbox_enable_hdr checkbox_enable_fullexdisplay list_audio_config checkbox_enable_audiofx checkbox_sound_on_device \
        seekbar_deadzone checkbox_multi_controller checkbox_usb_driver checkbox_usb_bind_all checkbox_mouse_emulation analog_scrolling \
        checkbox_flip_face_buttons checkbox_gamepad_touchpad_as_mouse checkbox_gamepad_motion_sensors checkbox_gamepad_motion_other_pads \
        checkbox_gamepad_motion_fallback checkbox_force_device_motion seekbar_gyro_smoothing checkbox_enable_joyconfix checkbox_gamepad_enable_battery_report \
        checkbox_enable_rumble list_rumble_feel controller_rumble_intensity checkbox_vibrate_fallback checkbox_enable_device_rumble seekbar_vibrate_fallback_strength \
        mouse_mode_list checkbox_mouse_local_cursor checkbox_multi_touch_gestures checkbox_mouse_nav_buttons \
        checkbox_absolute_mouse_mode seekbar_trackpad_sensitivity_x seekbar_trackpad_sensitivity_y checkbox_trackpad_drag_drop_vibration \
        seekbar_trackpad_drag_drop_threshold checkbox_trackpad_swap_axis checkbox_force_qwerty checkbox_right_alt_as_meta \
        checkbox_ignore_synth_events checkbox_enable_commit_text checkbox_host_audio checkbox_smart_clipboard_sync \
        checkbox_smart_clipboard_sync_toast checkbox_hide_clipboard_content seekbar_keyboard_axi_opacity checkbox_system_text_keyboard onscreen_keyboard_autofit \
        seekbar_onscreen_keyboard_height seekbar_onscreen_keyboard_width list_onscreen_keyboard_align_mode \
        checkbox_enable_sticky_modifier_key_virtual_keyboard checkbox_disable_warnings checkbox_ambient_mode list_ambient_style seekbar_ambient_opacity \
        seekbar_ambient_blur checkbox_ambient_remove_letterbox checkbox_remember_zoom_pan checkbox_enable_pip \
        checkbox_geranos list_geranos_layout list_geranos_pins list_geranos_main list_geranos_camera seekbar_geranos_sensitivity \
        checkbox_geranos_invert seekbar_geranos_dead_zone seekbar_geranos_size seekbar_geranos_opacity checkbox_geranos_toggle checkbox_geranos_haptics \
        checkbox_show_onscreen_controls checkbox_hide_osc_when_has_gamepad checkbox_vibrate_osc checkbox_only_show_L3R3 \
        checkbox_show_guide_button seekbar_osc_opacity checkbox_enable_analog_stick_new seekbar_osc_free_analog_stick_opacity \
        option_reset_osc_preference checkbox_enable_keyboard checkbox_enable_clear_default_special_button checkbox_vibrate_keyboard \
        keyboard_axi_list checkbox_enable_keyboard_square option_reset_osc import_keyboard_file export_keyboard_file \
        checkbox_enable_touch_sensitivity checkbox_enable_global_touch_sensitivity checkbox_enable_touch_sensitivity_rotation_auto \
        seekbar_touch_sensitivity_opacity_x seekbar_touch_sensitivity_opacity_y seekbar_touchpad_sensitivity_opacity \
        seekbar_touchpad_sensitivity_y_opacity checkbox_enable_perf_overlay checkbox_enable_perf_overlay_lite seekbar_stats_size video_format \
        list_pyrowave_chroma checkbox_unlock_fps checkbox_reduce_refresh_rate checkbox_full_range checkbox_prevent_packet_loss \
        list_languages import_special_button_file option_help_custom_keys pref_debug_info
        """.split(separator: " ").map(String.init)

    /// Android rows with no counterpart (the N/A list of the parity inventory), and the debug screen of issue #71.
    static let notApplicable: Set<String> = [
        "checkbox_enable_audiofx", "checkbox_usb_driver", "checkbox_usb_bind_all", "checkbox_enable_joyconfix",
        "checkbox_ignore_synth_events", "pref_debug_info",
    ]

    /// Android rows DELOS for Apple removed: no meaning on Apple (landscape only, layout-independent
    /// HID keys, no drag-and-drop haptics, MediaCodec-only decoder options), or the on-screen virtual keys that are not
    /// ported yet.
    static let removedOnApple: Set<String> = [
        "pref_low_latency_frame_balance", "checkbox_ultra_low_latency",
        "checkbox_auto_orientation", "checkbox_auto_invert_video_resolution",
        "checkbox_trackpad_drag_drop_vibration", "seekbar_trackpad_drag_drop_threshold", "checkbox_force_qwerty",
        "checkbox_enable_keyboard", "keyboard_axi_list", "checkbox_enable_keyboard_square", "option_reset_osc",
        "import_keyboard_file", "export_keyboard_file",
    ]

    @Test func everyAndroidKeyIsInTheCatalogInAndroidsOrder() {
        let expected = Self.androidXMLKeys.filter { !Self.notApplicable.contains($0) && !Self.removedOnApple.contains($0) }
        #expect(SettingsCatalog.all.map(\.id) == expected)
        #expect(Self.removedOnApple.allSatisfy { SettingKey(rawValue: $0) == nil })
    }

    @Test func everyStoredKeyHasAndroidsDefault() {
        let defaults: [SettingKey: StoredSetting] = [
            .meteredBitrate: .int(0), .asyncDecode: .bool(false), .upscaler: .bool(false), .upscalerMode: .text("pearl"),
            .upscalerSharpness: .int(0), .upscalerSupersampling: .text("1"),
            .frameGeneration: .text("0"),
            .resolutionScaleFactor: .int(100), .videoScaleMode: .text("fit"), .vrr: .text("auto"),
            .customResolution: .text("1920x1080"), .customBitrate: .text("20"), .customRefreshRate: .text("59.94"),
            .audioConfiguration: .text("2"), .deadzone: .int(5), .multiController: .bool(true), .mouseEmulation: .bool(true),
            .analogScrolling: .text("right"), .gamepadMotionSensors: .bool(true), .gyroSmoothing: .int(0),
            .gamepadEnableBatteryReport: .bool(true), .touchMode: .text("0"),
            .smartClipboardSyncToast: .bool(true), .hideClipboardContent: .bool(true), .keyboardOpacity: .int(90),
            .onscreenKeyboardHeight: .int(200), .onscreenKeyboardWidth: .int(1000), .onscreenKeyboardAlignMode: .text("center"),
            .enableStickyModifierKeyVirtualKeyboard: .bool(true), .oscOpacity: .int(90),
            .statsPosition: .text("TOP_LEFT"), .freeAnalogStickOpacity: .int(20),
        ]
        for (key, value) in defaults { #expect(key.defaultValue == value, "\(key.rawValue)") }
        #expect(SettingKey.deadzone.range == -20...20)
        #expect(SettingKey.resolutionScaleFactor.range == 20...200)
        // Rumble intensity is 0-100 % as Android and the stream menu (RumbleConfiguration.intensityRange)
        #expect(SettingKey.controllerRumbleIntensity.range == 0...100)
        if case .slider(let range, _, _, _)? = SettingsCatalog.spec("controller_rumble_intensity")?.kind { #expect(range == 0...100) } else { Issue.record("slider") }
        #expect(SettingKey.meteredBitrate.range == 0...1_000_000)
    }

    @Test func tabsAreAndroidsAndTheStreamTabHasHDRUnderTheCodec() {
        #expect(SettingsTab.allCases == [.stream, .display, .audio, .controls, .appearance, .covers, .devices, .about])
        // HDR is part of the stream's format (ShellSettingsTest.kt:68-74): Stream → Video, right under the codec and
        // PyroWave's colour detail
        #expect(SettingsCatalog.all.first { $0.id == "checkbox_enable_hdr" }?.tab == .stream)
        #expect(SettingsSections.place("checkbox_enable_hdr")?.order == SettingsSections.place("list_pyrowave_chroma").map { $0.order + 1 })
        #expect(SettingsSections.place("list_pyrowave_chroma")?.order == SettingsSections.place("video_format").map { $0.order + 1 })
        #expect(SettingsSections.place("checkbox_enable_hdr")?.title == SettingsSections.place("video_format")?.title)
        let display = SettingsCatalog.all.filter { $0.tab == .display }.map(\.id)
        #expect(display == [
            "checkbox_sgsr", "list_sgsr_quality", "list_pearl_net", "seekbar_sgsr_sharpness", "list_sgsr_supersampling_level",
            "list_frame_generation", "checkbox_ignore_gpu_fit",
            "checkbox_use_virtual_display",
            "checkbox_enable_view_top_center", "seekbar_resolution_scale_factor", "list_video_scale_mode", "list_display_cutout", "list_vrr",
            "checkbox_enforce_display_mode", "checkbox_enable_fullexdisplay", "checkbox_enable_pip",
            "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite", "seekbar_stats_size", "checkbox_reduce_refresh_rate", "checkbox_full_range",
        ])
    }

    /// Every entry has its title and text, the rumble rows too: a console's settings read their titles here
    /// (Controls → Rumble showed an empty row under Controller rumble intensity).
    @Test func everyRowHasATitleAndATextThatExists() {
        for spec in SettingsCatalog.all {
            #expect(!spec.label.isEmpty && !spec.label.hasPrefix("title_"), "\(spec.id)")
            #expect(!spec.section.hasPrefix("category_"), "\(spec.id)")
            #expect(spec.help.map { !$0.hasPrefix("help_") && !$0.contains("Android") } ?? true, "\(spec.id)")
        }
        // The rows whose Android help and summary both name Android have none
        #expect(SettingsCatalog.all.filter { $0.help == nil }.map(\.id).sorted()
            == ["checkbox_gamepad_motion_fallback", "checkbox_gamepad_motion_sensors", "checkbox_mouse_local_cursor"])
    }

    @Test func storedValuesAreReadLeniently() throws {
        let json = #"{"values":{"seekbar_deadzone":{"int":{"_0":99}},"list_vrr":{"text":{"_0":"sometimes"}},"unknown":{"bool":{"_0":true}},"checkbox_unlock_fps":{"bool":{"_0":true}}},"codec":"pyrowave"}"#
        let s = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8))
        #expect(s.int(.deadzone) == 20)
        #expect(s.text(.vrr) == "auto")
        #expect(s.bool(.unlockFps))
        #expect(s.values.count == 2)
        #expect(s.codec == .pyroWave)
        var round = StreamSettings()
        round.set(.vrr, .text("on"))
        round.set(.vrr, .bool(true))
        #expect(try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(round)).text(.vrr) == "on")
    }

    @Test func pyroWaveRecommendsVibepollosBitrate() {
        #expect(PyroWaveBitrate.recommendedKbps(width: 1920, height: 1080, fps: 60, hdr: false) == 225_000)
        #expect(PyroWaveBitrate.recommendedKbps(width: 1280, height: 720, fps: 60, hdr: false) == 140_000)
        #expect(PyroWaveBitrate.recommendedKbps(width: 1920, height: 1080, fps: 60, hdr: true) == 265_000)
        // 4:4:4 has its own regression and needs more; HDR is always 4:2:0 (PyroWaveBitrateHintTest.kt)
        let full = PyroWaveBitrate.recommendedKbps(width: 1920, height: 1080, fps: 60, chroma444: true, hdr: false)
        #expect(full > 225_000 && full % 5_000 == 0)
        #expect(PyroWaveBitrate.recommendedKbps(width: 1920, height: 1080, fps: 60, chroma444: true, hdr: true) == 265_000)
        var s = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080), fps: 60)
        s.codec = .pyroWave
        s.set(.pyroWaveChroma, .text("444"))
        #expect(s.pyroWaveRecommendedKbps(displayResolution: StreamResolution(width: 1920, height: 1080)) == full)
    }

    @Test func eachCodecKeepsItsBitrate() {
        let display = StreamResolution(width: 1920, height: 1080)
        var s = StreamSettings(resolution: display, fps: 60, bitrateKbps: 50_000)
        s.changeCodec(to: .hevc, displayResolution: display)
        #expect(s.bitrateKbps == 50_000 && s.codecBitrates["auto"] == 50_000)
        s.bitrateKbps = 80_000
        s.changeCodec(to: .pyroWave, displayResolution: display)
        #expect(s.bitrateKbps == 225_000 && s.codecBitrates["forceh265"] == 80_000)
        s.changeCodec(to: .hevc, displayResolution: display)
        #expect(s.bitrateKbps == 80_000)
        s.changeCodec(to: .automatic, displayResolution: display)
        #expect(s.bitrateKbps == 50_000)
    }
}

@Suite struct SettingsCatalogFormTests {
    let phone = StreamDevice(
        pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc],
        cutoutFree: CameraCutout.freeSize(width: 2796, height: 1290, left: 177, top: 0, right: 177, bottom: 0), touchscreen: true, deviceMotion: true, haptics: true, pictureInPicture: true)
    let mac = StreamDevice(pixelWidth: 3024, pixelHeight: 1964, maxFramesPerSecond: 120, decodable: [.h264, .hevc])

    @Test func theStreamTabFollowsAndroid() {
        let form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.rows(.stream).map(\.id) == [
            "list_aspect_ratio", "list_resolution", "list_fps", "seekbar_bitrate_kbps", "seekbar_metered_bitrate_kbps", "frame_pacing",
            "checkbox_async_decode", "edit_diy_w_h", "edit_diy_bitrate",
            "custom_refresh_rate", "video_format", "checkbox_unlock_fps", "checkbox_prevent_packet_loss",
        ])
        #expect(form.rows(.stream).first { $0.id == "edit_diy_w_h" }?.value == .text("1920x1080"))
    }

    /// PyroWave's colour detail (SettingsScreen.kt:220, SettingsHelp): listed while PyroWave is chosen, never with HDR, and
    /// its choice recalculates the recommended bitrate.
    @Test func pyroWavesColourDetailFollowsAndroid() throws {
        var device = phone
        device.pyroWave = true
        var form = StreamSettingsForm(settings: StreamSettings(), device: device)
        #expect(form.catalogRow("list_pyrowave_chroma") == nil)
        var settings = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080), fps: 60)
        settings.codec = .pyroWave
        settings.bitrateKbps = 225_000
        form = StreamSettingsForm(settings: settings, device: device)
        let ids = form.rows(.stream).map(\.id)
        #expect(ids.firstIndex(of: "list_pyrowave_chroma") == ids.firstIndex(of: "video_format").map { $0 + 1 })
        #expect(form.catalogRow("list_pyrowave_chroma")?.enabled == true)
        form.pick("list_pyrowave_chroma", option: 1)
        #expect(form.settings.pyroWaveChroma444)
        #expect(form.settings.bitrateKbps == PyroWaveBitrate.recommendedKbps(width: 1920, height: 1080, fps: 60, chroma444: true, hdr: false))
        // With HDR the stream is 4:2:0: the row is disabled and says so
        form.settings.hdr = true
        let hdr = try #require(form.catalogRow("list_pyrowave_chroma"))
        #expect(!hdr.enabled && hdr.help.contains(L("help_note_hdr_420")))
        // An app's settings list it whatever the codec, with the note that it needs PyroWave
        var app = StreamSettingsForm(settings: StreamSettings(), device: device)
        app.listsPyroWaveChroma = true
        let other = try #require(app.catalogRow("list_pyrowave_chroma"))
        #expect(!other.enabled && other.help.contains(L("help_note_needs_pyrowave")))
        // Without a PyroWave decoder the row is hidden
        app.device.pyroWave = false
        #expect(app.catalogRow("list_pyrowave_chroma") == nil)
    }

    @Test func hardwareHidesItsRows() {
        let phoneIDs = Set(StreamSettingsForm(settings: StreamSettings(), device: phone).rows(.controls).map(\.id))
        let macIDs = Set(StreamSettingsForm(settings: StreamSettings(), device: mac).rows(.controls).map(\.id))
        #expect(phoneIDs.isSuperset(of: ["checkbox_gamepad_motion_fallback", "seekbar_osc_opacity", "checkbox_vibrate_keyboard"]))
        #expect(macIDs.isDisjoint(with: ["checkbox_gamepad_motion_fallback", "checkbox_force_device_motion", "seekbar_osc_opacity",
                                         "checkbox_vibrate_keyboard", "checkbox_enable_clear_default_special_button"]))
        // The touch-mouse and on-screen gamepad rows show on a touchscreen (issue #143 of DELOS for Android)
        #expect(phoneIDs.isSuperset(of: ["mouse_mode_list", "checkbox_show_onscreen_controls", "checkbox_absolute_mouse_mode",
                                         "seekbar_trackpad_sensitivity_x", "checkbox_enable_touch_sensitivity"]))
        #expect(!phoneIDs.contains("checkbox_remember_mouse_mode"))
        #expect(macIDs.contains("seekbar_gyro_smoothing") && macIDs.contains("checkbox_gamepad_motion_sensors"))
        // Without a touchscreen the touch rows are gone (Android's touch-only rows); the trackpad rows stay where a trackpad
        // scrolls (the Mac); the absolute mouse and rumble intensity (the controller's rumble) show everywhere
        let touchRows: Set = ["mouse_mode_list", "checkbox_multi_touch_gestures", "checkbox_remember_zoom_pan", "checkbox_enable_touch_sensitivity",
                              "seekbar_touchpad_sensitivity_opacity"]
        let trackpadRows: Set = ["seekbar_trackpad_sensitivity_x", "seekbar_trackpad_sensitivity_y", "checkbox_trackpad_swap_axis"]
        var macBook = mac
        macBook.trackpad = true
        let macBookIDs = Set(StreamSettingsForm(settings: StreamSettings(), device: macBook).rows(.controls).map(\.id))
        #expect(phoneIDs.isSuperset(of: touchRows.union(trackpadRows)))
        #expect(macIDs.isDisjoint(with: touchRows.union(trackpadRows)))
        #expect(macBookIDs.isDisjoint(with: touchRows) && macBookIDs.isSuperset(of: trackpadRows))
        #expect(macIDs.isSuperset(of: ["checkbox_absolute_mouse_mode", "controller_rumble_intensity"]))
    }

    @Test func dependenciesDimTheirRows() {
        var settings = StreamSettings()
        func enabled(_ id: String, _ settings: StreamSettings) -> Bool? {
            StreamSettingsForm(settings: settings, device: phone).catalogRow(id)?.enabled
        }
        #expect(enabled("analog_scrolling", settings) == true)
        settings.set(.mouseEmulation, .bool(false))
        #expect(enabled("analog_scrolling", settings) == false)
        #expect(enabled("list_sgsr_quality", settings) == false)
        settings.set(.upscaler, .bool(true))
        #expect(enabled("list_sgsr_quality", settings) == true)
        settings.set(.gamepadMotionSensors, .bool(false))
        #expect(enabled("seekbar_gyro_smoothing", settings) == false)
    }

    @Test func eachUpscalerModeKeepsItsOwnSharpness() {
        var settings = StreamSettings()
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerSharpness, .int(30))
        var form = StreamSettingsForm(settings: settings, device: phone)
        // A mode never chosen before starts from the value it had (the one shared Sharpness of earlier builds)
        form.step("list_sgsr_quality", by: 1)
        #expect(form.settings.text(.upscalerMode) == "sharpen" && form.settings.int(.upscalerSharpness) == 30)
        form.slide("seekbar_sgsr_sharpness", to: 80)
        form.step("list_sgsr_quality", by: 1)
        #expect(form.settings.text(.upscalerMode) == "pearl" && form.settings.int(.upscalerSharpness) == 30)
        form.step("list_sgsr_quality", by: 1)
        #expect(form.settings.int(.upscalerSharpness) == 80)
        // A parked 0 is a value of its own
        form.slide("seekbar_sgsr_sharpness", to: 0)
        form.step("list_sgsr_quality", by: 1)
        form.step("list_sgsr_quality", by: 1)
        #expect(form.settings.int(.upscalerSharpness) == 0)
        // The stream reads the current mode's and keeps the other one parked; switching there swaps them too
        var upscaler = form.settings.upscalerSettings
        #expect(upscaler.mode == .sharpen && upscaler.sharpness == 0 && upscaler.parkedSharpness[.pearl] == 30)
        upscaler.switchMode(to: .pearl)
        #expect(upscaler.sharpness == 30 && upscaler.parkedSharpness[.sharpen] == 0)
    }

    @Test func pearlsOwnRowsShowOnlyInPearlMode() {
        var settings = StreamSettings()
        settings.set(.upscaler, .bool(true))
        let pearlOnly = ["list_pearl_net", "list_sgsr_supersampling_level"]
        let pearl = StreamSettingsForm(settings: settings, device: phone)
        #expect(pearlOnly.allSatisfy { pearl.catalogRow($0) != nil })
        settings.set(.upscalerMode, .text("sharpen"))
        let sharpen = StreamSettingsForm(settings: settings, device: phone)
        // Hidden, not greyed out
        #expect(pearlOnly.allSatisfy { sharpen.catalogRow($0) == nil })
        #expect(Set(sharpen.rows(.display).map(\.id)).isDisjoint(with: pearlOnly))
        #expect(sharpen.catalogRow("seekbar_sgsr_sharpness") != nil)
        // The PlayStation settings use the same rule
        #expect(!StreamSettingsForm.shown("list_pearl_net", mode: .sharpen) && StreamSettingsForm.shown("list_pearl_net", mode: .pearl))
        #expect(StreamSettingsForm.shown("seekbar_sgsr_sharpness", mode: .sharpen))
    }

    @Test func theTextRowsCheckWhatIsTyped() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.setText("edit_diy_w_h", "19x") == "Use width x height, for example 1920x1080")
        // An odd side becomes the even one a PC's encoder takes
        #expect(form.setText("edit_diy_w_h", "2853x2007") == nil)
        #expect(form.settings.text(.customResolution) == "2852x2006")
        #expect(form.setText("edit_diy_w_h", " 3000X1500 ") == nil)
        #expect(form.resolutionOptions.last?.label == "Custom (3000 × 1500)")
        #expect(form.setText("custom_refresh_rate", "0") == "Enter a frame rate above 0 and up to 1000")
        #expect(form.setText("custom_refresh_rate", "47.950") == nil)
        #expect(form.settings.text(.customRefreshRate) == "47.95")
        #expect(form.frameRateOptions.last?.label == "Custom (47.95 FPS)")
        // The rows show the typed values with their units; the editor keeps the typed text (Android textValueLabel)
        let rows = form.rows(.stream)
        #expect(rows.first { $0.id == "custom_refresh_rate" }?.value == .text("47.95"))
        #expect(StreamSettingsForm.textValueLabel("custom_refresh_rate", "47.95") == "47.95 FPS")
        #expect(StreamSettingsForm.textValueLabel("edit_diy_bitrate", "12.5") == "12.5 Mbps")
        #expect(StreamSettingsForm.textValueLabel("edit_diy_w_h", "3000x1500") == "3000 × 1500")
        #expect(StreamSettingsForm.textValueLabel("edit_diy_bitrate", " ") == "")
        #expect(form.setText("edit_diy_bitrate", "12.5") == nil)
        #expect(form.settings.bitrateKbps == 12_500)
    }

    @Test func aDecimalCommaFromALocalNumberPadIsTheDecimalPoint() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.setText("custom_refresh_rate", "59,94") == nil)
        #expect(form.settings.text(.customRefreshRate) == "59.94")
        #expect(form.setText("edit_diy_bitrate", "12,5") == nil)
        #expect(form.settings.bitrateKbps == 12_500)
    }

    @Test func unlockingTheFrameRateOffersEveryPreset() {
        let slow = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 60, decodable: .h264)
        var form = StreamSettingsForm(settings: StreamSettings(), device: slow)
        #expect(!form.frameRateOptions.map(\.value.fps).contains(120))
        form.step("checkbox_unlock_fps", by: 1)
        #expect(form.frameRateOptions.map(\.value.fps).contains(120))
    }

    @Test func theFramePacingIsAndroids() {
        var settings = StreamSettings()
        // Android's order (arrays.xml video_frame_pacing_values)
        #expect(StreamSettingsForm(settings: settings, device: phone).framePacingOptions.map(\.value)
            == [.phaseLock, .fastVSync, .lowestLatency, .balanced, .capFPS, .smoothness, .warp, .warp2])
        // Without a PyroWave decoder the codec is not offered and a stored one goes back to Automatic
        settings.codec = .pyroWave
        #expect(StreamSettingsForm(settings: settings, device: phone).settings.codec == .automatic)
    }

    @Test func aFractionalCustomRateIsItsOwnChoiceAndLaunchesExactly() throws {
        var form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.setText("custom_refresh_rate", "59.94") == nil)
        let labels = form.frameRateOptions.map(\.label)
        let custom = try #require(labels.firstIndex(of: "Custom (59.94 FPS)"))
        let preset = try #require(form.frameRateOptions.firstIndex { $0.value == .preset(60) })
        form.pick("list_fps", option: custom)
        #expect(form.settings.fps == 60 && form.settings.customFrameRateChosen)
        #expect(form.catalogRow("list_fps")?.value == .choice(label: "Custom (59.94 FPS)", options: labels, selected: custom))
        #expect(form.settings.launchFrameRate(refreshRate: 120) == 59.94)
        form.pick("list_fps", option: preset)
        #expect(form.settings.fps == 60 && !form.settings.customFrameRateChosen)
        #expect(form.settings.launchFrameRate(refreshRate: 120) == 60)
        // A whole custom rate is the preset it equals, not a second choice
        #expect(form.setText("custom_refresh_rate", "60") == nil)
        #expect(form.frameRateOptions.filter { $0.value.fps == 60 }.count == 1)
    }

    /// Surround's Auto choice says what the current output gives (Android `audioconf_auto_preview`), in the row's value and
    /// its list, and follows the output.
    @Test func autoSurroundNamesWhatTheOutputGives() {
        let auto = L("audioconf_auto")
        #expect(StreamSettingsForm.surroundAutoLabel(SurroundAuto(channels: 8, spatial: true))
            == L("audioconf_auto_preview", auto, "7.1 · \(L("audioconf_spatial_audio"))"))
        #expect(StreamSettingsForm.surroundAutoLabel(SurroundAuto(channels: 6, spatial: false)) == L("audioconf_auto_preview", auto, "5.1"))
        #expect(StreamSettingsForm.surroundAutoLabel(SurroundAuto(channels: 2, spatial: false))
            == L("audioconf_auto_preview", auto, L("audioconf_auto_stereo")))
        var settings = StreamSettings()
        settings.set(.audioConfiguration, .text("auto"))
        var form = StreamSettingsForm(settings: settings, device: phone,
                                      audioRoute: AudioOutputRoute(ports: ["HDMIOutput"], channels: 8, spatialAudio: false))
        let hdmi = StreamSettingsForm.surroundAutoLabel(SurroundAuto(channels: 8, spatial: false))
        guard case let .choice(label, options, selected)? = form.catalogRow("list_audio_config")?.value else {
            Issue.record("Surround is not a list")
            return
        }
        #expect(label == hdmi && options.last == hdmi && selected == 3)
        form.audioRoute = .stereo
        guard case let .choice(label, _, _)? = form.catalogRow("list_audio_config")?.value else { return }
        #expect(label == StreamSettingsForm.surroundAutoLabel(SurroundAuto(channels: 2, spatial: false)))
    }

    @Test func theStatisticsOverlayIsTwoSwitches() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: mac)
        #expect(form.catalogRow("checkbox_enable_perf_overlay_lite")?.enabled == false)
        form.step("checkbox_enable_perf_overlay", by: 1)
        #expect(form.settings.statisticsOverlay == .full)
        form.step("checkbox_enable_perf_overlay_lite", by: 1)
        #expect(form.settings.statisticsOverlay == .compact)
        form.step("ui_stats_position", by: 1)
        #expect(form.settings.statsPosition == .topRight)
    }

    @Test func upscalerRowsCarryImpactChips() {
        let form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.catalogRow("checkbox_sgsr")?.impact == .quiet)
    }

    @Test func gyroSmoothingSaysOffAtZero() {
        #expect(StreamSettingsForm(settings: StreamSettings(), device: phone).catalogRow("seekbar_gyro_smoothing")?.sliderMinText == "0 % (off)")
    }
}

@Suite struct SettingsShellRowsTests {
    @Test func theDefaultPCAndSkippingTheStartScreen() {
        var setting = StartupSetting(startup: Startup(), pcs: [("b", "Beta"), ("a", "alpha")])
        let rows = setting.rows(.devices)
        #expect(rows.map(\.id) == ["ui_default_pc", "ui_skip_start"])
        #expect(rows[0].value == .choice(label: "None", options: ["None", "alpha", "Beta"], selected: 0))
        #expect(!rows[1].enabled)
        #expect(setting.steppedDefault(by: 1) == "a")
        setting.startup = Startup(defaultPC: "a", skipStart: true)
        #expect(setting.rows(.devices)[1].enabled)
        var startup = setting.startup
        startup.defaultPC = nil
        #expect(!startup.skipStart)
        #expect(!StartupSetting(startup: Startup(), pcs: []).rows(.devices)[0].enabled)
    }

    @Test func aboutStartsWithTheVersion() {
        let rows = AboutSetting.rows(.about, version: "1.2.0", debug: false)
        #expect(rows.map(\.id) == ["about_version", "about_based", "about_device", "about_welcome", "about_diag_logs"])
        #expect(rows[0].value == .info("1.2.0") && rows[0].help == "DELOS 1.2.0")
    }

    @Test func rowsAreGroupedBySection() {
        func row(_ id: String, _ section: String) -> SettingRow {
            SettingRow(id: id, tab: .stream, section: section, icon: "", label: id, value: .toggle(true), help: "")
        }
        #expect([row("a", "1"), row("b", "2"), row("c", "1")].groupedBySection().map(\.id) == ["a", "c", "b"])
    }

    @Test func materialYouFollowsTheSystemColor() {
        let form = AppearanceForm(appearance: Appearance(), offersMaterialYou: true, systemHue: 210)
        #expect(form.rows(.appearance).map(\.id).prefix(3) == ["ui_dark", "ui_material_you", "ui_palette"])
        var on = Appearance()
        on.materialYou = true
        let rows = AppearanceForm(appearance: on, offersMaterialYou: true, systemHue: 210).rows(.appearance)
        #expect(rows.first { $0.id == "ui_palette" }?.enabled == false)
        #expect(rows.first { $0.id == "ui_match_game_colors" }?.enabled == false)
        let colors = DelosColors(palette: .delos, dark: true, materialYou: true, systemHue: 210)
        #expect(colors.accentHue == 210 && colors.accent2Hue == 262 && colors.accent == hsl(210, 78, 72))
        #expect(DelosColors(palette: .delos, dark: true, materialYou: true).accentHue == 150)
        #expect(AppearanceForm(appearance: Appearance()).rows(.appearance).map(\.id).contains("ui_material_you") == false)
    }

    @Test func customKeysNeedTheirData() throws {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let keys = CustomSpecialKeys(suiteName: suite)
        #expect(throws: CustomSpecialKeys.ImportError.noShortcutData) { try keys.importFile(Data(#"{"x":1}"#.utf8), profile: "p") }
        #expect(throws: CustomSpecialKeys.ImportError.invalid) { try keys.importFile(Data("no".utf8), profile: "p") }
        #expect(throws: CustomSpecialKeys.ImportError.tooLarge) { try keys.importFile(Data(count: 1_048_577), profile: "p") }
        try keys.importFile(Data(#"{"data":[]}"#.utf8), profile: "p")
        #expect(keys.load(profile: "p") == #"{"data":[]}"#)
    }
}
