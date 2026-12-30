import DelosInput
import DelosMedia
import Foundation
import Testing
@testable import DelosData

@Suite struct GameSettingsTests {
    private func store() -> GameSettingsStore { GameSettingsStore(suiteName: "delos.tests.\(UUID().uuidString)") }

    private func profile() -> StreamSettings {
        var settings = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080), fps: 60, bitrateKbps: 30_000)
        settings.codec = .hevc
        settings.framePacing = .balanced
        return settings
    }

    @Test func anAppThatOverridesNothingFollowsTheProfile() {
        let none = GameSettingsOverride()
        #expect(none.isEmpty && none.count == 0)
        #expect(none.merged(onto: profile()) == profile())
    }

    @Test func overridesLieOverTheProfileAndTheRestFollowsIt() {
        var game = GameSettingsOverride()
        game.resolution = .fixed(StreamResolution(width: 1280, height: 720))
        game.fps = 120
        game.playAudioOnHost = true
        let merged = game.merged(onto: profile())
        #expect(merged.resolution == StreamResolution(width: 1280, height: 720) && merged.fps == 120 && merged.playAudioOnHost)
        #expect(merged.bitrateKbps == 30_000 && merged.codec == .hevc && merged.framePacing == .balanced)
        // A later edit of the profile shows through every setting the app does not override
        var edited = profile()
        edited.bitrateKbps = 50_000
        edited.fps = 30
        #expect(game.merged(onto: edited).bitrateKbps == 50_000 && game.merged(onto: edited).fps == 120)
    }

    @Test func theDisplaysOwnResolutionIsAnOverrideToo() {
        var game = GameSettingsOverride()
        game.resolution = .automatic
        #expect(game.merged(onto: profile()).resolution == nil)
        #expect(game.keys == [.resolution])
    }

    @Test func anEditMakesOnlyWhatItChangedCustomEvenWhenItEqualsTheProfile() {
        var game = GameSettingsOverride()
        var after = profile()
        after.codec = .h264
        game.record(from: profile(), to: after)
        #expect(game.keys == [.codec] && game.codec == .h264)
        // Going back to the profile's value is still an override: only a reset removes it
        game.record(from: after, to: profile())
        #expect(game.codec == .hevc && game.keys == [.codec])
        // Nothing changed, nothing recorded
        var untouched = GameSettingsOverride()
        untouched.record(from: profile(), to: profile())
        #expect(untouched.isEmpty)
    }

    @Test func theSharpnessRowKeepsEachModesOwnValueForTheApp() {
        var profile = StreamSettings()
        profile.set(.upscalerSharpness, .int(30))
        // The app's settings switch to Sharpen only and move its Sharpness; DELOS Pearl's waits parked
        var after = profile
        after.set(.upscalerMode, .text("sharpen"))
        after.keepSharpness(leaving: .pearl)
        after.set(.upscalerSharpness, .int(80))
        var game = GameSettingsOverride()
        game.record(from: profile, to: after)
        let mode = GameSettingsOverride.Key(.upscalerMode)!
        // The parked value is part of the Sharpness row, not a setting of its own
        #expect(game.keys == [mode, .sharpness] && game.count == 2)
        #expect(GameSettingsOverride.Key(rawValue: "ui_sharpness_pearl")?.row == .sharpness)
        #expect(!GameSettingsOverride.Key.allCases.contains { $0.rawValue.hasPrefix("ui_sharpness_") })
        let merged = game.merged(onto: profile).upscalerSettings
        #expect(merged.sharpness == 80 && merged.parkedSharpness == [.pearl: 30])
        // Following the profile again lets go of the parked value too
        game.reset(.sharpness)
        #expect(game.keys == [mode] && game.values["ui_sharpness_pearl"] == nil)
    }

    @Test func aRowResetsAndTheUndoPutsBackOnlyWhatIsMissing() {
        var game = GameSettingsOverride()
        game.fps = 90
        game.codec = .av1
        game.playAudioOnHost = true
        let backup = game
        game.reset(.frameRate)
        game.reset(.codec)
        game.reset(.hostAudio)
        #expect(game.isEmpty)
        // Changed since the reset: kept, not overwritten by the backup
        game.codec = .h264
        game.restoreMissing(from: backup)
        #expect(game.fps == 90 && game.codec == .h264 && game.playAudioOnHost == true)
    }

    @Test func storedOverridesAreSparseAndKeptPerProfilePCAndApp() {
        let store = store()
        var game = GameSettingsOverride()
        game.fps = 120
        store.save(game, profile: "a", hostID: "pc1", appID: 7)
        #expect(store.load(profile: "a", hostID: "pc1", appID: 7) == game)
        #expect(store.load(profile: "a", hostID: "pc1", appID: 8).isEmpty)
        #expect(store.load(profile: "a", hostID: "pc2", appID: 7).isEmpty)
        #expect(store.load(profile: "b", hostID: "pc1", appID: 7).isEmpty)
        #expect(store.customApps(profile: "a", hostID: "pc1") == [7])
        // Resetting the last override leaves no entry
        store.save(GameSettingsOverride(), profile: "a", hostID: "pc1", appID: 7)
        #expect(store.customApps(profile: "a", hostID: "pc1").isEmpty)
    }

    @Test func aNewProfileCopiesTheOverridesAndLaterEditsAreIndependent() {
        let store = store()
        var game = GameSettingsOverride()
        game.fps = 120
        store.save(game, profile: "a", hostID: "pc1", appID: 7)
        store.copy(from: "a", to: "b")
        #expect(store.load(profile: "b", hostID: "pc1", appID: 7) == game)
        game.fps = 30
        store.save(game, profile: "b", hostID: "pc1", appID: 7)
        #expect(store.load(profile: "a", hostID: "pc1", appID: 7).fps == 120)
    }

    @Test func removingAProfileOrAPCForgetsTheirOverrides() {
        let store = store()
        var game = GameSettingsOverride()
        game.fps = 120
        for (profile, host, app) in [("a", "pc1", 1), ("a", "pc2", 1), ("b", "pc1", 1), ("b", "pc2", 2)] {
            store.save(game, profile: profile, hostID: host, appID: app)
        }
        store.remove(hostID: "pc1")
        #expect(store.customApps(profile: "a", hostID: "pc1").isEmpty && store.customApps(profile: "b", hostID: "pc1").isEmpty)
        #expect(store.customApps(profile: "a", hostID: "pc2") == [1])
        store.remove(profile: "a")
        #expect(store.customApps(profile: "a", hostID: "pc2").isEmpty)
        #expect(store.customApps(profile: "b", hostID: "pc2") == [2])
    }

    @Test func aValueTheAppCannotReadFollowsTheProfileAndNumbersAreClamped() throws {
        let json = Data(#"{"codec":"removed-codec","fps":99999,"bitrateKbps":5,"resolution":{"fixed":{"_0":{"width":0,"height":0}}},"playAudioOnHost":true}"#.utf8)
        let game = try JSONDecoder().decode(GameSettingsOverride.self, from: json)
        #expect(game.codec == nil && game.resolution == nil)
        #expect(game.fps == 1000 && game.bitrateKbps == StreamSettings.bitrateRange.lowerBound && game.playAudioOnHost == true)
        let round = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        #expect(round == game)
    }

    @Test func hdrIsAnOverrideOfItsOwn() throws {
        var game = GameSettingsOverride()
        var after = StreamSettings()
        after.hdr = true
        game.record(from: StreamSettings(), to: after)
        #expect(game.hdr == true && game.keys == [.hdr])
        #expect(game.merged(onto: StreamSettings()).hdr)
        let decoded = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        #expect(decoded.hdr == true)
        game.reset(.hdr)
        #expect(game.isEmpty)
        game.restoreMissing(from: decoded)
        #expect(game.hdr == true)
    }

    @Test func theAppOverridesEveryStoredSettingOfTheFourTabsButTheAppWideOnes() {
        // GameSettingsStore.KEYS of DELOS for Android less the keys DELOS for Apple has no setting for (GameSettingsTest's key set)
        let keys = GameSettingsOverride.Key.allCases.map(\.rawValue)
        #expect(keys == (GameSettingsOverride.Key.stream + GameSettingsOverride.Key.display + GameSettingsOverride.Key.audio
            + GameSettingsOverride.Key.controls).map(\.rawValue))
        #expect(Set(keys).count == keys.count)
        #expect(GameSettingsOverride.Key.stream.first?.rawValue == SettingKey.aspectRatio.rawValue
            && GameSettingsOverride.Key.audio.map(\.rawValue) == ["list_audio_config", "checkbox_sound_on_device", "checkbox_host_audio"])
        for key in ["list_audio_config", "checkbox_flip_face_buttons", "seekbar_geranos_opacity", "controller_rumble_intensity", "ui_stats_position",
                    "mouse_mode_list", "checkbox_enable_perf_overlay", "checkbox_enable_perf_overlay_lite", "list_rumble_feel"] {
            #expect(GameSettingsOverride.Key(rawValue: key) != nil, "\(key)")
        }
        // App-wide: sounds, haptics, how the stream menu opens, actions and links, the Appearance tab, and the device's
        // external display (GameSettingsTest.kt:463-468)
        for key in ["ui_sounds", "ui_haptics", "ui_stream_menu_buttons", "ui_stream_menu_swipe", "link_test",
                    "link_use_recommended", "import_special_button_file", "option_help_custom_keys", 
                    "checkbox_disable_warnings", "checkbox_enable_fullexdisplay"] {
            #expect(GameSettingsOverride.Key(rawValue: key) == nil, "\(key)")
        }
        // Every catalog setting of the four tabs is a key (the typed rows have keys of their own)
        #expect(GameSettingsOverride.Key.allCases.filter { $0.setting != nil }.count == GameSettingsOverride.Key.allCases.count - 13)
    }

    @Test func catalogOverridesLayOverTheProfileAndOnlyTheirKeys() throws {
        var profile = StreamSettings()
        profile.set(.vrr, .text("off"))
        profile.set(.disableWarnings, .bool(false))
        var after = profile
        after.set(.vrr, .text("on"))
        after.set(.disableWarnings, .bool(true))
        var game = GameSettingsOverride()
        game.record(from: profile, to: after)
        // Disable warnings (Appearance) is not a per-app setting
        let vrr = try #require(GameSettingsOverride.Key(.vrr))
        #expect(game.keys == [vrr])
        let merged = game.merged(onto: profile)
        #expect(merged.text(.vrr) == "on" && !merged.bool(.disableWarnings))
        let decoded = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        #expect(decoded == game)
        game.reset(vrr)
        #expect(game.isEmpty)
    }

    @Test func anAudioAndControlsOverrideIsReadByTheLaunchWhileAnotherAppKeepsTheProfiles() {
        let store = store()
        var profile = StreamSettings()
        profile.set(.statsPosition, .text(StatsPosition.topLeft.rawValue))
        var after = profile
        after.set(.audioConfiguration, .text("71"))
        after.set(.flipFaceButtons, .bool(true))
        after.set(.geranosOpacity, .int(40))
        after.set(.controllerRumbleIntensity, .int(55))
        after.set(.statsPosition, .text(StatsPosition.bottomRight.rawValue))
        var game = GameSettingsOverride()
        game.record(from: profile, to: after)
        store.save(game, profile: "p", hostID: "pc", appID: 7)
        // What a launch reads (ShellActions.streamSettings): the profile's settings with the app's laid over them
        let launch = store.load(profile: "p", hostID: "pc", appID: 7).merged(onto: profile)
        #expect(launch.text(.audioConfiguration) == "71" && launch.bool(.flipFaceButtons) && launch.int(.geranosOpacity) == 40)
        #expect(launch.rumble.controllerIntensity == 55 && launch.statsPosition == .bottomRight)
        let other = store.load(profile: "p", hostID: "pc", appID: 8).merged(onto: profile)
        #expect(other == profile)
    }

    @Test func rumbleFeelIsOneCustomSettingStoredAsItsPreset() throws {
        var after = StreamSettings()
        after.rumble.applyPreset(.pulsing)
        var game = GameSettingsOverride()
        game.record(from: StreamSettings(), to: after)
        #expect(game.keys == [.rumbleFeel] && game.values["list_rumble_feel"] == .text(RumblePreset.pulsing.rawValue))
        // A profile with an advanced (Custom) edit gets the app's preset
        var custom = StreamSettings()
        custom.rumble.saveCustom(RumbleProfile(), translator: true)
        #expect(game.merged(onto: custom).rumble.activePreset == .pulsing)
        let decoded = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        #expect(decoded == game)
        game.reset(.rumbleFeel)
        #expect(game.isEmpty)
    }

    @Test func theStatisticsOverlayIsTwoSettingsLikeAndroidsSwitches() {
        var full = StreamSettings()
        full.statisticsOverlay = .full
        var compact = full
        compact.statisticsOverlay = .compact
        var game = GameSettingsOverride()
        game.record(from: StreamSettings(), to: full)
        #expect(game.keys == [.perfOverlay])
        game.record(from: full, to: compact)
        #expect(game.keys == [.perfOverlay, .perfOverlayLite])
        #expect(game.merged(onto: StreamSettings()).statisticsOverlay == .compact)
        // Turning the overlay off leaves the compact choice alone
        var off = GameSettingsOverride()
        off.record(from: compact, to: StreamSettings())
        #expect(off.keys == [.perfOverlay] && off.merged(onto: compact).statisticsOverlay == .off)
        #expect(MenuSaveRule.values(.off) == ["checkbox_enable_perf_overlay": .bool(false)])
        #expect(MenuSaveRule.values(.compact) == ["checkbox_enable_perf_overlay": .bool(true), "checkbox_enable_perf_overlay_lite": .bool(true)])
    }

    @Test func theStreamMenuSavesEveryChangeToTheRunningApp() {
        // MenuSaveRule (variant A): every per-app key goes to the running app; the profile stays as it was
        let suite = "delos.tests.\(UUID().uuidString)"
        let games = GameSettingsStore(suiteName: suite), streams = StreamSettingsStore(suiteName: suite)
        MenuSaveRule.save([
            SettingKey.touchMode.rawValue: .text("1"), SettingKey.geranosOpacity.rawValue: .int(70), SettingKey.upscaler.rawValue: .bool(true),
            SettingKey.upscalerSharpness.rawValue: .int(80),
        ].merging(MenuSaveRule.values(.full)) { a, _ in a }, profile: "p", hostID: "pc", appID: 7, streams: streams, games: games)
        let kept = games.load(profile: "p", hostID: "pc", appID: 7)
        #expect(kept.values[SettingKey.geranosOpacity.rawValue] == .int(70) && kept.values[SettingKey.upscaler.rawValue] == .bool(true))
        #expect(kept.values[SettingKey.touchMode.rawValue] == .text("1") && kept.values[SettingKey.upscalerSharpness.rawValue] == .int(80))
        #expect(kept.values["checkbox_enable_perf_overlay"] == .bool(true))
        let profile = streams.load(profile: "p")
        #expect(profile.text(.touchMode) == SettingKey.touchMode.defaultValue.text && profile.int(.geranosOpacity) == SettingKey.geranosOpacity.defaultValue.int)
        #expect(!profile.bool(.upscaler) && profile.statisticsOverlay == .off)
        // Another app stays untouched; a stream without its app writes the profile
        MenuSaveRule.save([SettingKey.gyroSmoothing.rawValue: .int(20)], profile: "p", hostID: nil, appID: nil, streams: streams, games: games)
        #expect(streams.load(profile: "p").int(.gyroSmoothing) == 20)
        #expect(games.load(profile: "p", hostID: "pc", appID: 8).isEmpty)
    }

    @Test func aCompactOverlayChosenInTheStreamMenuSurvivesWithTheOverlayOffInTheProfile() {
        // The app shows the overlay, the profile does not: Compact in the menu is the app's next overlay too
        let suite = "delos.tests.\(UUID().uuidString)"
        let games = GameSettingsStore(suiteName: suite), streams = StreamSettingsStore(suiteName: suite)
        var own = GameSettingsOverride()
        own.set(.perfOverlay, .bool(true))
        games.save(own, profile: "p", hostID: "pc", appID: 7)
        MenuSaveRule.save(MenuSaveRule.values(.compact), profile: "p", hostID: "pc", appID: 7, streams: streams, games: games)
        let profile = streams.load(profile: "p")
        #expect(profile.statisticsOverlay == .off)
        #expect(games.load(profile: "p", hostID: "pc", appID: 7).merged(onto: profile).statisticsOverlay == .compact)
    }

    @Test func resettingTheBitrateForgetsEveryCodecsBitrate() {
        var game = GameSettingsOverride()
        game.bitrateKbps = 90_000
        game.codecBitrates = ["auto": 90_000, "pyrowave": 225_000]
        // The codec bitrates alone are no custom setting
        var slotsOnly = GameSettingsOverride()
        slotsOnly.codecBitrates = ["auto": 1000]
        #expect(slotsOnly.count == 0 && !slotsOnly.isEmpty)
        let backup = game
        game.reset(.bitrate)
        #expect(game.isEmpty)
        game.restoreMissing(from: backup)
        #expect(game == backup)
    }
}

/// Settings that are gone ("Back as Guide and Task View" and the full keyboard's manual size; owner, 2026-12-30) in what an older version stored or
/// backed up.
@Suite struct RemovedSettingTests {
    @Test func aRemovedSettingIsDroppedAndTheOthersStay() throws {
        let values = #"{"checkbox_back_game_bar": {"bool": {"_0": true}}, "seekbar_deadzone": {"int": {"_0": 9}}}"#
        let settings = try JSONDecoder().decode(StreamSettings.self, from: Data(#"{"fps": 90, "values": \#(values)}"#.utf8))
        #expect(settings.fps == 90 && settings.int(.deadzone) == 9)
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("back_game_bar"))
    }

    @Test func theKeyboardsOldSizeIsNoSettingOfAProfileOrAGame() throws {
        let values = #"{"onscreen_keyboard_autofit": {"bool": {"_0": true}}, "seekbar_onscreen_keyboard_height": {"int": {"_0": 300}}, "seekbar_onscreen_keyboard_width": {"int": {"_0": 600}}, "list_onscreen_keyboard_align_mode": {"text": {"_0": "right"}}}"#
        let stored = Data(#"{"values": \#(values)}"#.utf8)
        #expect(try JSONDecoder().decode(StreamSettings.self, from: stored) == StreamSettings())
        let game = try JSONDecoder().decode(GameSettingsOverride.self, from: stored)
        #expect(game.isEmpty && game.count == 0 && game.keys.isEmpty)
    }
}
