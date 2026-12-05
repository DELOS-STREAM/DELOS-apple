import DelosMedia
import Foundation
import Testing
@testable import DelosData

@MainActor
struct PlayStationSettingsTests {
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
        #expect(settings.bitrateKbps == 200000)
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
