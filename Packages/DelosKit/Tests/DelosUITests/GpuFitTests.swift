import DelosData
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// What a measured GPU greys out in Settings, why, and what a stream then starts with (Android `GpuFitStoreTest`).
@Suite struct GpuFitSettingsTests {
    private let device = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    private let suite = "delos.tests.\(UUID().uuidString)"
    private var store: GpuFitStore { GpuFitStore(suiteName: suite, version: "1") }

    private func settings(fps: Int = 120, mode: String = "pearl") -> StreamSettings {
        var settings = StreamSettings()
        settings.resolution = StreamResolution(width: 1920, height: 1080)
        settings.fps = fps
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerMode, .text(mode))
        settings.set(.frameGeneration, .text("2"))
        return settings
    }

    private func form(_ settings: StreamSettings, device: StreamDevice? = nil) -> StreamSettingsForm {
        var form = StreamSettingsForm(settings: settings, device: device ?? self.device)
        form.gpuFit = store
        return form
    }

    private func measure(_ settings: StreamSettings, _ cost: GpuFit.Cost) {
        store.record(form(settings).gpuSize!, cost)
    }

    @Test func nothingIsGreyedOutBeforeAMeasurement() {
        let form = form(settings())
        #expect(form.catalogRow(SettingKey.upscaler.rawValue)?.enabled == true)
        #expect(form.gpuNote(SettingKey.upscaler.rawValue) == nil)
    }

    @Test func aSlowGPUGreysPearlOutWithTheStreamsResolution() {
        measure(settings(), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        let slow = form(settings())
        #expect(slow.catalogRow(SettingKey.upscaler.rawValue)?.enabled == false)
        #expect(slow.catalogRow(SettingKey.pearlNet.rawValue)?.enabled == false)
        #expect(slow.catalogRow(SettingKey.upscalerMode.rawValue)?.enabled == true)
        #expect(slow.gpuNote(SettingKey.upscaler.rawValue) == L("help_note_gpu_pearl", "1080p"))
        #expect(slow.catalogRow(SettingKey.upscaler.rawValue)?.help.contains(L("help_note_gpu_pearl", "1080p")) == true)
        let sharpen = form(settings(mode: "sharpen"))
        #expect(sharpen.gpuNote(SettingKey.upscaler.rawValue) == nil)
    }

    @Test func tideWithoutRoomSaysSoWhateverTheGPU() {
        let ninety = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 90, decodable: [.h264, .hevc])
        let form = form(settings(fps: 60), device: ninety)
        #expect(form.gpuNote(SettingKey.frameGeneration.rawValue) == L("help_note_tide_no_room", 60, 90))
    }

    @Test func aStreamStartsWithoutWhatDoesNotFit() {
        let sixty = settings(fps: 60)
        measure(sixty, GpuFit.Cost(pearlMs: 15, tideFirstMs: 14, tideStepMs: 2.6, presentMs: 1))
        var options = VideoRenderOptions(streamWidth: 1920, streamHeight: 1080, frameRate: 60)
        options.upscaler = UpscalerSettings(enabled: true, mode: .pearl, supersamplingLevel: 1)
        options.frameGeneration = FrameGenerationSettings(enabled: true, multiplier: 2)
        store.apply(to: &options, display: GpuDisplay(width: 1920, height: 1080, refreshHz: 120))
        #expect(!options.upscaler.enabled)
        #expect(!options.frameGeneration.enabled)
    }

    @Test func aMeasuredHDRBaseCountsABrokenOneIsIgnored() {
        var hdr = settings(fps: 60)
        hdr.hdr = true
        measure(hdr, GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        #expect(form(hdr).gpuVerdict?.pearlFits == true)
        store.recordBase(tenBit: true, ms: .nan)
        #expect(form(hdr).gpuVerdict?.pearlFits == true)
        store.recordBase(tenBit: true, ms: 9.5)
        #expect(form(hdr).gpuVerdict?.pearlFits == false)
    }

    @Test func aNewAppVersionMeasuresAgain() {
        measure(settings(), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        let fresh = GpuFitStore(suiteName: suite, version: "2")
        #expect(fresh.cost(form(settings()).gpuSize!) == nil)
    }

    @Test func pyroWaveDecidesNothing() {
        var pyro = settings()
        pyro.codec = .pyroWave
        var pyroDevice = device
        pyroDevice.pyroWave = true
        #expect(form(pyro, device: pyroDevice).gpuSize == nil)
        #expect(form(pyro, device: pyroDevice).gpuVerdict == nil)
    }
}
