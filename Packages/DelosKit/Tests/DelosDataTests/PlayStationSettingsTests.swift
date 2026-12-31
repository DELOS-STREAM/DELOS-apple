import DelosMedia
import Foundation
import Testing
@testable import DelosData

@MainActor
struct PlayStationSettingsTests {
    /// A PS4 starts from the PS5's settings with what a PS4 streams, then keeps its own (Android PsPrefsModelTest, #180).
    @Test func aPs4StartsFromThePs5SettingsWithAPs4PictureThenKeepsItsOwn() {
        let ps5Suite = "ps5-test-\(UUID())", ps4Suite = "ps4-test-\(UUID())"
        defer {
            UserDefaults(suiteName: ps5Suite)!.removePersistentDomain(forName: ps5Suite)
            UserDefaults(suiteName: ps4Suite)!.removePersistentDomain(forName: ps4Suite)
        }
        let ps5 = PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: true, ps5Suite: ps5Suite, ps4Suite: ps4Suite))
        ps5.set("ps_swap_channels", true)
        ps5.hdr = true
        ps5.set("list_resolution", "1920x1080")
        let ps4 = PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: false, ps5Suite: ps5Suite, ps4Suite: ps4Suite))
        #expect(ps4.bool("ps_swap_channels"))
        #expect(ps4.string("list_resolution") == "1280x720")
        #expect(ps4.string("video_format") == "neverh265")
        #expect(!ps4.hdr)
        ps4.set("list_fps", "30")
        ps5.set("ps_swap_channels", false)
        let again = PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: false, ps5Suite: ps5Suite, ps4Suite: ps4Suite))
        #expect(again.string("list_fps") == "30")
        #expect(again.bool("ps_swap_channels"))
    }

    @Test func consoleSnapshotLoadsPictureInputAndOverlayFromItsOwnSuite() {
        let suite = "ps-settings-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.codec = "neverh265"
        settings.hdr = true
        settings.set("checkbox_sgsr", true)
        settings.set("list_sgsr_quality", "sharpen")
        settings.set("seekbar_sgsr_sharpness", 75)
        settings.set("frame_pacing", "smoothness")
        settings.set("seekbar_deadzone", 15)
        settings.set("checkbox_flip_face_buttons", true)
        settings.set("checkbox_enable_rumble", false)
        settings.set(SettingKey.videoScaleMode.rawValue, "fill")
        settings.keepStatisticsOverlay(.compact)
        let snapshot = PlayStationSettings(defaults: defaults).streamSettings
        #expect(snapshot.codec == .h264 && !snapshot.hdr)
        #expect(snapshot.bool(.upscaler))
        #expect(snapshot.text(.upscalerMode) == "sharpen")
        #expect(snapshot.int(.upscalerSharpness) == 75)
        #expect(snapshot.framePacing == .smoothness)
        #expect(snapshot.statisticsOverlay == .compact)
        #expect(snapshot.int(.deadzone) == 15)
        #expect(snapshot.bool(.flipFaceButtons))
        #expect(!snapshot.rumble.enabled)
        #expect(snapshot.text(.videoScaleMode) == "fill")
    }
    /// Two switches on the console's screen: off and on again shows the statistics as they were (1.7.4).
    @Test func theStatisticsComeBackAsCompactAsTheyWere() throws {
        let suite = "ps-settings-test-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults, profileID: nil)
        func show(_ overlay: StatisticsOverlay) {
            var next = settings.streamSettings
            next.statisticsOverlay = overlay
            settings.write(next, over: settings.streamSettings)
        }
        for compact in [true, false] {
            settings.keepStatisticsOverlay(compact ? .compact : .full)
            // The switch turns a hidden overlay on as the full one
            show(.off)
            #expect(settings.streamSettings.statisticsOverlay == .off)
            show(.full)
            #expect(settings.streamSettings.statisticsOverlay == (compact ? .compact : .full))
            settings.keepStatisticsOverlay(.off)
            show(.full)
            #expect(settings.streamSettings.statisticsOverlay == (compact ? .compact : .full), "from the stream menu too")
        }
        show(.compact)
        show(.full)
        #expect(settings.streamSettings.statisticsOverlay == .full, "the second switch")
    }

    @Test func eachUpscalerModeKeepsItsOwnSharpnessOnTheConsole() {
        let suite = "ps-settings-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        settings.set("seekbar_sgsr_sharpness", 30)
        #expect(settings.streamSettings.upscalerSettings.parkedSharpness.isEmpty)
        settings.choose("list_sgsr_quality", "sharpen")
        #expect(settings.integer("seekbar_sgsr_sharpness") == 30)
        settings.set("seekbar_sgsr_sharpness", 80)
        settings.choose("list_sgsr_quality", "pearl")
        #expect(settings.integer("seekbar_sgsr_sharpness") == 30)
        let upscaler = PlayStationSettings(defaults: defaults).streamSettings.upscalerSettings
        #expect(upscaler.mode == .pearl && upscaler.sharpness == 30 && upscaler.parkedSharpness == [.pearl: 30, .sharpen: 80])
    }

    @Test func defaultsAndPersistence() {
        let suite = "ps-settings-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        #expect(settings.resolution == "1920x1080")
        #expect(settings.framesPerSecond == 60)
        #expect(settings.codec == "forceh265")
        #expect(settings.bitrateKbps == 20000)
        #expect(settings.autoBitrate)
        #expect(settings.audioBuffer == "low")
        #expect(settings.gyroHorizontal == 100)
        #expect(settings.gyroVertical == 180)
        settings.unlockBitrate = true
        settings.bitrateKbps = 200000
        #expect(settings.bitrateKbps == 100000)
        settings.unlockBitrate = false
        #expect(settings.bitrateKbps == 50000)
        settings.microphone = true
        settings.gyroAim = "aim"
        let reopened = PlayStationSettings(defaults: defaults)
        #expect(reopened.microphone)
        #expect(reopened.gyroAim == "aim")
    }
    @Test func bitrateZones() {
        #expect(PlayStationSettings.autoCeilingKbps(height: 360) == 4000)
        #expect(PlayStationSettings.autoCeilingKbps(height: 540) == 8000)
        #expect(PlayStationSettings.autoCeilingKbps(height: 720) == 20000)
        #expect(PlayStationSettings.idealBitrateKbps(height: 1080) == 30000)
        #expect(PlayStationSettings.autoCeilingKbps(height: 1080) == 50000)
    }
    /// Phase lock needs the host's frame timing, which a console lacks (owner, 2026-12-05): never offered, a stored one and an
    /// A/B one stream with the console's default.
    @Test func consoleStreamsNeverUsePhaseLock() {
        let suite = "ps-settings-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!PlayStationSettings.framePacingChoices.contains(FramePacing.phaseLock.rawValue))
        #expect(PlayStationSettings.framePacingChoices.contains(FramePacing.fastVSync.rawValue))
        // What was only a request to a PC becomes the mode the stream always ran as
        for (stored, now) in [("warp", "latency"), ("warp2", "latency"), ("cap-fps", "smoothness"), ("nonsense", "latency"), ("balanced", "balanced")] {
            defaults.set(stored, forKey: "frame_pacing")
            #expect(PlayStationSettings(defaults: defaults).string("frame_pacing") == now, "\(stored)")
        }
        defaults.set("phase-lock", forKey: "frame_pacing")
        let settings = PlayStationSettings(defaults: defaults)
        #expect(settings.string("frame_pacing") == "latency")
        #expect(settings.streamSettings.framePacing == .lowestLatency)
        settings.set("frame_pacing", "fast-vsync")
        #expect(PlayStationSettings(defaults: defaults).streamSettings.framePacing == .fastVSync)
        settings.set("frame_pacing", "latency")
        #expect(PlayStationSettings(defaults: defaults).streamSettings.framePacing == .lowestLatency)
        #expect(PlayStationSettings.framePacing(.phaseLock) == .lowestLatency)
        #expect(PlayStationSettings.framePacing(.fastVSync) == .fastVSync)
    }
    @Test func migratesGyroAndKeepsConsoleBufferDefaults() {
        let suite = "ps-settings-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("high", forKey: "ps_gyro_aim_sensitivity")
        let settings = PlayStationSettings(defaults: defaults)
        #expect(settings.gyroHorizontal == 200)
        #expect(settings.gyroVertical == 300)
        #expect(defaults.object(forKey: "ps_gyro_aim_sensitivity") == nil)
        #expect(settings.audioBufferFrames.initial == 2)
        #expect(settings.audioBufferFrames.maximum == 6)
        settings.audioBuffer = "high"
        #expect(settings.audioBufferFrames.initial == 6)
        #expect(settings.audioBufferFrames.maximum == 12)
    }
}
