import DelosData
#if DELOS_XBOX
import DelosXbox
#endif

/// Whose value every row of the settings holds, on each side (``PlatformSide``; `SettingScopes.kt`): the player's one value for all of them, the side's
/// own, or no such row there (nil). The settings screen, its search, the badges, the help's sentence and "Use for ... too" all read this one table, and
/// ``ConsoleStorage`` keeps the shared stream settings by it; a new row without an entry fails `SettingScopesTests`.
///
/// Global is what belongs to the device or to the player's habits; own is what shapes a platform's picture, sound and game. A row a side leaves out makes
/// no sense there. A row some sides keep under another key is one row with ``twins``.
enum SettingScopes {
    enum Scope: Equatable { case global, own }

    /// The scope of the row [id] on [side]; nil: the side has no such row.
    static func of(_ id: String, _ side: PlatformSide) -> Scope? {
        if globals.contains(id) { return .global }
        return owns[id]?.contains(side) == true ? .own : nil
    }

    static func global(_ id: String) -> Bool { globals.contains(id) }
    /// Whether the table knows the row [id].
    static func known(_ id: String) -> Bool { globals.contains(id) || owns[id] != nil }

    /// The key [side] keeps the row [id] of another side under; nil: it has no such row, or the row is global.
    static func key(_ id: String, on side: PlatformSide) -> String? {
        guard !global(id) else { return nil }
        return (twins.first { $0.contains(id) } ?? [id]).first { owns[$0]?.contains(side) == true }
    }

    /// The other sides that have a value of their own for the row [id].
    static func others(_ id: String, _ side: PlatformSide) -> [PlatformSide] { PlatformSide.allCases.filter { $0 != side && key(id, on: $0) != nil } }

    /// Rows of one meaning under a key of their own: a PC's and the consoles', or an XBOX's.
    private static let twins: [[String]] = {
        var twins = [["seekbar_metered_bitrate_kbps", "ps_metered_bitrate"], ["checkbox_sound_on_device", "ps_sound_on_device"]]
        #if DELOS_XBOX
        twins.append(["list_resolution", XboxPrefs.size])
        #endif
        return twins
    }()

    private static let globals: Set<String> = Set([
        // The device's screen and chip
        DeviceBenchmarkSetting.id,
        // The player's habits
        AppearanceForm.sounds, AppearanceForm.haptics, StreamSettingsForm.menuButtons, StreamSettingsForm.menuSwipe,
        AppearanceForm.theme, AppearanceForm.interfaceSize, AppearanceForm.motion, AppearanceForm.edgeBlur, AppearanceForm.clock, AppearanceForm.discordPresence,
        // The app
        AboutSetting.versionID, AboutSetting.deviceID, AppLanguageSetting.id, AboutSetting.welcomeID, AboutSetting.privacyID, "about_update_check", "about_update_now",
        AboutSetting.diagLogsID, DiagnosticsActions.report, DiagnosticsActions.save, DiagnosticsActions.share, DiagnosticsActions.clear, DebugInfoSetting.id, HapticsTrialSetting.id, AboutSetting.hintsResetID, "about_igdb", "about_pcgw", "about_steam", "about_hltb",
    ] + DiagnosticsActions.tests + ConsoleStorage.shared.map(\.rawValue))

    private static let owns: [String: Set<PlatformSide>] = {
        var owns: [String: Set<PlatformSide>] = [:]
        func rows(_ sides: Set<PlatformSide>, _ ids: [String]) {
            for id in ids {
                assert(owns[id] == nil && !globals.contains(id), id)
                owns[id] = sides
            }
        }
        #if DELOS_XBOX
        let consoles: Set<PlatformSide> = [.playStation, .xbox]
        rows([.xbox], [XboxPrefs.size, XboxSettings.format, XboxSettings.server, XboxSettings.plan, XboxSettings.hours, XboxSettings.pictures, XboxSettings.who,
                       XboxSettings.signIn, XboxSettings.signOut])
        #else
        let consoles: Set<PlatformSide> = [.playStation]
        #endif
        rows(consoles.union([.pc]), [
            "list_fps", "seekbar_bitrate_kbps", "frame_pacing", "checkbox_async_decode", "checkbox_prevent_packet_loss",
            "list_video_scale_mode", "checkbox_enable_view_top_center",
            "checkbox_sgsr", "list_sgsr_quality", "list_sgsr_supersampling_level", "list_pearl_net", "seekbar_sgsr_sharpness", "list_frame_generation",
            "list_vrr", "checkbox_reduce_refresh_rate", "checkbox_enforce_display_mode", "checkbox_enable_pip",
            "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite",
            "seekbar_deadzone", "checkbox_flip_face_buttons",
            "checkbox_enable_rumble", "list_rumble_feel", "controller_rumble_intensity", "list_device_vibration", "seekbar_vibrate_fallback_strength",
            "checkbox_gamepad_motion_sensors", "list_device_motion", "seekbar_gyro_smoothing", "checkbox_gamepad_motion_other_pads",
            "checkbox_geranos", "checkbox_geranos_only_without_controller", "list_geranos_layout", "list_geranos_pins", "list_geranos_main", "seekbar_geranos_sensitivity", "checkbox_geranos_invert",
            "seekbar_geranos_dead_zone", "seekbar_geranos_scale", "seekbar_geranos_opacity", "checkbox_geranos_toggle", "checkbox_geranos_haptics",
            "checkbox_geranos_rumble", GeranosPrefs.feelRow, GeranosPrefs.strengthRow,
            "checkbox_disable_warnings",
            "checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur", "checkbox_ambient_remove_letterbox",
        ])
        rows([.pc, .playStation], ["list_resolution", "video_format", "checkbox_enable_hdr"])
        rows(consoles, ["ps_auto_bitrate", "ps_metered_bitrate", "ps_metered_auto_bitrate", "ps_keyframe_on_loss", "ps_visible_loss",
                        "ps_sound_on_device", "ps_audio_buffer", "ps_swap_channels", "ps_microphone", "ps_gyro_aim", "ps_gyro_aim_h", "ps_gyro_aim_v",
                        DevicesSetting.addConsoleID])
        rows([.playStation], ["ps_unlock_bitrate", ConsoleSettings.internetPlay, "ps_internet_handover", ConsoleSettings.psnSignOut, "ps_touchscreen_touchpad"])
        rows([.pc], [
            "list_aspect_ratio", "list_pyrowave_chroma", LinkGuidanceRows.testID, LinkGuidanceRows.useID, "edit_diy_w_h", "custom_refresh_rate", "edit_diy_bitrate",
            "seekbar_metered_bitrate_kbps", "checkbox_unlock_fps", "seekbar_resolution_scale_factor", "checkbox_full_range", "checkbox_use_virtual_display",
            // A console's stream cannot open on an external display yet; once it can, the row is global
            "checkbox_enable_fullexdisplay",
            "list_audio_config", "checkbox_sound_on_device", "checkbox_host_audio",
            // A console takes no battery report, no mouse, no keys and no clipboard
            "checkbox_gamepad_enable_battery_report", "list_geranos_camera", StreamSettingsForm.oscPreview, "checkbox_remember_zoom_pan",
            "mouse_mode_list", "seekbar_touchpad_sensitivity_opacity", "checkbox_enable_touch_sensitivity", "seekbar_touch_sensitivity_opacity_x",
            "checkbox_multi_touch_gestures", "checkbox_absolute_mouse_mode", "seekbar_trackpad_sensitivity_x", "checkbox_mouse_emulation", "analog_scrolling",
            "checkbox_gamepad_touchpad_as_mouse", "checkbox_enable_global_touch_sensitivity", "checkbox_enable_touch_sensitivity_rotation_auto",
            "checkbox_mouse_local_cursor", "checkbox_mouse_nav_buttons", "checkbox_trackpad_swap_axis",
            "seekbar_keyboard_axi_opacity", "checkbox_vibrate_keyboard", "checkbox_enable_sticky_modifier_key_virtual_keyboard", "checkbox_right_alt_as_meta",
            "import_special_button_file", "option_help_custom_keys", "checkbox_smart_clipboard_sync", "checkbox_enable_commit_text",
            "checkbox_enable_clear_default_special_button", "checkbox_smart_clipboard_sync_toast", "checkbox_hide_clipboard_content",
            // A console's side has its own colours and background
            AppearanceForm.materialYou, AppearanceForm.palette, AppearanceForm.matchColors, AppearanceForm.background, AppearanceForm.heroBackground,
            AppearanceForm.heroBlur, AppearanceForm.heroOpacity,
            CoversForm.key, CoversForm.phone, CoversForm.automaticID, CoversForm.missing, CoversForm.refresh, CoversForm.choose,
            DevicesSetting.manageID, DevicesSetting.pairID, StartupSetting.defaultPCID, StartupSetting.skipStartID,
        ])
        return owns
    }()
}
