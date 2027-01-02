import DelosData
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

    private static let device = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc], touchscreen: true, haptics: true)

    /// No HDR switch where the device cannot show HDR, unless it is stored as on (then it is the way to switch it off, as on PC).
    @Test func theHDRSwitchShowsOnlyWhereTheDeviceShowsHDR() {
        let fixture = ShellFixture()
        func shown(_ supports: Bool) -> Bool { fixture.playStationRows(on: Self.device, supportsHDR: supports)[.stream]!.contains { $0.id == "checkbox_enable_hdr" } }
        #expect(shown(true) && !shown(false))
        fixture.playStationSettings.hdr = true
        #expect(shown(false))
    }

    /// What a PS4 cannot use has no row: its picture has one format, and internet play is a PS5's.
    @Test func aPs4LeavesOutWhatItCannotStream() {
        let fixture = ShellFixture()
        func ids(_ ps5: Bool) -> Set<String> { Set(fixture.playStationRows(ps5: ps5, on: Self.device).values.joined().map(\.id)) }
        let gone = ids(true).subtracting(ids(false))
        #if os(tvOS)
        #expect(gone == ["video_format", "checkbox_enable_hdr"])
        #else
        #expect(gone == ["video_format", "checkbox_enable_hdr", "ps_internet_play", "ps_internet_handover"])
        #endif
    }

    /// The same tabs, sections and pages as a PC's, with the console's own rows beside the ones they stand for.
    @Test func theRowsStandWhereAPCsDo() {
        let fixture = ShellFixture()
        let rows = fixture.playStationRows(on: Self.device)
        #expect(SettingsTab.on(.playStation) == [.stream, .display, .audio, .controls, .appearance, .devices, .about])
        #expect(rows[.stream]!.map(\.id).prefix(9) == ["list_resolution", "list_fps", "seekbar_bitrate_kbps", "ps_auto_bitrate", "video_format", "checkbox_enable_hdr",
                                                        "ps_metered_bitrate", "ps_metered_auto_bitrate", "ps_unlock_bitrate"])
        #expect(rows[.devices]!.map(\.id) == ["console_add"])
        #expect(ControlsPages.on(.playStation).map(\.id) == ["gamepad", "rumble", "gyroscope", "geranos", "keyboard", "menu"])
        for tab in SettingsTab.on(.playStation) {
            for row in rows[tab]! { #expect(row.tab == tab && SettingsSections.tab(row.id) == tab, "\(row.id)") }
        }
        for section in SettingsSections.sections { #expect(L(section.titleKey) != section.titleKey, "\(section.titleKey)") }
    }

    /// The size and the frame rate that are this screen's own say so, as in a PC's lists.
    @Test func theScreensOwnValuesAreNative() throws {
        func options(_ id: String, _ width: Int, _ height: Int, _ fps: Int) throws -> [String] {
            let device = StreamDevice(pixelWidth: width, pixelHeight: height, maxFramesPerSecond: fps, decodable: [.h264, .hevc])
            let row = try #require(ShellFixture().playStationRows(on: device)[.stream]!.first { $0.id == id })
            guard case .choice(_, let options, _) = row.value else { return [] }
            return options
        }
        #expect(try options("list_resolution", 1920, 1080, 60) == ["640 × 360", "1280 × 720", "Native (1920 × 1080)"])
        #expect(try options("list_resolution", 2796, 1290, 120) == ["640 × 360", "1280 × 720", "1920 × 1080"])
        #expect(try options("list_fps", 1920, 1080, 60) == [L("fps_30"), "Native (60 FPS)"])
        #expect(try options("list_fps", 1920, 1080, 120) == [L("fps_30"), L("fps_60")])
    }

    /// What a PC's row does over a console's settings is kept in them, and nothing else changes there.
    /// The codec's row showed "neverh265" and "forceh265" (2027-01-02).
    @Test func everyChoiceOfAConsoleHasAName() {
        let fixture = ShellFixture(), console = ConsoleSettings.playStation(ps5: true, settings: fixture.playStationSettings, actions: fixture.actions)
        let rows = console.rows(console.form(device: Self.device), status: StatusInks())
        for key in ConsoleRows.keys.sorted() {
            let values = ConsoleRows.choices(key), names = rows.names(key)
            #expect(names.count == values.count, "\(key)")
            for (value, name) in zip(values, names) { #expect(name != value && !name.isEmpty, "\(key): \(name)") }
        }
        #expect(rows.names("video_format") == ["H.264", "HEVC (H.265)"])
    }

    @Test func aChangedRowIsKeptByTheConsole() throws {
        let fixture = ShellFixture(), console = ConsoleSettings.playStation(ps5: true, settings: fixture.playStationSettings, actions: fixture.actions)
        func change(_ id: String, _ direction: Int = 1) throws {
            let form = console.form(device: Self.device), tab = try #require(SettingsSections.tab(id))
            let row = try #require(console.rows(form, status: StatusInks()).rows(tab).first { $0.id == id })
            #expect(console.step(row, by: direction, form), "\(id)")
        }
        let before = fixture.playStationSettings.streamSettings
        try change("checkbox_sgsr")
        try change("list_fps", -1)
        try change("frame_pacing")
        try change("list_device_vibration")
        try change("checkbox_enable_perf_overlay")
        try change("checkbox_gamepad_motion_sensors")
        try change("seekbar_deadzone")
        var expected = before
        expected.set(.upscaler, .bool(true))
        expected.fps = 30
        expected.framePacing = .balanced
        expected.rumble.device = .always
        expected.statisticsOverlay = .full
        expected.set(.gamepadMotionSensors, .bool(false))
        expected.set(.deadzone, .int(6))
        #expect(fixture.playStationSettings.streamSettings == expected)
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
