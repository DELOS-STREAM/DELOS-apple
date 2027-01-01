import Foundation
#if DELOS_XBOX
import DelosXbox
#endif

/// Android's settings presentation order and section titles (`shell/settings/SettingsLayout.kt` of DELOS for Android),
/// shared by catalog and shell rows of every side: a side shows its rows of it (``SettingScopes``). It never defines values,
/// defaults, dependencies or visibility; a key Apple does not have is simply not met.
enum SettingsSections {
    struct Section {
        let tab: SettingsTab
        let titleKey: String
        let keys: [String]
    }

    static let sections: [Section] = controls + [
        // SettingsLayout.kt:14-31 (owner's order, 2026-11-29): the aspect ratio first (it filters the resolutions, 2026-12-01),
        // the four basics, HDR under the codec and its PyroWave colour detail (part of the stream's format), the link test and
        // its advice, the custom values in the same order, then the rest
        Section(tab: .stream, titleKey: "settings_section_video", keys: [
            "list_aspect_ratio", "list_resolution"] + xboxSize + ["list_fps", "seekbar_bitrate_kbps", "ps_auto_bitrate", "video_format"] + xboxFormat + ["list_pyrowave_chroma", "checkbox_enable_hdr",
            "link_test", "link_use_recommended", "edit_diy_w_h", "custom_refresh_rate", "edit_diy_bitrate",
            "seekbar_metered_bitrate_kbps", "ps_metered_bitrate", "ps_metered_auto_bitrate", "ps_unlock_bitrate", "checkbox_unlock_fps",
        ]),
        Section(tab: .stream, titleKey: "settings_section_timing", keys: [
            "frame_pacing", "pref_low_latency_frame_balance", "checkbox_ultra_low_latency", "checkbox_async_decode",
        ]),
        Section(tab: .stream, titleKey: "settings_section_network", keys: ["checkbox_prevent_packet_loss", "ps_keyframe_on_loss", "ps_visible_loss"]),
        // Internet play (a PS5): the opt-in, the handover of a home stream to it, and the sign-out of the PSN sign-in it keeps
        Section(tab: .stream, titleKey: "ps_settings_section_internet", keys: [ConsoleSettings.internetPlay, "ps_internet_handover", ConsoleSettings.psnSignOut]),
    ] + xboxCloud + [
        Section(tab: .display, titleKey: "settings_section_picture", keys: [
            "list_video_scale_mode", "list_display_cutout", "seekbar_resolution_scale_factor", "checkbox_auto_orientation",
            "checkbox_auto_invert_video_resolution", "checkbox_enable_view_top_center", "checkbox_full_range",
        ]),
        Section(tab: .display, titleKey: "settings_section_enhancement", keys: [
            "checkbox_sgsr", "list_sgsr_quality", "list_pearl_net", "seekbar_sgsr_sharpness", "list_sgsr_supersampling_level", "list_frame_generation",
            "gpu_benchmark_run", "checkbox_ignore_gpu_fit",
        ]),
        Section(tab: .display, titleKey: "settings_section_refresh", keys: [
            "list_vrr", "checkbox_reduce_refresh_rate", "checkbox_enforce_display_mode",
        ]),
        Section(tab: .display, titleKey: "settings_native_section_displays", keys: [
            "checkbox_use_virtual_display", "checkbox_enable_fullexdisplay", "checkbox_enable_pip", "display_second_role",
            "display_main_screen", "display_companion_dim", "display_companion_dim_minutes",
        ]),
        Section(tab: .display, titleKey: "settings_native_section_statistics", keys: [
            "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite", "seekbar_stats_size", "ui_stats_position",
        ]),
        Section(tab: .audio, titleKey: "settings_section_stream_audio", keys: [
            "list_audio_config", "checkbox_enable_audiofx", "checkbox_sound_on_device", "ps_sound_on_device", "checkbox_host_audio", "ps_audio_buffer",
            "ps_swap_channels", "ps_microphone",
        ]),
        Section(tab: .audio, titleKey: "settings_native_section_interface", keys: ["ui_sounds"]),
        Section(tab: .appearance, titleKey: "settings_section_colors", keys: ["ui_dark", "ui_material_you", "ui_palette", "ui_match_game_colors"]),
        Section(tab: .appearance, titleKey: "settings_section_backgrounds", keys: ["ui_background", "ui_hero_background", "ui_hero_blur", "ui_hero_opacity"]),
        // Ambient mode (DELOS-android #174): between Backgrounds and Interface, as in the approved prototype
        Section(tab: .appearance, titleKey: "title_ambient_mode", keys: [
            "checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur",
            "checkbox_ambient_remove_letterbox",
        ]),
        // Discord status is in no section of SettingsLayout.kt: Android sorts such a key last (`order` Int.MAX_VALUE), at the end
        // of the Appearance tab's Interface section (NativeSettings.kt:367-373)
        Section(tab: .appearance, titleKey: "settings_native_section_interface", keys: [
            "ui_interface_size", "ui_reduced_motion", "ui_edge_blur", "ui_clock", "checkbox_disable_warnings", "ui_discord_presence",
        ]),
        Section(tab: .covers, titleKey: "settings_native_section_steamgriddb", keys: [
            "covers_sgdb_key", "covers_sgdb_phone", "covers_sgdb_auto", "covers_sgdb_missing", "covers_sgdb_refresh", "covers_sgdb_choose",
        ]),
        Section(tab: .devices, titleKey: "settings_native_section_paired_devices", keys: ["devices_manage", "devices_pair", DevicesSetting.addConsoleID]),
        Section(tab: .devices, titleKey: "settings_native_section_startup", keys: ["ui_default_pc", "ui_skip_start"]),
    ] + xboxAccount + [
        Section(tab: .about, titleKey: "settings_native_section_delos", keys: ["about_version", "about_device", "list_languages", "about_welcome", "about_privacy"]),
        Section(tab: .about, titleKey: "settings_native_section_updates", keys: ["about_update_check", "about_update_now", "about_update_debug_server"]),
        Section(tab: .about, titleKey: "settings_native_section_diagnostics", keys: [
            "about_diag_logs", DiagnosticsActions.report, DiagnosticsActions.save, DiagnosticsActions.share, DiagnosticsActions.clear]
                + DiagnosticsActions.tests + ["pref_debug_info", HapticsTrialSetting.id, "about_ps_remote_play_debug", "about_network_preview_debug", "about_hints_reset_debug",
        ]),
        Section(tab: .about, titleKey: "settings_native_section_game_data", keys: ["about_igdb", "about_pcgw", "about_steam", "about_hltb"]),
    ]

    /// The icon of the heading [title]: what the section is about, none of its rows' and not its tab's (`SettingsLayout.icon`).
    static func icon(_ title: String) -> String {
        guard let icon = icons[title] else {
            assertionFailure("A section without an icon: \(title)")
            return Symbols.settings
        }
        return icon
    }

    private static let icons: [String: String] = {
        var icons = [
            "settings_section_video": Symbols.movie, "settings_section_timing": Symbols.schedule, "settings_section_network": Symbols.wifi,
            "ps_settings_section_internet": Symbols.mapPin, "settings_section_picture": Symbols.aspectRatio, "settings_section_enhancement": Symbols.hdrOn,
            "settings_section_refresh": Symbols.refresh, "settings_native_section_displays": Symbols.devices, "settings_native_section_statistics": Symbols.taskManager,
            "settings_section_stream_audio": Symbols.volumeHeadphones, "settings_native_section_interface": Symbols.viewCompact, "settings_section_colors": Symbols.style,
            "settings_section_backgrounds": Symbols.landscape, "title_ambient_mode": Symbols.brightnessMedium, "settings_native_section_steamgriddb": Symbols.image,
            "settings_native_section_paired_devices": Symbols.remoteMonitor, "settings_native_section_startup": Symbols.rocketLaunch,
            "settings_native_section_delos": Symbols.sailing, "settings_native_section_updates": Symbols.download, "settings_native_section_diagnostics": Symbols.debug,
            "settings_native_section_game_data": Symbols.metadata, "settings_section_touchscreen": Symbols.swipeUp, "settings_page_mouse": Symbols.cursor,
            "title_checkbox_mouse_emulation": Symbols.joystick, "settings_section_onscreen_keyboard": Symbols.keyboardFull,
            "settings_section_physical_keyboard": Symbols.keyLayout, "settings_section_send_keys": Symbols.send, "settings_section_clipboard": Symbols.copySummary,
        ]
        #if DELOS_XBOX
        icons["xbox_side_cloud"] = Symbols.cloud
        icons["xbox_account"] = Symbols.badge
        #endif
        return Dictionary(icons.map { (L($0.key), $0.value) }) { first, _ in first }
    }()

    /// Controls, page by page (``ControlsPages``).
    private static var controls: [Section] {
        ControlsPages.all.flatMap { page in
            page.groups.map { Section(tab: .controls, titleKey: $0.titleKey ?? page.labelKey, keys: $0.keys) }
                + (page.advanced.isEmpty ? [] : [Section(tab: .controls, titleKey: "debug_advanced_label", keys: page.advanced)])
        }
    }

    // What only an XBOX has, nothing in a build without the part
    #if DELOS_XBOX
    private static let xboxSize = [XboxPrefs.size], xboxFormat = [XboxSettings.format]
    private static let xboxCloud = [Section(tab: .stream, titleKey: "xbox_side_cloud", keys: [XboxSettings.server])]
    private static let xboxAccount = [Section(tab: .account, titleKey: "xbox_account", keys: [
        XboxSettings.plan, XboxSettings.hours, XboxSettings.pictures, XboxSettings.who, XboxSettings.signIn, XboxSettings.signOut,
    ])]
    #else
    private static let xboxSize: [String] = [], xboxFormat: [String] = [], xboxCloud: [Section] = [], xboxAccount: [Section] = []
    #endif

    private static let places: [String: (titleKey: String, order: Int, tab: SettingsTab)] = {
        var map: [String: (String, Int, SettingsTab)] = [:]
        var order = 0
        for section in sections {
            for key in section.keys {
                map[key] = (section.titleKey, order, section.tab)
                order += 1
            }
        }
        return map
    }()

    /// The tab of the row [id].
    static func tab(_ id: String) -> SettingsTab? { SettingsPage.isEntry(id) ? .controls : places[id]?.tab }

    /// Where Android shows the row [id]: its section title and its place in the presentation order, nil if not listed.
    static func place(_ id: String) -> (title: String, order: Int)? {
        // The rows of two pages never share a section: "Advanced" is a page's own
        places[id].map { (SettingsPageText.way(id, ControlsPages.all) ?? L($0.titleKey), $0.order) }
    }
}
