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

    private func settings(fps: Int = 120, mode: String = "pearl", on: Bool = true) -> StreamSettings {
        var settings = StreamSettings()
        settings.resolution = StreamResolution(width: 1920, height: 1080)
        settings.fps = fps
        settings.set(.upscaler, .bool(on))
        settings.set(.upscalerMode, .text(mode))
        settings.set(.frameGeneration, .text(on ? "2" : "1"))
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
        #expect(form.gpuFit(SettingKey.upscaler.rawValue) == nil)
        #expect(form.gpuVerdict?.measured == false)
    }

    @Test func aRunningBenchmarkSaysItIsTesting() {
        var testing = form(settings(fps: 60))
        testing.gpuTesting = true
        #expect(testing.gpuFit(SettingKey.upscaler.rawValue) == GpuFitNote(state: .testing, text: L("help_note_gpu_testing", L("help_gpu_stream_size", 1080, 60))))
        #expect(testing.gpuFit(SettingKey.frameGeneration.rawValue)?.state == .testing)
    }

    @Test func aGPUThatKeepsUpSaysSoForPearlAndTide() {
        let sixty = settings(fps: 60)
        measure(sixty, GpuFit.Cost(pearlMs: 0.5, tideFirstMs: 1, tideStepMs: 0.5, presentMs: 0.2))
        let fits = form(sixty)
        #expect(fits.gpuFit(SettingKey.upscaler.rawValue) == GpuFitNote(state: .fits, text: L("help_note_gpu_pearl_fits", L("help_gpu_stream_size", 1080, 60))))
        #expect(fits.gpuFit(SettingKey.frameGeneration.rawValue) == GpuFitNote(state: .fits, text: L("help_note_gpu_tide_fits", L("help_gpu_stream_size", 1080, 60))))
        #expect(StreamSettingsForm.showsGpuFitDot(SettingKey.upscaler.rawValue))
        #expect(!StreamSettingsForm.showsGpuFitDot(SettingKey.pearlNet.rawValue))
    }

    @Test func aSlowGPUGreysPearlOutWithTheStreamsResolution() {
        measure(settings(), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        let slow = form(settings(on: false))
        #expect(slow.catalogRow(SettingKey.upscaler.rawValue)?.enabled == false)
        #expect(slow.catalogRow(SettingKey.pearlNet.rawValue)?.enabled == false)
        #expect(slow.catalogRow(SettingKey.upscalerMode.rawValue)?.enabled == true)
        #expect(slow.catalogRow(SettingKey.frameGeneration.rawValue)?.enabled == false)
        let note = GpuFitNote(state: .tooSlow, text: L("help_note_gpu_pearl", L("help_gpu_stream_size", 1080, 120)))
        #expect(slow.gpuFit(SettingKey.upscaler.rawValue) == note)
        #expect(slow.catalogRow(SettingKey.upscaler.rawValue)?.gpuFit == note)
        #expect(slow.catalogRow(SettingKey.upscaler.rawValue)?.help.contains(note.text) == false)
        // On (from before the benchmark, or another device), Pearl and Tide can still be turned off
        let on = form(settings())
        #expect(on.catalogRow(SettingKey.upscaler.rawValue)?.enabled == true)
        #expect(on.catalogRow(SettingKey.frameGeneration.rawValue)?.enabled == true)
        let sharpen = form(settings(mode: "sharpen"))
        #expect(sharpen.gpuFit(SettingKey.upscaler.rawValue) == nil)
    }

    @Test func settingsTurnOffAPearlAndTideThatNoLongerFit() {
        var form = form(settings(fps: 60))
        let fits = form.turnOffWhatDoesNotFit(GpuVerdict(pearlFits: true, tideRoom: true, tideFits: true, fps: 60, refreshHz: 120, lines: 1080))
        #expect(!fits)
        // Not measured yet: nothing changes, except Tide without room
        let unmeasured = form.turnOffWhatDoesNotFit(
            GpuVerdict(pearlFits: true, tideRoom: true, tideFits: true, fps: 60, refreshHz: 120, lines: 1080, measured: false))
        #expect(!unmeasured)
        #expect(form.settings.bool(.upscaler))
        let slow = form.turnOffWhatDoesNotFit(GpuVerdict(pearlFits: false, tideRoom: true, tideFits: false, fps: 60, refreshHz: 120, lines: 1440))
        #expect(slow)
        #expect(!form.settings.bool(.upscaler))
        #expect(!FrameGenerationSettings(value: form.settings.text(.frameGeneration)).enabled)
    }

    @Test func tideWithoutRoomSaysSoWhateverTheGPU() {
        let ninety = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 90, decodable: [.h264, .hevc])
        let form = form(settings(fps: 60), device: ninety)
        #expect(form.gpuFit(SettingKey.frameGeneration.rawValue) == GpuFitNote(state: .tooSlow, text: L("help_note_tide_no_room", 60, 90)))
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

    @Test func pyroWaveGetsTheSameVerdict() {
        measure(settings(on: false), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        var pyro = settings(on: false)
        pyro.codec = .pyroWave
        var pyroDevice = device
        pyroDevice.pyroWave = true
        let form = form(pyro, device: pyroDevice)
        #expect(form.gpuVerdict?.pearlFits == false)
        #expect(form.catalogRow(SettingKey.upscaler.rawValue)?.enabled == false)
    }

    @Test func sharpenOnlyCannotGoBackToAPearlThatDoesNotFit() {
        measure(settings(), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        let on = form(settings(mode: "sharpen"))
        #expect(on.catalogRow(SettingKey.upscalerMode.rawValue)?.enabled == false)
        #expect(on.gpuFit(SettingKey.upscalerMode.rawValue) == GpuFitNote(state: .tooSlow, text: L("help_note_gpu_pearl", L("help_gpu_stream_size", 1080, 120))))
        #expect(on.gpuFit(SettingKey.upscaler.rawValue) == nil)
        let off = form(settings(mode: "sharpen", on: false))
        #expect(off.catalogRow(SettingKey.upscalerMode.rawValue)?.enabled == true)
    }
}
