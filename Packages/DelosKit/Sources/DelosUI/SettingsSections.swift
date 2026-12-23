import Foundation

/// Android's settings presentation order and section titles (`shell/settings/SettingsLayout.kt` of DELOS for Android),
/// shared by catalog and shell rows. It never defines values, defaults, dependencies or visibility; a key Apple does not
/// have is simply not met.
enum SettingsSections {
    struct Section {
        let titleKey: String
        let keys: [String]
    }

    static let sections: [Section] = [
        // SettingsLayout.kt:14-31 (owner's order, 2026-11-29): the aspect ratio first (it filters the resolutions, 2026-12-01),
        // the four basics, HDR under the codec and its PyroWave colour detail (part of the stream's format), the link test and
        // its advice, the custom values in the same order, then the rest
        Section(titleKey: "settings_section_video", keys: [
            "list_aspect_ratio", "list_resolution", "list_fps", "seekbar_bitrate_kbps", "video_format", "list_pyrowave_chroma", "checkbox_enable_hdr",
            "link_test", "link_use_recommended", "edit_diy_w_h", "custom_refresh_rate", "edit_diy_bitrate",
            "seekbar_metered_bitrate_kbps", "checkbox_unlock_fps",
        ]),
        Section(titleKey: "settings_section_timing", keys: [
            "frame_pacing", "pref_low_latency_frame_balance", "checkbox_ultra_low_latency", "checkbox_async_decode",
        ]),
        Section(titleKey: "settings_section_network", keys: ["checkbox_prevent_packet_loss"]),
        Section(titleKey: "settings_section_picture", keys: [
            "list_video_scale_mode", "list_display_cutout", "seekbar_resolution_scale_factor", "checkbox_auto_orientation",
            "checkbox_auto_invert_video_resolution", "checkbox_enable_view_top_center", "checkbox_full_range",
        ]),
        Section(titleKey: "settings_section_enhancement", keys: [
            "checkbox_sgsr", "list_sgsr_quality", "list_pearl_net", "seekbar_sgsr_sharpness", "list_sgsr_supersampling_level", "list_frame_generation",
            "gpu_benchmark_run", "checkbox_ignore_gpu_fit",
        ]),
        Section(titleKey: "settings_section_refresh", keys: [
            "list_vrr", "checkbox_reduce_refresh_rate", "checkbox_enforce_display_mode",
        ]),
        Section(titleKey: "settings_native_section_displays", keys: [
            "checkbox_use_virtual_display", "checkbox_enable_fullexdisplay", "checkbox_enable_pip", "display_second_role",
            "display_main_screen", "display_companion_dim", "display_companion_dim_minutes",
        ]),
        Section(titleKey: "settings_native_section_statistics", keys: [
            "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite", "seekbar_stats_size", "ui_stats_position",
        ]),
        Section(titleKey: "settings_section_stream_audio", keys: [
            "list_audio_config", "checkbox_enable_audiofx", "checkbox_sound_on_device", "checkbox_host_audio",
        ]),
        Section(titleKey: "settings_native_section_interface", keys: ["ui_sounds"]),
        // The first thing in Controls (owner, 2026-12-22): on a phone the touch controls are the gamepad
        Section(titleKey: "subtitle_geranos", keys: [
            "checkbox_geranos", "list_geranos_layout", "list_geranos_pins", "list_geranos_main", "list_geranos_camera",
            "seekbar_geranos_sensitivity", "checkbox_geranos_invert", "seekbar_geranos_dead_zone", "seekbar_geranos_size",
            "seekbar_geranos_opacity", "checkbox_geranos_toggle", "checkbox_geranos_haptics",
        ]),
        Section(titleKey: "settings_section_controllers", keys: [
            "checkbox_multi_controller", "seekbar_deadzone", "checkbox_flip_face_buttons", "checkbox_usb_driver", "checkbox_usb_bind_all",
            "checkbox_dualsense_usb", "checkbox_enable_joyconfix", "checkbox_gamepad_enable_battery_report",
        ]),
        Section(titleKey: "settings_section_rumble", keys: [
            "checkbox_enable_rumble", "list_rumble_feel", "controller_rumble_intensity", "checkbox_vibrate_fallback",
            "checkbox_enable_device_rumble", "seekbar_vibrate_fallback_strength",
        ]),
        Section(titleKey: "settings_section_motion", keys: [
            "checkbox_gamepad_motion_sensors", "checkbox_gamepad_motion_other_pads", "checkbox_gamepad_motion_fallback", "checkbox_force_device_motion",
            "seekbar_gyro_smoothing",
        ]),
        Section(titleKey: "settings_section_mouse", keys: [
            "checkbox_mouse_emulation", "analog_scrolling", "mouse_mode_list", "checkbox_absolute_mouse_mode",
            "seekbar_trackpad_sensitivity_x", "seekbar_trackpad_sensitivity_y", "checkbox_trackpad_swap_axis",
            "checkbox_trackpad_drag_drop_vibration", "seekbar_trackpad_drag_drop_threshold", "checkbox_enable_touch_sensitivity",
            "checkbox_enable_global_touch_sensitivity", "checkbox_enable_touch_sensitivity_rotation_auto",
            "seekbar_touch_sensitivity_opacity_x", "seekbar_touch_sensitivity_opacity_y", "seekbar_touchpad_sensitivity_opacity",
            "seekbar_touchpad_sensitivity_y_opacity", "checkbox_remember_zoom_pan", "checkbox_gamepad_touchpad_as_mouse",
            "checkbox_mouse_local_cursor", "checkbox_mouse_nav_buttons", "checkbox_multi_touch_gestures",
        ]),
        Section(titleKey: "debug_section_osc", keys: [
            "checkbox_show_onscreen_controls", "seekbar_osc_opacity", "osc_preview", "checkbox_hide_osc_when_has_gamepad",
            "checkbox_vibrate_osc", "checkbox_only_show_L3R3", "checkbox_show_guide_button", "checkbox_enable_analog_stick_new",
            "seekbar_osc_free_analog_stick_opacity", "option_reset_osc_preference",
        ]),
        Section(titleKey: "settings_section_physical_keyboard", keys: [
            "checkbox_force_qwerty", "checkbox_right_alt_as_meta", "checkbox_ignore_synth_events", "checkbox_enable_commit_text",
        ]),
        Section(titleKey: "settings_section_onscreen_keyboard", keys: [
            "checkbox_system_text_keyboard", "onscreen_keyboard_autofit", "seekbar_onscreen_keyboard_height", "seekbar_onscreen_keyboard_width",
            "list_onscreen_keyboard_align_mode", "seekbar_keyboard_axi_opacity", "checkbox_vibrate_keyboard",
            "checkbox_enable_sticky_modifier_key_virtual_keyboard",
        ]),
        Section(titleKey: "settings_section_send_keys", keys: [
            "checkbox_enable_clear_default_special_button", "import_special_button_file", "option_help_custom_keys",
        ]),
        Section(titleKey: "settings_section_clipboard", keys: [
            "checkbox_smart_clipboard_sync", "checkbox_smart_clipboard_sync_toast", "checkbox_hide_clipboard_content",
        ]),
        Section(titleKey: "settings_native_section_stream_menu", keys: [
            "checkbox_back_game_bar", "ui_stream_menu_buttons", "ui_stream_menu_swipe",
        ]),
        Section(titleKey: "settings_native_section_interface", keys: ["ui_haptics"]),
        Section(titleKey: "settings_section_colors", keys: ["ui_dark", "ui_material_you", "ui_palette", "ui_match_game_colors"]),
        Section(titleKey: "settings_section_backgrounds", keys: ["ui_background", "ui_hero_background", "ui_hero_blur", "ui_hero_opacity"]),
        // Ambient mode (DELOS-android #174): between Backgrounds and Interface, as in the approved prototype
        Section(titleKey: "title_ambient_mode", keys: [
            "checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur",
            "checkbox_ambient_remove_letterbox",
        ]),
        // Discord status is in no section of SettingsLayout.kt: Android sorts such a key last (`order` Int.MAX_VALUE), at the end
        // of the Appearance tab's Interface section (NativeSettings.kt:367-373)
        Section(titleKey: "settings_native_section_interface", keys: [
            "ui_interface_size", "ui_reduced_motion", "ui_edge_blur", "ui_clock", "checkbox_disable_warnings", "ui_discord_presence",
        ]),
        Section(titleKey: "settings_native_section_steamgriddb", keys: [
            "covers_sgdb_key", "covers_sgdb_phone", "covers_sgdb_auto", "covers_sgdb_missing", "covers_sgdb_refresh", "covers_sgdb_choose",
        ]),
        Section(titleKey: "settings_native_section_paired_pcs", keys: ["devices_manage", "devices_pair"]),
        Section(titleKey: "settings_native_section_startup", keys: ["ui_default_pc", "ui_skip_start"]),
        Section(titleKey: "settings_native_section_delos", keys: ["about_version", "about_based", "about_device", "list_languages", "about_welcome"]),
        Section(titleKey: "settings_native_section_updates", keys: ["about_update_check", "about_update_now", "about_update_debug_server"]),
        Section(titleKey: "settings_native_section_diagnostics", keys: [
            "about_diag_logs", "pref_debug_info", "about_ps_remote_play_debug", "about_network_preview_debug", "about_hints_reset_debug",
        ]),
        Section(titleKey: "settings_native_section_game_data", keys: ["about_igdb", "about_pcgw", "about_steam", "about_hltb"]),
    ]

    private static let places: [String: (titleKey: String, order: Int)] = {
        var map: [String: (String, Int)] = [:]
        var order = 0
        for section in sections {
            for key in section.keys {
                map[key] = (section.titleKey, order)
                order += 1
            }
        }
        return map
    }()

    /// Where Android shows the row [id]: its section title and its place in the presentation order, nil if not listed.
    static func place(_ id: String) -> (title: String, order: Int)? {
        places[id].map { (L($0.titleKey), $0.order) }
    }
}
