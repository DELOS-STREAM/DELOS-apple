import DelosCore
import DelosData
import Testing
@testable import DelosInput
@testable import DelosUI

/// iPhone 14 Pro Max: 2796 × 1290, 120 Hz, H.264 and HEVC in hardware.
private let iPhone = StreamDevice(pixelWidth: 1290, pixelHeight: 2796, maxFramesPerSecond: 120, decodable: [.h264, .hevc])

@Suite struct SettingsFormTests {
    private let hdrPhone = StreamDevice(
        pixelWidth: 1290, pixelHeight: 2796, maxFramesPerSecond: 120, decodable: [.h264, .hevc, .hevcMain10], hdrDisplay: true)


    @Test(arguments: [("0.1", "1", 1000), ("9999", "1000", 1_000_000), ("20.125", "20.125", 20_125)])
    func manualBitrateTextShowsTheStoredValue(input: String, shown: String, kbps: Int) {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        #expect(form.setText(SettingKey.customBitrate.rawValue, input) == nil)
        #expect(form.settings.bitrateKbps == kbps)
        #expect(form.catalogRow(SettingKey.customBitrate.rawValue)?.value == .text(shown))
    }
    @Test func theHDRRowIsOfferedOnlyWithAnHDRDisplayAndAMain10Decoder() {
        let ids = { (device: StreamDevice) in StreamSettingsForm(settings: StreamSettings(), device: device).rows(.stream).map(\.id) }
        #expect(ids(hdrPhone).contains("checkbox_enable_hdr"))
        #expect(!ids(iPhone).contains("checkbox_enable_hdr"))
        var noDisplay = hdrPhone
        noDisplay.hdrDisplay = false
        #expect(!ids(noDisplay).contains("checkbox_enable_hdr"))
        var noDecoder = hdrPhone
        noDecoder.decodable = [.h264, .hevc]
        #expect(!ids(noDecoder).contains("checkbox_enable_hdr"))
    }

    @Test func theHDRRowShowsAndroidsLabelAndHelpAndToggles() throws {
        var form = StreamSettingsForm(settings: StreamSettings(), device: hdrPhone)
        let row = try #require(form.rows(.stream).first { $0.id == StreamSettingsForm.hdr })
        // Settings shows it in Video right under the codec (SettingsLayout.kt:22-23)
        let grouped = form.rows(.stream).groupedBySection().map(\.id)
        #expect(grouped.firstIndex(of: StreamSettingsForm.hdr) == grouped.firstIndex(of: "video_format").map { $0 + 1 })
        #expect(row.label == "HDR video")
        #expect(row.help == L("help_checkbox_enable_hdr"))
        #expect(row.value == .toggle(false))
        let on = form.step(StreamSettingsForm.hdr, by: 1)
        #expect(on)
        #expect(form.settings.hdr)
        #expect(form.catalogRow(StreamSettingsForm.hdr)?.value == .toggle(true))
        let off = form.step(StreamSettingsForm.hdr, by: -1)
        #expect(off)
        #expect(!form.settings.hdr)
        // A device without HDR cannot switch the stored value
        var plain = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        let changed = plain.step(StreamSettingsForm.hdr, by: 1)
        #expect(!changed)
    }

    @Test func aStoredHDRFlagOnADeviceWithoutHDRKeepsTheRowUntilItIsSwitchedOff() {
        var stored = StreamSettings()
        stored.hdr = true
        var form = StreamSettingsForm(settings: stored, device: iPhone)
        #expect(form.rows(.stream).contains { $0.id == StreamSettingsForm.hdr })
        let cleared = form.step(StreamSettingsForm.hdr, by: 1)
        #expect(cleared)
        #expect(!form.settings.hdr)
        #expect(!form.rows(.stream).contains { $0.id == StreamSettingsForm.hdr })
    }

    @Test func theTabsHoldTheirRowsInAndroidsOrder() {
        let form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        #expect(form.rows(.stream).prefix(6).map(\.id) == ["list_aspect_ratio", "list_resolution", "list_fps", "seekbar_bitrate_kbps", "seekbar_metered_bitrate_kbps", "frame_pacing"])
        #expect(form.rows(.audio).map(\.id) == ["list_audio_config", "checkbox_host_audio"])
        #expect(Set(form.rows(.stream).map(\.section)) == ["Video Settings", "Advanced Settings"])
        #expect(form.rows(.audio)[1].section == "Host Settings")
        #expect(SettingsTab.allCases == [.stream, .display, .audio, .controls, .appearance, .covers, .devices, .about])
        #expect(SettingsTab.stream.step(1) == .display)
        #expect(SettingsTab.appearance.step(1) == .covers)
        #expect(SettingsTab.covers.step(1) == .devices)
        #expect(SettingsTab.stream.step(-1) == .about)
        #expect(SettingsTab.devices.step(1) == .about)
        #expect(SettingsTab.about.step(1) == .stream)
    }

    @Test func theRowsShowAndroidsLabels() throws {
        let form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        let rows = form.rows(.stream)
        func value(_ id: String) -> SettingValue? { rows.first { $0.id == id }?.value }
        let display = StreamResolution.forDisplay(pixelWidth: 1290, pixelHeight: 2796)
        guard case let .choice(resolution, options, selected) = value("list_resolution") else { Issue.record("resolution"); return }
        #expect(resolution == "Automatic · \(AspectRatios.name(display))")
        #expect(selected == 0)
        #expect(options == ["Automatic · \(AspectRatios.name(display))", "1560 × 720", "2340 × 1080", "Native (2796 × 1290)", "3122 × 1440", "4682 × 2160"])
        guard case let .choice(fps, rates, _) = value("list_fps") else { Issue.record("fps"); return }
        #expect(fps == "60 FPS")
        #expect(rates == ["30 FPS", "60 FPS", "90 FPS", "120 FPS"])
        guard case let .slider(kbps, range, step, divisor, unit) = value("seekbar_bitrate_kbps") else { Issue.record("bitrate"); return }
        #expect(kbps == StreamPlan.defaultBitrateKbps(width: display.width, height: display.height, fps: 60))
        #expect(range == 1000...1_000_000 && step == 1000 && divisor == 1000 && unit == " Mbps")
        guard case let .choice(codec, codecs, _) = value("video_format") else { Issue.record("codec"); return }
        #expect(codec == "Automatic")
        #expect(codecs == ["Automatic", "H.264", "HEVC (H.265)"])
        #expect(rows.first { $0.id == "video_format" }?.help == "Automatic\n" + L("help_video_format_auto"))
        let hostAudio = form.rows(.audio).first { $0.id == "checkbox_host_audio" }
        #expect(hostAudio?.value == .toggle(false))
        #expect(hostAudio?.label == "Sound on the PC")
    }

    @Test func leftAndRightStepThroughTheChoicesAndWrap() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        form.step("video_format", by: -1)
        #expect(form.settings.codec == .hevc)
        form.step("video_format", by: 1)
        #expect(form.settings.codec == .automatic)
        form.step("list_fps", by: 1)
        #expect(form.settings.fps == 90)
        form.step("list_resolution", by: 1)
        #expect(form.settings.resolution == StreamResolution(width: 1560, height: 720))
        form.step("list_resolution", by: -1)
        #expect(form.settings.resolution == nil)
        form.step("list_resolution", by: -1)
        #expect(form.settings.resolution == StreamResolution(width: 4682, height: 2160))
        form.step("checkbox_host_audio", by: 1)
        #expect(form.settings.playAudioOnHost)
        // Lowest latency by default, as on Android; Android's order (phase lock, Fast V-Sync, lowest latency, balanced, cap, smoothness, Warp, Warp 2), wrapping
        #expect(form.settings.framePacing == .lowestLatency)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .balanced)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .capFPS)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .smoothness)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .warp)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .warp2)
        form.step("frame_pacing", by: 1)
        #expect(form.settings.framePacing == .phaseLock)
    }

    @Test func aPickedValueIsStored() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        form.pick("list_resolution", option: 2)
        #expect(form.settings.resolution == StreamResolution(width: 2340, height: 1080))
        form.pick("list_fps", option: 3)
        #expect(form.settings.fps == 120)
        form.pick("video_format", option: 1)
        #expect(form.settings.codec == .h264)
        // An index outside the list changes nothing
        form.pick("video_format", option: 9)
        #expect(form.settings.codec == .h264)
    }

    @Test func theBitrateFollowsUntilTheSliderMoves() {
        var form = StreamSettingsForm(settings: StreamSettings(resolution: StreamResolution(width: 1920, height: 1080)), device: iPhone)
        #expect(form.effectiveBitrate == 20000)
        form.step("list_fps", by: 2)
        #expect(form.effectiveBitrate == 28000)
        form.step("seekbar_bitrate_kbps", by: 1)
        #expect(form.settings.bitrateKbps == 29000)
        form.step("list_fps", by: -2)
        #expect(form.effectiveBitrate == 29000)
        // The slider lands on whole Mbps within its range
        form.setBitrate(45_400)
        #expect(form.settings.bitrateKbps == 45000)
        form.setBitrate(-5)
        #expect(form.settings.bitrateKbps == 1000)
        form.setBitrate(2_000_000)
        #expect(form.settings.bitrateKbps == 1_000_000)
        let changed = form.step("seekbar_bitrate_kbps", by: 1)
        #expect(!changed)
    }

    @Test func aHeldSliderSpeedsUpLikeAndroid() {
        #expect(StreamSettingsForm.sliderAcceleration(steps: 999, repeatCount: 0) == 1)
        #expect(StreamSettingsForm.sliderAcceleration(steps: 999, repeatCount: 10) == 5)
        #expect(StreamSettingsForm.sliderAcceleration(steps: 999, repeatCount: 25) == 10)
        // At most a fortieth of the range
        #expect(StreamSettingsForm.sliderAcceleration(steps: 999, repeatCount: 40) == 24)
        #expect(StreamSettingsForm.sliderAcceleration(steps: 20, repeatCount: 40) == 1)
    }

    @Test func aChoiceTheDeviceLacksIsReplacedWhenTheScreenOpens() {
        var stored = StreamSettings(fps: 144)
        stored.codec = .av1
        let form = StreamSettingsForm(settings: stored, device: iPhone)
        #expect(form.settings.fps == 60)
        #expect(form.settings.codec == .automatic)
    }

    @Test func theHelpPutsTheValueBeforeWhatTheSettingDoes() {
        // A chosen value with its own text shows that text alone (Android SettingsHelp.kt:43, owner 2026-12-01)
        #expect(StreamSettingsForm.details(value: "1080p", explanation: "Requests a 1920 × 1080 stream.", unavailable: false, about: "About.")
            == "1080p\nRequests a 1920 × 1080 stream.")
        #expect(StreamSettingsForm.details(value: "x", explanation: nil, unavailable: true, about: "About.")
            == "About.\n" + L("help_note_unavailable"))
        #expect(StreamSettingsForm.details(value: "x", explanation: nil, unavailable: false, about: "About.") == "About.")
    }

    /// Settings → Controls → Stream menu (`nativeSettings` of DELOS for Android): the player's own button beside Select + Start (the list
    /// clears them or records) and the swipe toggle, after the interface rows.
    @Test func theStreamMenuRowsShowOnlyThePlayersOwnButtons() throws {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPhone)
        let rows = form.streamMenuRows(.controls)
        #expect(rows.map(\.id) == ["ui_stream_menu_buttons", "ui_stream_menu_swipe", "checkbox_back_game_bar"])
        #expect(Set(rows.map(\.section)) == ["Stream menu"])
        #expect(form.streamMenuRows(.stream).isEmpty)
        let buttons = try #require(rows.first)
        #expect(buttons.label == "Extra stream menu button")
        // Select + Start always open the menu (owner, 2026-12-28), so nothing is set
        #expect(buttons.value == .choice(label: "Not set", options: ["Not set", "Record buttons"], selected: 0))
        #expect(buttons.help == L("settings_menu_buttons_windows_back_description"))
        // What a profile stored as the old default is no button of the player's own
        form.setMenuButtons([.select, .start])
        #expect(form.streamMenuRows(.controls)[0].value == buttons.value)
        // Back is Select here, so it stays the player's choice (``GuideTapHold``)
        #expect(rows[2].value == .toggle(false))
        form.setMenuButtons([.r3, .l3])
        #expect(form.settings.streamMenuButtons == ["l3", "r3"])
        #expect(form.streamMenuRows(.controls)[0].value == .choice(label: "L3 + R3", options: ["Not set", "Record buttons"], selected: nil))
        form.setMenuButtons([.select, .start, .home])
        #expect(StreamMenuButtonsText.label(form.menuButtonsChosen) == "Select + Start + Home")
        // "Not set" clears them
        form.pick(StreamSettingsForm.menuButtons, option: 0)
        #expect(form.settings.streamMenuButtons.isEmpty)
        // The swipe is on by default and toggles
        #expect(form.streamMenuRows(.controls)[1].value == .toggle(true))
        let toggled = form.step(StreamSettingsForm.menuSwipe, by: 1)
        #expect(toggled)
        #expect(!form.settings.streamMenuSwipe)
    }
}

@MainActor
@Suite struct SettingsNavigationTests {
    @Test func settingsAndProfileTakeEachOthersPlace() {
        let navigator = Navigator(root: .start)
        navigator.push(.home(hostID: "pc"))
        navigator.openFromNavigation(.settings)
        #expect(navigator.stack.map(\.screen) == [.start, .home(hostID: "pc"), .settings])
        navigator.openFromNavigation(.profile)
        #expect(navigator.stack.map(\.screen) == [.start, .home(hostID: "pc"), .profile])
        // The current one stays as it is
        navigator.openFromNavigation(.profile)
        #expect(navigator.stack.count == 3)
        #expect(navigator.back())
        #expect(navigator.current == .home(hostID: "pc"))
    }

    @Test func theNavigationAndTheSideMenuBelongToAndroidsScreens() {
        #expect(Screen.home(hostID: "pc").showsNavigation && Screen.settings.showsNavigation && Screen.profile.showsNavigation)
        #expect(!Screen.start.showsNavigation && Screen.start.hasSideMenu)
        #expect(!Screen.pair.hasSideMenu && !Screen.stream(hostID: "pc", appID: 1).hasSideMenu && !Screen.boot.hasSideMenu)
    }

    @Test func onlyDirectionsRepeatWhileHeld() {
        #expect(MenuInput.repeats(.up) && MenuInput.repeats(.right))
        #expect(!MenuInput.repeats(.accept) && !MenuInput.repeats(.nextTab) && !MenuInput.repeats(.menu))
    }
}
