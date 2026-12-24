import DelosCore
import DelosMedia
import Foundation
import Testing
@testable import DelosData

/// The Display tab's rows reach the renderer: scale mode, upscaler, VRR, reduce refresh rate, enforce display mode.
@Suite struct StreamSettingsVideoTests {
    @Test func theDefaultsAreAndroids() {
        let options = StreamSettings().videoRenderOptions(
            displayWidth: 2796, displayHeight: 1290, decodable: [.h264, .hevc], displaySupportsHDR: false)
        #expect(options.scaleMode == .fit)
        #expect(options.upscaler == UpscalerSettings(enabled: false, mode: .pearl, sharpness: 0, supersamplingLevel: 1))
        #expect(options.vrr == .auto && !options.reduceRefreshRate && !options.enforceDisplayMode && !options.hdr)
        #expect(options.frameRate == 60)
    }

    @Test func theStoredValuesAreRead() {
        var settings = StreamSettings(resolution: StreamResolution(width: 1920, height: 1080), fps: 120)
        settings.set(.videoScaleMode, .text("fill"))
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerMode, .text("pearl"))
        settings.set(.upscalerSharpness, .int(80))
        settings.set(.upscalerSupersampling, .text("2"))
        settings.set(.vrr, .text("on"))
        settings.set(.reduceRefreshRate, .bool(true))
        settings.set(.enforceDisplayMode, .bool(true))
        let options = settings.videoRenderOptions(displayWidth: 2796, displayHeight: 1290, decodable: [.h264], displaySupportsHDR: true)
        #expect(options.scaleMode == .fill)
        #expect(options.upscaler == UpscalerSettings(enabled: true, mode: .pearl, sharpness: 80, supersamplingLevel: 2))
        #expect(options.vrr == .on && options.reduceRefreshRate && options.enforceDisplayMode)
        #expect(options.streamWidth == 1920 && options.streamHeight == 1080 && options.frameRate == 120)
    }

    @Test(arguments: [("pearl", UpscalerMode.pearl), ("sharpen", .sharpen)])
    func eachStoredModeIsRead(value: String, mode: UpscalerMode) {
        var settings = StreamSettings()
        settings.set(.upscalerMode, .text(value))
        #expect(settings.upscalerSettings.mode == mode)
        #expect(SettingKey.upscalerMode.migrated(.text(value)) == .text(value))
    }

    @MainActor
    @Test(arguments: ["standard", "temporal", "temporal-quality", "neural", "high", "unknown"])
    func retiredStoredModesBecomeDelosPearl(value: String) throws {
        var stored = StreamSettings()
        stored.values[SettingKey.upscalerMode.rawValue] = .text(value)
        let settings = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(stored))
        #expect(settings.text(.upscalerMode) == "pearl")
        #expect(settings.upscalerSettings.mode == .pearl)

        var game = GameSettingsOverride()
        game.values[SettingKey.upscalerMode.rawValue] = .text(value)
        let decoded = try JSONDecoder().decode(GameSettingsOverride.self, from: JSONEncoder().encode(game))
        var profile = StreamSettings()
        profile.set(.upscalerMode, .text("sharpen"))
        let appSettings = decoded.merged(onto: profile)
        #expect(appSettings.text(.upscalerMode) == "pearl")
        #expect(appSettings.upscalerSettings.mode == .pearl)
        #expect(decoded.keys.contains(GameSettingsOverride.Key(.upscalerMode)!))

        let suite = "retired-upscaler-test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(value, forKey: SettingKey.upscalerMode.rawValue)
        let console = PlayStationSettings(defaults: defaults).streamSettings
        #expect(console.text(.upscalerMode) == "pearl")
        #expect(console.upscalerSettings.mode == .pearl)
    }

    @Test func hdrNeedsAnHDRDisplayAndA10BitFormat() {
        var settings = StreamSettings()
        settings.hdr = true
        let main10: VideoFormats = [.h264, .hevc, .hevcMain10]
        #expect(settings.videoRenderOptions(displayWidth: 1920, displayHeight: 1080, decodable: main10, displaySupportsHDR: true).hdr)
        #expect(!settings.videoRenderOptions(displayWidth: 1920, displayHeight: 1080, decodable: main10, displaySupportsHDR: false).hdr)
        #expect(!settings.videoRenderOptions(displayWidth: 1920, displayHeight: 1080, decodable: [.h264], displaySupportsHDR: true).hdr)
        // A PC that cannot encode HDR: the TV is not switched to it either
        #expect(!settings.videoRenderOptions(
            displayWidth: 1920, displayHeight: 1080, decodable: main10, displaySupportsHDR: true, hostSupportsHDR: false).hdr)
    }
}
