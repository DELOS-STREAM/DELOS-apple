import DelosData
import Testing

/// The screen without its camera cutout (DELOS-android #166, Android `CameraCutoutTest`): what Beside the cutout streams as the
/// native resolution.
@Suite struct CameraCutoutTests {
    @Test func theDynamicIslandTakesBothSidesInLandscape() {
        // iPhone 15 Pro: 59 pt at each side (177 px at 3x) of its 2556 x 1179 panel; each side rounded down to 8
        #expect(CameraCutout.freeSize(width: 2556, height: 1179, left: 177, top: 0, right: 177, bottom: 0)
            == StreamResolution(width: 2200, height: 1176))
    }

    @Test func aCutoutOnOneEdgeInEitherOrientation() {
        // Android's numbers: 2340 x 1080 with a 96 px punch hole at the left, the right or upright at the top
        let free = StreamResolution(width: 2240, height: 1080)
        #expect(CameraCutout.freeSize(width: 2340, height: 1080, left: 96, top: 0, right: 0, bottom: 0) == free)
        #expect(CameraCutout.freeSize(width: 2340, height: 1080, left: 0, top: 0, right: 96, bottom: 0) == free)
        #expect(CameraCutout.freeSize(width: 1080, height: 2340, left: 0, top: 96, right: 0, bottom: 0) == free)
    }

    @Test func noCutoutHasNoSize() {
        #expect(CameraCutout.freeSize(width: 2732, height: 2048, left: 0, top: 0, right: 0, bottom: 0) == nil)
    }

    @Test func theScreenIsThePanelWithoutTheBandOnlyBesideIt() {
        let panel = StreamResolution(width: 2556, height: 1179), free = StreamResolution(width: 2200, height: 1176)
        var settings = StreamSettings()
        #expect(StreamChoices.screen(display: panel, cutout: free, settings: settings) == panel)
        settings.set(.displayCutout, .text(CameraCutout.beside))
        #expect(StreamChoices.screen(display: panel, cutout: free, settings: settings) == free)
        // A screen without a cutout ignores the setting (an iPad, a Mac, a TV)
        #expect(StreamChoices.screen(display: panel, cutout: nil, settings: settings) == panel)
    }

    @Test func theNativeResolutionBesideTheCutoutIsKeptAndTheWholePanelIsNot() {
        let free = StreamResolution(width: 2200, height: 1176)
        var settings = StreamSettings()
        settings.set(.displayCutout, .text(CameraCutout.beside))
        settings.resolution = free
        let kept = StreamChoices.normalized(
            settings, displayWidth: 1179, displayHeight: 2556, maxFramesPerSecond: 120, decodable: .h264, cutout: free)
        #expect(kept.resolution == free)
        settings.resolution = StreamResolution(width: 2556, height: 1179)
        let dropped = StreamChoices.normalized(
            settings, displayWidth: 1179, displayHeight: 2556, maxFramesPerSecond: 120, decodable: .h264, cutout: free)
        #expect(dropped.resolution != StreamResolution(width: 2556, height: 1179))
    }
}
