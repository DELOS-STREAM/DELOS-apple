import Foundation
import Testing
@testable import DelosData

@MainActor
struct PlayStationSettingsTests {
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
        #expect(settings.videoQueueFrames == 2)
        settings.audioBuffer = "high"
        #expect(settings.audioBufferFrames.initial == 6)
        #expect(settings.audioBufferFrames.maximum == 12)
        settings.set("ps_video_queue", "many")
        #expect(settings.videoQueueFrames == 8)
    }
}
