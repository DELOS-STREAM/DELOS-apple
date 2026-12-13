import Testing
@testable import DelosMedia

/// The upscaler's sizes, overload detector and GPU work in flight, and its modes and settings.
@Suite struct UpscalerLoadTests {
    // MARK: Sizes

    @Test func native1080pSupersamplesTo1440pAtLevelOneAnd4KAtLevelTwo() {
        let one = UpscalerDimensions.plan(source: (1920, 1080), presentation: (1920, 1080), maxTextureSize: 8192, supersamplingLevel: 1)
        #expect(one.isSupersampling && one.internalWidth == 2560 && one.internalHeight == 1440)
        let two = UpscalerDimensions.plan(source: (1920, 1080), presentation: (1920, 1080), maxTextureSize: 8192, supersamplingLevel: 2)
        #expect(two.isSupersampling && two.internalWidth == 3840 && two.internalHeight == 2160)
    }

    @Test func aOnePixelAspectFitDifferenceStillSupersamples() {
        let plan = UpscalerDimensions.plan(source: (1920, 1080), presentation: (1920, 1079), maxTextureSize: 8192, supersamplingLevel: 2)
        #expect(plan.isSupersampling && plan.internalWidth == 3840 && plan.internalHeight == 2156)
    }

    @Test func aSmallerStreamIsUpscaledToTheView() {
        let plan = UpscalerDimensions.plan(source: (1280, 720), presentation: (1920, 1080), maxTextureSize: 8192, supersamplingLevel: 2)
        #expect(!plan.isSupersampling && plan.internalWidth == 1920 && plan.internalHeight == 1080)
    }

    @Test func the4KAndTextureLimitsAndLargerStreamsNeverSupersample() {
        #expect(!UpscalerDimensions.plan(source: (3840, 2160), presentation: (3840, 2160), maxTextureSize: 16384, supersamplingLevel: 2).isSupersampling)
        #expect(!UpscalerDimensions.plan(source: (1920, 1080), presentation: (1920, 1080), maxTextureSize: 2048, supersamplingLevel: 2).isSupersampling)
        let larger = UpscalerDimensions.plan(source: (2560, 1440), presentation: (1920, 1080), maxTextureSize: 8192, supersamplingLevel: 1)
        #expect(!larger.isSupersampling && larger.internalWidth == 1920 && larger.internalHeight == 1080)
    }

    @Test func theNativeToleranceIsInclusive() {
        #expect(UpscalerDimensions.isNativeInput(source: (1920, 1080), presentation: (1922, 1080)))
        #expect(!UpscalerDimensions.isNativeInput(source: (1920, 1080), presentation: (1923, 1080)))
    }

    // MARK: GPU frames in flight (GpuInFlight)

    @Test func twoFramesInFlightHoldTheNextDrawUntilOneFinishesOrIsStuck() {
        var inFlight = GPUInFlight()
        var skips: [Bool] = []
        skips.append(inFlight.shouldSkip(now: 0))
        inFlight.submitted()
        inFlight.submitted()
        skips.append(inFlight.shouldSkip(now: 1))
        skips.append(inFlight.shouldSkip(now: 1.2))
        inFlight.finished()
        skips.append(inFlight.shouldSkip(now: 1.21))
        inFlight.submitted()
        skips.append(inFlight.shouldSkip(now: 2))
        // A frame that never finishes does not freeze the picture
        skips.append(inFlight.shouldSkip(now: 2.26))
        #expect(skips == [false, true, true, false, true, false])
        #expect(inFlight.count == 0)
    }

    @Test func theSettingsClamp() {
        var settings = UpscalerSettings(sharpness: 140, supersamplingLevel: 7)
        #expect(settings.sharpness == 100 && settings.supersamplingLevel == 2)
        settings.sharpness = -3
        settings.supersamplingLevel = 0
        #expect(settings.sharpness == 0 && settings.supersamplingLevel == 1)
        #expect(VideoScaleMode(value: "stretch") == .stretch && VideoScaleMode(value: "?") == .fit)
        #expect(UpscalerStatus.starting.isChanging && !UpscalerStatus.on(.pearl).isChanging)
    }

    @Test func theModesMapTheStoredValues() {
        #expect(UpscalerMode(value: "pearl") == .pearl && UpscalerMode.pearl.rawValue == "pearl")
        // MetalFX Spatial (`standard`), the MetalFX modes before it, and anything unknown read as DELOS Pearl
        for legacy in ["standard", "high", "temporal", "temporal-quality", "neural", "newer", ""] {
            #expect(UpscalerMode(value: legacy) == .pearl)
        }
        #expect(UpscalerMode(value: "sharpen") == .sharpen)
        #expect(UpscalerMode.allCases == [.pearl, .sharpen])
        #expect(UpscalerMode(index: 9) == .sharpen && UpscalerMode.sharpen.index == 1 && UpscalerMode(index: -1) == .pearl)
        #expect(!UpscalerMode.sharpen.scales && UpscalerMode.pearl.scales)
        #expect(UpscalerSettings().mode == .pearl)
    }

    @Test func aNeuralModelThisBuildNoLongerHasRunsTheDefault() {
        for stored in ["", "nacre-2", "gq1", "Nacre 1.2"] { #expect(PearlNet(value: stored) == .default) }
        for net in PearlNet.allCases { #expect(PearlNet(value: net.rawValue) == net && PearlNet(index: net.index) == net) }
        #expect(PearlNet(index: -1) == PearlNet.allCases.first && PearlNet(index: PearlNet.allCases.count) == PearlNet.allCases.last)
        #expect(NacreNet.weightsURL(.default) != nil)
    }

    @Test func theSharpnessSettingIsExtraSharpening() {
        // DELOS Pearl sharpens on its own; the setting adds the presentation's pass. Sharpen only starts from 50 %.
        #expect(UpscalerSettings().sharpness == 0)
        #expect(UpscalerSettings(mode: .pearl, sharpness: 0).effectiveSharpness == 0)
        #expect(UpscalerSettings(mode: .pearl, sharpness: 70).effectiveSharpness == 70)
        #expect(UpscalerSettings(mode: .sharpen, sharpness: 0).effectiveSharpness == 50)
        #expect(UpscalerSettings(mode: .sharpen, sharpness: 75).effectiveSharpness == 87)
        #expect(UpscalerSettings(mode: .sharpen, sharpness: 100).effectiveSharpness == 100)
    }
}
