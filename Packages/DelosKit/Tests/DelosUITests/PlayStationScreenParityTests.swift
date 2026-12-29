import Foundation
import Testing
@testable import DelosUI

@MainActor @Suite struct PlayStationScreenParityTests {
    @Test func resolutionsMatchTheConsoleChoices() {
        #expect(PlayStationSettingsHelp.resolutions == ["640x360", "1280x720", "1920x1080"])
    }

    @Test func consoleRowsNeverUsePCHelp() {
        for key in ["list_resolution", "list_fps", "video_format", "checkbox_enable_hdr"] {
            #expect(PlayStationSettingsHelp.key(for: key) == "ps_help_\(key)")
        }
        #expect(PlayStationSettingsHelp.key(for: "frame_pacing") == "ps_help_frame_pacing")
    }

    /// PsSettingsScreen.kt:221 with SettingsCapabilities.kt:135: no HDR switch where the device cannot show HDR, unless it is
    /// stored as on (then it is the way to switch it off, as on PC).
    @Test func theHDRSwitchShowsOnlyWhereTheDeviceShowsHDR() {
        #expect(PlayStationSettingsScreen.shows("checkbox_enable_hdr", supportsHDR: true, hdr: false))
        #expect(!PlayStationSettingsScreen.shows("checkbox_enable_hdr", supportsHDR: false, hdr: false))
        #expect(PlayStationSettingsScreen.shows("checkbox_enable_hdr", supportsHDR: false, hdr: true))
        #expect(PlayStationSettingsScreen.shows("video_format", supportsHDR: false, hdr: false))
    }

    @Test func theStreamTabIsOrderedAsOnPC() {
        // PsSettingsLogicTest.kt:92-95 and ShellSettingsTest.kt:73-74: the automatic switch right under the bitrate slider,
        // HDR right under the codec, frame pacing in its own Timing section
        #expect(PlayStationSettingsScreen.tabKeys[0] == [
            "list_resolution", "list_fps", "seekbar_bitrate_kbps", "ps_auto_bitrate", "video_format", "checkbox_enable_hdr",
            "ps_unlock_bitrate", "ps_metered_bitrate", "ps_metered_auto_bitrate", "frame_pacing",
        ])
        #expect(PlayStationSettingsScreen.tabSections[0].last == .init(titleKey: "settings_section_timing", keys: ["frame_pacing"]))
        let keys = PlayStationSettingsScreen.tabKeys.flatMap { $0 }
        #expect(Set(keys).count == keys.count)
    }

    @Test func consoleTabsPinAndroidsSectionOrder() {
        // PsSettingsLogicTest.kt:56-87 (`console tabs pin localized section order and every visible key occurs once`)
        #expect(PlayStationSettingsScreen.tabSections.map { $0.map(\.titleKey) } == [
            ["settings_section_video", "settings_section_timing"],
            ["settings_section_picture", "settings_section_enhancement", "settings_native_section_displays", "settings_native_section_statistics"],
            ["settings_section_network", "ps_settings_section_internet"],
            ["settings_section_controllers", "settings_section_rumble", "settings_section_motion"],
            ["settings_section_stream_audio"],
            ["title_ambient_mode", "settings_native_section_interface"],
        ])
        // Picture holds Video scale mode and Camera cutout; Picture-in-Picture sits under Displays
        #expect(PlayStationSettingsScreen.tabSections[1][0].keys == ["list_video_scale_mode", "list_display_cutout"])
        #expect(PlayStationSettingsScreen.tabSections[1][2].keys == ["checkbox_enable_pip"])
        // Enhancement ends as on PC (PsSettingsLogicTest.kt:74-78): DELOS Tide, the device benchmark again, Ignore benchmark limits
        #expect(PlayStationSettingsScreen.tabSections[1][1].keys.suffix(3) == ["list_frame_generation", "gpu_benchmark_run", "checkbox_ignore_gpu_fit"])
        // The last tab, Appearance as on a PC, holds Ambient mode and the profile's Edge blur (PsSettingsLogicTest.kt, 695b152d7)
        #expect(PlayStationSettingsScreen.tabKeys[5]
                == ["checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur",
                    "checkbox_ambient_remove_letterbox", "ui_edge_blur"])
        #expect(PlayStationSettingsScreen.tabKeys[3] == [
            "seekbar_deadzone", "checkbox_flip_face_buttons", "ps_touchscreen_touchpad",
            "checkbox_enable_rumble", "list_rumble_feel", "controller_rumble_intensity", "checkbox_vibrate_fallback",
            "checkbox_gamepad_motion_fallback", "checkbox_force_device_motion", "seekbar_gyro_smoothing", "ps_gyro_aim", "ps_gyro_aim_h", "ps_gyro_aim_v",
        ])
        // PsSettingsLayout.kt:46-53,76-83: Prevent packet loss opens Network, Sound on device opens Stream audio; the
        // video queue has no Apple counterpart (no queue before the decoder)
        #expect(PlayStationSettingsScreen.tabKeys[2] == ["checkbox_prevent_packet_loss", "ps_keyframe_on_loss", "ps_visible_loss", "ps_internet_play", "ps_internet_handover", "ps_psn_sign_out"])
        #expect(PlayStationSettingsScreen.tabKeys[4] == ["ps_sound_on_device", "ps_audio_buffer", "ps_swap_channels", "ps_microphone"])
        // Every section title has a text
        for section in PlayStationSettingsScreen.tabSections.flatMap({ $0 }) {
            #expect(L(section.titleKey) != section.titleKey, "\(section.titleKey)")
        }
    }

    @Test func savedAccountIsFirstOnEveryPlatform() {
        let saved = Data(repeating: 1, count: 8).base64EncodedString()
        for webSignIn in [false, true] {
            #expect(PlayStationPairingFocus.account(saved: saved, webSignIn: webSignIn) == "ps-account-keep")
        }
        #expect(PlayStationPairingFocus.account(saved: nil, webSignIn: true) == "ps-sign-in")
        #expect(PlayStationPairingFocus.account(saved: "invalid", webSignIn: false) == "ps-account-manual")
    }

    @Test func emptyDiscoveryStartsOnSearchNotManualAddress() {
        #expect(PlayStationPairingFocus.find(address: nil) == "ps-search")
        #expect(PlayStationPairingFocus.find(address: "192.0.2.1") == "ps-found-192.0.2.1")
    }

    /// PsSettingsLogicTest of DELOS for Android: the internet play switch reuses a kept sign-in and opens the sign-in only
    /// without one (owner, 2026-12-12: sign in once).
    @Test func theInternetPlaySwitchReusesAKeptSignIn() {
        var calls = ""
        func flip(_ want: Bool, signedIn: Bool, accepted: Bool) -> PlayStationSettingsHelp.InternetSwitch {
            PlayStationSettingsHelp.switchInternetPlay(want: want, signedIn: signedIn,
                                                       turnOn: { calls += "on "; return accepted }, turnOff: { calls += "off " })
        }
        // Off keeps the sign-in: only turned off, never signed out
        #expect(flip(false, signedIn: true, accepted: true) == .off)
        #expect(calls == "off ")
        // On with a kept sign-in PSN still accepts: no sign-in screen
        calls = ""
        #expect(flip(true, signedIn: true, accepted: true) == .on)
        #expect(calls == "on ")
        // PSN refused the kept sign-in: the sign-in screen
        #expect(flip(true, signedIn: true, accepted: false) == .signIn)
        // Never signed in: the sign-in screen at once, PSN not asked
        calls = ""
        #expect(flip(true, signedIn: false, accepted: true) == .signIn)
        #expect(calls == "")
        // Sign out of PSN sits with the internet play rows: a PS5 only
        #expect(PlayStationSettingsScreen.shows("ps_psn_sign_out", ps5: false) == false)
    }

    /// Pairing's "Also play over the internet" (PsPairInternetTest of DELOS for Android).
    @Test func pairInternetOfferedOnlyForAPs5WhileInternetPlayIsOff() {
        #expect(PlayStationPairInternet.offered(platform: true, ps5: true, internetOn: false))
        #expect(!PlayStationPairInternet.offered(platform: true, ps5: false, internetOn: false))
        #expect(!PlayStationPairInternet.offered(platform: true, ps5: true, internetOn: true))
        #expect(!PlayStationPairInternet.offered(platform: false, ps5: true, internetOn: false))
    }

    @Test func pairInternetTickedBoxKeepsTheTokensAndHidesTheSavedAccount() {
        #expect(PlayStationPairInternet.keepsTokens(internetOn: false, offered: true, ticked: true))
        #expect(!PlayStationPairInternet.keepsTokens(internetOn: false, offered: true, ticked: false))
        #expect(!PlayStationPairInternet.keepsTokens(internetOn: false, offered: false, ticked: true))
        #expect(PlayStationPairInternet.keepsTokens(internetOn: true, offered: false, ticked: false))
        let saved = Data(repeating: 1, count: 8).base64EncodedString()
        #expect(PlayStationPairInternet.saved(saved, offered: true, ticked: false) == saved)
        #expect(PlayStationPairInternet.saved(saved, offered: true, ticked: true) == nil)
        #expect(PlayStationPairInternet.saved(saved, offered: false, ticked: true) == saved)
    }

    @Test func pairInternetBoxStartsUntickedForTheNextConsole() {
        // Back to the search and on to a console again: the box is not still ticked, the saved account shows and is focused
        let model = PlayStationPairing(step: .account)
        model.internetTicked = true
        #expect(model.back())
        #expect(model.step == .find)
        #expect(!model.internetTicked)
    }
}
