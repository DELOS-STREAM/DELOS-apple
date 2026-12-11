import DelosData
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// The resolution list and the upscaler's sizes as Settings, the stream menu and the statistics panel show them on the
/// 13" iPad Pro (2752 × 2064, 4:3), the 11" iPad Pro (2420 × 1668) and a 16:9 1080p TV (the iPhone's list:
/// `StreamSettingsTests`).
@MainActor
@Suite struct UpscalerSizeTextTests {
    private let iPad13 = StreamDevice(pixelWidth: 2064, pixelHeight: 2752, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    private let iPad11 = StreamDevice(pixelWidth: 1668, pixelHeight: 2420, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    private let tv = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 60, decodable: [.h264, .hevc])

    private func upscaled(_ resolution: StreamResolution? = nil, mode: String = "pearl", level: String = "1") -> StreamSettings {
        var settings = StreamSettings(resolution: resolution)
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerMode, .text(mode))
        settings.set(.upscalerSupersampling, .text(level))
        return settings
    }

    private func help(_ id: String, _ settings: StreamSettings, on device: StreamDevice) -> String {
        StreamSettingsForm(settings: settings, device: device).catalogRow(id)?.help ?? ""
    }

    // MARK: The resolution list

    @Test func theIPadOffersFourByThreeStreams() {
        let labels = StreamSettingsForm(settings: StreamSettings(), device: iPad13).resolutionOptions.map(\.label)
        // Automatic is the display scaled into 1920 × 1080; then Device native's steps by their numbers (4:3's 3840 × 2880 is
        // above the decoder's limit) with the display's own size named Native
        #expect(labels == [L("settings_screen_dot_join", L("videoformat_auto"), "1440 × 1080"), "1280 × 960", "1920 × 1440",
                           "2560 × 1920", L("settings_resolution_native", "2752 × 2064")])
        #expect(StreamSettingsForm(settings: StreamSettings(), device: tv).resolutionOptions.map(\.label).dropFirst()
            == ["1280 × 720", L("settings_resolution_native", "1920 × 1080"), "2560 × 1440", "3840 × 2160"])
    }

    @Test func aNewAspectRatioPicksAFittingResolution() throws {
        var form = StreamSettingsForm(settings: StreamSettings(resolution: StreamResolution(width: 1920, height: 1080)), device: tv)
        let row = try #require(form.catalogRow("list_aspect_ratio"))
        #expect(row.value == .choice(label: L("settings_aspect_native", "16:9"),
                                     options: [L("settings_aspect_native", "16:9"), "16:9", "16:10", "21:9", "32:9", "4:3", "3:2"], selected: 0))
        #expect(row.help == L("settings_aspect_native", "16:9") + "\n" + L("help_list_aspect_ratio_native"))
        // Same width first (Full HD 16:10 is 1920 × 1200), else the nearest height
        form.pick("list_aspect_ratio", option: 2)
        #expect(form.settings.text(.aspectRatio) == "16:10")
        #expect(form.settings.resolution == StreamResolution(width: 1920, height: 1200))
        form.step("list_aspect_ratio", by: 1)
        #expect(form.settings.resolution == StreamResolution(width: 2560, height: 1080))
        #expect(form.resolutionOptions.compactMap(\.value) == [StreamResolution(width: 1720, height: 720),
            StreamResolution(width: 2560, height: 1080), StreamResolution(width: 3440, height: 1440)])
        // Automatic stays Automatic
        var automatic = StreamSettingsForm(settings: StreamSettings(), device: tv)
        automatic.pick("list_aspect_ratio", option: 5)
        #expect(automatic.settings.resolution == nil)
    }

    // MARK: Settings

    @Test func theResolutionHelpSaysWhatTheUpscalerMakesOfTheStream() {
        let note = L("help_note_upscaler_upscales", "1440 × 1080", "2752 × 2064")
        #expect(help("list_resolution", upscaled(), on: iPad13).contains(note))
        #expect(help("checkbox_sgsr", upscaled(), on: iPad13).contains(note))
        #expect(help("list_sgsr_quality", upscaled(), on: iPad13).contains(note))
        // Without the upscaler the resolution help has no note
        #expect(!help("list_resolution", StreamSettings(), on: iPad13).contains(note))
        // A 16:9 stream on the 4:3 panel fills its width
        let wide = upscaled(StreamResolution(width: 1920, height: 1080))
        #expect(help("list_resolution", wide, on: iPad13).contains(L("help_note_upscaler_upscales", "1920 × 1080", "2752 × 1548")))
        // The display's own resolution is not enlarged; supersampling it at 4/3 is over the limit
        let native = upscaled(StreamResolution(width: 2752, height: 2064))
        #expect(help("list_resolution", native, on: iPad13).contains(L("help_note_upscaler_unscaled", "2752 × 2064", "2752 × 2064")))
        // A TV's own 1080p is supersampled
        #expect(help("list_resolution", upscaled(StreamResolution(width: 1920, height: 1080)), on: tv)
            .contains(L("help_note_upscaler_supersamples", "1920 × 1080", "2560 × 1440", "1920 × 1080")))
        // Sharpen only never scales: no note
        #expect(!help("list_resolution", upscaled(mode: "sharpen"), on: iPad13).contains(note))
        // MetalFX Spatial enlarges as DELOS Pearl does; without MetalFX Sharpen only runs and says so instead
        #expect(help("list_resolution", upscaled(mode: "standard"), on: iPad13).contains(note))
        var noMetalFX = iPad13
        noMetalFX.metalFX = MetalFXSupport.none
        #expect(!help("list_resolution", upscaled(mode: "standard"), on: noMetalFX).contains(note))
        #expect(help("list_resolution", upscaled(mode: "pearl"), on: noMetalFX).contains(note))
    }

    @Test func theModeRowOffersPearlMetalFXSpatialAndSharpenOnly() {
        let labels = [L("sgsr_quality_pearl"), "MetalFX Spatial", L("sgsr_quality_sharpen")]
        #expect(L("upscaler_mode_metalfx_spatial") == "MetalFX Spatial")
        for (index, mode) in ["pearl", "standard", "sharpen"].enumerated() {
            let row = StreamSettingsForm(settings: upscaled(mode: mode), device: iPad13).catalogRow("list_sgsr_quality")
            #expect(row?.value == .choice(label: labels[index], options: labels, selected: index))
        }
        // Only MetalFX Spatial needs its scaler; the row says when Sharpen only runs instead
        var noMetalFX = iPad13
        noMetalFX.metalFX = MetalFXSupport.none
        let unavailable = L("help_note_metalfx_unavailable")
        #expect(help("list_sgsr_quality", upscaled(mode: "standard"), on: noMetalFX).contains(unavailable))
        #expect(!help("list_sgsr_quality", upscaled(mode: "pearl"), on: noMetalFX).contains(unavailable))
        #expect(!help("list_sgsr_quality", upscaled(mode: "standard"), on: iPad13).contains(unavailable))
    }

    @Test func theSupersamplingLevelsNameThisDisplaysSizes() {
        let short1 = L("sgsr_supersampling_level_1_short"), short2 = L("sgsr_supersampling_level_2_short")
        // 11" iPad Pro: 1.33× of its own 2420 × 1668 fits, 2× does not
        let native11 = upscaled(StreamResolution(width: 2420, height: 1668))
        let row = StreamSettingsForm(settings: native11, device: iPad11).catalogRow("list_sgsr_supersampling_level")
        let first = L("settings_screen_dot_join", short1, "3226 × 2224")
        #expect(row?.value == .choice(label: first, options: [first, short2], selected: 0))
        #expect(row?.help.contains(L("help_supersampling_renders", "2420 × 1668", "3226 × 2224")) == true)
        #expect(help("list_sgsr_supersampling_level", upscaled(StreamResolution(width: 2420, height: 1668), level: "2"), on: iPad11)
            .contains(L("help_supersampling_too_large", "4840 × 3336", "3840 × 2160")))
        // 13" iPad Pro: neither level fits; a stream below the display's size is not supersampled at all
        let row13 = StreamSettingsForm(settings: upscaled(), device: iPad13).catalogRow("list_sgsr_supersampling_level")
        #expect(row13?.value == .choice(label: short1, options: [short1, short2], selected: 0))
        #expect(row13?.help.contains(L("help_supersampling_too_large", "3668 × 2752", "3840 × 2160")) == true)
        #expect(row13?.help.contains(L("help_note_supersampling_needs_native", "2752 × 2064")) == true)
        // A 1080p TV: both levels, the sizes of the old fixed labels
        let tvRow = StreamSettingsForm(settings: upscaled(), device: tv).catalogRow("list_sgsr_supersampling_level")
        #expect(tvRow?.value == .choice(
            label: L("settings_screen_dot_join", short1, "2560 × 1440"),
            options: [L("settings_screen_dot_join", short1, "2560 × 1440"), L("settings_screen_dot_join", short2, "3840 × 2160")],
            selected: 0))
    }

    @Test func theSupersamplingImpactFollowsWhetherItHappens() {
        // Not at the display's size, or over the limit: the level does nothing, its chips dim
        let form13 = StreamSettingsForm(settings: upscaled(StreamResolution(width: 2752, height: 2064)), device: iPad13)
        #expect(form13.catalogRow("list_sgsr_supersampling_level")?.impact == .quiet)
        let form11 = StreamSettingsForm(settings: upscaled(StreamResolution(width: 2420, height: 1668)), device: iPad11)
        #expect(form11.catalogRow("list_sgsr_supersampling_level")?.impact == SettingImpact(gpu: .low, latency: .low, network: .none))
        // DELOS Pearl's network costs more than MetalFX Spatial's or Sharpen only's pass (SettingsImpact.kt `mode`)
        let pearl = StreamSettingsForm(settings: upscaled(), device: iPad13)
        #expect(pearl.catalogRow("list_sgsr_quality")?.impact == SettingImpact(gpu: .medium, latency: .low, network: .none))
        for mode in ["standard", "sharpen"] {
            let form = StreamSettingsForm(settings: upscaled(mode: mode), device: iPad13)
            #expect(form.catalogRow("list_sgsr_quality")?.impact == SettingImpact(gpu: .low, latency: .low, network: .none))
        }
    }

    // MARK: The stream menu and the statistics

    @Test func theMenuKeepsSupersamplingWhereALevelFits() {
        func upscaler(_ stream: StreamResolution, on device: StreamDevice, level: Int) -> RendererUpscaler {
            var options = VideoRenderOptions()
            options.upscaler = UpscalerSettings(enabled: true, mode: .pearl, supersamplingLevel: level)
            let plan = UpscalerSizePlan(
                stream: stream, displayWidth: device.pixelWidth, displayHeight: device.pixelHeight, scaleMode: .fit,
                support: device.metalFX)
            return RendererUpscaler(renderer: RendererChoice.layer.makeRenderer(pacing: .phaseLock, fps: 60, options: options), sizePlan: plan)
        }
        // A 2× that does not fit on the 11" iPad still offers the 1.33× that does
        #expect(upscaler(StreamResolution(width: 2420, height: 1668), on: iPad11, level: 2).supersamplingMode)
        // The 13" iPad's own resolution fits neither level, a smaller stream is upscaled
        #expect(!upscaler(StreamResolution(width: 2752, height: 2064), on: iPad13, level: 1).supersamplingMode)
        #expect(!upscaler(StreamResolution(width: 1440, height: 1080), on: iPad13, level: 1).supersamplingMode)
        #expect(NoUpscaler().sizePlan == nil)
    }
}
