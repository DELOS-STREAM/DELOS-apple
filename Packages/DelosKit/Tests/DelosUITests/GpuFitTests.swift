import DelosData
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// What a measured GPU greys out in Settings, why, and what a stream then starts with (Android `GpuFitStoreTest`).
@Suite struct GpuFitSettingsTests {
    private let device = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    /// Opening Settings never runs the benchmark into its entrance; a size the player chooses there is measured soon.
    @MainActor @Test func theSettingsRestBeforeTheirSizesAreMeasured() {
        let ask = GpuFitAsk()
        var smaller = settings()
        smaller.resolution = StreamResolution(width: 1280, height: 720)
        let first = form(settings()).gpuSize, chosen = form(smaller).gpuSize
        #expect(first != chosen)
        #expect(ask.rest(first) == GpuFitRunner.prewarmDelay)
        #expect(ask.rest(chosen) == GpuFitRunner.settle)
        // The same screen shown again
        #expect(ask.rest(chosen) == GpuFitRunner.prewarmDelay)
    }

    private let suite = "delos.tests.\(UUID().uuidString)"
    private var store: GpuFitStore { GpuFitStore(suiteName: suite) }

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
        let fits = form.turnOffWhatDoesNotFit(GpuVerdict(pearl: .fits, tideRoom: true, tide: .fits, fps: 60, refreshHz: 120, lines: 1080))
        #expect(!fits)
        // Not measured yet: nothing changes, except Tide without room
        let unmeasured = form.turnOffWhatDoesNotFit(
            GpuVerdict(pearl: .fits, tideRoom: true, tide: .fits, fps: 60, refreshHz: 120, lines: 1080, measured: false))
        #expect(!unmeasured)
        #expect(form.settings.bool(.upscaler))
        let slow = form.turnOffWhatDoesNotFit(GpuVerdict(pearl: .tooSlow, tideRoom: true, tide: .tooSlow, fps: 60, refreshHz: 120, lines: 1440))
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
        measure(sixty, GpuFit.Cost(pearlMs: 16, tideFirstMs: 16, tideStepMs: 2.6, presentMs: 1))
        var options = VideoRenderOptions(streamWidth: 1920, streamHeight: 1080, frameRate: 60)
        options.upscaler = UpscalerSettings(enabled: true, mode: .pearl, supersamplingLevel: 1)
        options.frameGeneration = FrameGenerationSettings(enabled: true, multiplier: 2)
        store.apply(to: &options, display: GpuDisplay(width: 1920, height: 1080, refreshHz: 120), ignoreLimits: false)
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

    @Test func onTheEdgeStaysAllowedAndSaysSoInYellow() {
        let sixty = settings(fps: 60)
        // Pearl 1 + 13 ms of a 16.7 ms frame (0.84); Tide alone 1 × 2 + 12 ms (0.84)
        measure(sixty, GpuFit.Cost(pearlMs: 13, tideFirstMs: 12, tideStepMs: 1, presentMs: 1))
        let verdict = form(sixty).gpuVerdict!
        #expect(verdict.pearl == .edge)
        #expect(verdict.pearlFits)
        let size = L("help_gpu_stream_size", 1080, 60)
        #expect(form(sixty).gpuFit(SettingKey.upscaler.rawValue) == GpuFitNote(state: .edge, text: L("help_note_gpu_pearl_edge", size)))
        #expect(form(sixty).gpuFit(SettingKey.upscalerSupersampling.rawValue)?.state == .edge)
        #expect(StreamSettingsForm.showsGpuFitDot(SettingKey.upscalerSupersampling.rawValue))
        var tideAlone = sixty
        tideAlone.set(.upscaler, .bool(false))
        #expect(form(tideAlone).gpuFit(SettingKey.frameGeneration.rawValue) == GpuFitNote(state: .edge, text: L("help_note_gpu_tide_edge", size)))
    }

    @Test func ignoringTheLimitsLetsARedPearlAndTideRunTideWithoutRoomStillDoesNot() {
        var ignoring = settings()
        ignoring.set(.ignoreGpuFit, .bool(true))
        let fast = StreamDevice(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 240, decodable: [.h264, .hevc])
        store.record(form(ignoring, device: fast).gpuSize!, GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        let verdict = form(ignoring, device: fast).gpuVerdict!
        #expect(verdict.pearl == .tooSlow)
        #expect(verdict.pearlFits)
        #expect(verdict.tideFits)
        // A red Pearl that is off can be turned on
        var off = ignoring
        off.set(.upscaler, .bool(false))
        #expect(form(off, device: fast).catalogRow(SettingKey.upscaler.rawValue)?.enabled == true)
        var options = VideoRenderOptions(streamWidth: 1920, streamHeight: 1080, frameRate: 120)
        options.upscaler = UpscalerSettings(enabled: true, mode: .pearl, supersamplingLevel: 1)
        options.frameGeneration = FrameGenerationSettings(enabled: true, multiplier: 2)
        store.apply(to: &options, display: GpuDisplay(width: 1920, height: 1080, refreshHz: 240), ignoreLimits: true)
        #expect(options.upscaler.enabled)
        #expect(options.frameGeneration.enabled)
        #expect(form(ignoring).gpuVerdict?.tideFits == false)
    }

    @Test func theDeviceBenchmarkReplacesEarlierCostsAndKeepsItsSlowdownWhichLaterSingleSizesAreJudgedWith() {
        let size = form(settings()).gpuSize!
        var small = settings()
        small.resolution = StreamResolution(width: 1280, height: 720)
        let smallSize = form(small).gpuSize!
        measure(small, GpuFit.Cost(pearlMs: 1, tideFirstMs: 1, tideStepMs: 1, presentMs: 1))
        #expect(!store.deviceBenchmarkRan)
        let slowdown = GpuFit.Slowdown(pearl: 2.2, tideFirst: 1.5, tideStep: 1.6, present: 1.5)
        store.recordDeviceBenchmark([size.key: GpuFit.Cost(pearlMs: 4, tideFirstMs: 5, tideStepMs: 1, presentMs: 0.5)], slowdown: slowdown)
        #expect(store.deviceBenchmarkRan)
        #expect(store.slowdown == slowdown)
        #expect(store.cost(smallSize) == nil)
        #expect(store.cost(size)?.pearlMs == 4)
        // Single sizes are kept at full speed; the slow-down applies when they are judged
        measure(small, GpuFit.Cost(pearlMs: 5, tideFirstMs: 5, tideStepMs: 1, presentMs: 1))
        #expect(store.cost(smallSize)?.pearlMs == 5)
    }

    @Test func resultsOutliveAnAppUpdateANewBenchmarkRevisionMeasuresAgainAndOffersTheBenchmarkAgain() {
        measure(settings(), GpuFit.Cost(pearlMs: 7.92, tideFirstMs: 10, tideStepMs: 2.6, presentMs: 1))
        store.markDeviceBenchmarkSeen()
        #expect(GpuFitStore(suiteName: suite).cost(form(settings()).gpuSize!) != nil)
        #expect(GpuFitStore(suiteName: suite).deviceBenchmarkSeen)
        let fresh = GpuFitStore(suiteName: suite, revision: GpuFit.revision + 1)
        #expect(fresh.cost(form(settings()).gpuSize!) == nil)
        #expect(!fresh.deviceBenchmarkSeen)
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

    /// The owner's Mac mini M6 (2026-12-14): a 2560 × 1440 HDR stream at 60 fps on a 144 Hz 4K TV, drawn at the panel's 3840 × 2160.
    /// The stream menu gates DELOS Pearl and DELOS Tide by the HDR cost (the benchmark page's table shows SDR): a disturbed HDR
    /// measurement (Tide's first frame 10.85 ms where every other measurement at this output took 7.4 to 8.1 ms) made Pearl and
    /// Tide together red (17.28 ms of 16.7) while Tide alone stayed green; measured again, together they are on the edge and run.
    @Test func theMacsHDRStreamGatesPearlAndTideTogetherByItsHDRCost() {
        let display = GpuDisplay(width: 3840, height: 2160, refreshHz: 144)
        func stream(pearl: Bool) -> GpuStream {
            GpuStream(width: 2560, height: 1440, fps: 60, hdr: true, pearl: pearl, supersamplingLevel: 1, frameGenerationMultiplier: 2)
        }
        let disturbed = GpuFit.Cost(pearlMs: 5.147, tideFirstMs: 10.851, tideStepMs: 1.041, presentMs: 0.641)
        let both = GpuVerdict.of(stream(pearl: true), display: display, cost: disturbed, baseMs: 0)
        #expect(both.pearl == .fits)
        #expect(both.tide == .tooSlow)
        #expect(!both.tideFits)
        #expect(GpuVerdict.of(stream(pearl: false), display: display, cost: disturbed, baseMs: 0).tide == .fits)
        let measuredAgain = GpuFit.Cost(pearlMs: 4.247, tideFirstMs: 8.085, tideStepMs: 0.975, presentMs: 0.608)
        let again = GpuVerdict.of(stream(pearl: true), display: display, cost: measuredAgain, baseMs: 0)
        #expect(again.tide == .edge)
        #expect(again.pearlFits && again.tideFits)
    }
}
