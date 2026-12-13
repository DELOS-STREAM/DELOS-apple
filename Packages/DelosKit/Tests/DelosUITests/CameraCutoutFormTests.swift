import DelosData
import DelosMedia
import Testing
@testable import DelosUI

/// Settings → Display → Camera cutout (DELOS-android #166): shown only with a cutout; the native resolution follows it.
@Suite struct CameraCutoutFormTests {
    /// iPhone 14 Pro Max: 2796 x 1290 with the Dynamic Island's 59 pt (177 px) at each side in landscape.
    let phone = StreamDevice(
        pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264, .hevc],
        cutoutFree: CameraCutout.freeSize(width: 2796, height: 1290, left: 177, top: 0, right: 177, bottom: 0), touchscreen: true)
    let iPad = StreamDevice(pixelWidth: 2732, pixelHeight: 2048, maxFramesPerSecond: 120, decodable: [.h264, .hevc], touchscreen: true)

    @Test func theRowShowsOnlyWithACutout() {
        #expect(StreamSettingsForm(settings: StreamSettings(), device: phone).rows(.display).contains { $0.id == "list_display_cutout" })
        #expect(!StreamSettingsForm(settings: StreamSettings(), device: iPad).rows(.display).contains { $0.id == "list_display_cutout" })
    }

    @MainActor @Test func playStationSettingsShowTheRowOnlyWithACutoutToo() {
        // The console's Picture tab lists the row; a screen without a cutout has no use for it (PsSettingsScreen.kt caps.hidden)
        #expect(PlayStationSettingsScreen.tabKeys[1].contains("list_display_cutout"))
        #expect(PlayStationSettingsScreen.shows("list_display_cutout", device: phone))
        #expect(!PlayStationSettingsScreen.shows("list_display_cutout", device: iPad))
        // The device's own motion rows go with its motion sensors, as on a PC
        #expect(!PlayStationSettingsScreen.shows("checkbox_force_device_motion", device: iPad))
        // The console's own rows are not the catalog's
        #expect(PlayStationSettingsScreen.shows("ps_gyro_aim", device: iPad))
    }

    @Test func besideTheCutoutNativeIsThePanelWithoutItsBand() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: phone)
        #expect(form.resolutionOptions.contains { $0.value == StreamResolution(width: 2796, height: 1290) })
        form.pick("list_display_cutout", option: 1)
        #expect(form.settings.text(.displayCutout) == CameraCutout.beside)
        let native = form.resolutionOptions.first { $0.value == StreamResolution(width: 2440, height: 1288) }
        #expect(native?.label == L("settings_resolution_native", "2440 × 1288"))
        #expect(!form.resolutionOptions.contains { $0.value == StreamResolution(width: 2796, height: 1290) })
        #expect(form.aspectRatioOptions.first?.label == L("settings_aspect_native", AspectRatios.label(width: 2440, height: 1288)))
    }

    @Test func switchingMovesANativeResolutionAndKeepsOthers() {
        var settings = StreamSettings()
        settings.resolution = StreamResolution(width: 2796, height: 1290)
        var form = StreamSettingsForm(settings: settings, device: phone)
        form.pick("list_display_cutout", option: 1)
        #expect(form.settings.resolution == StreamResolution(width: 2440, height: 1288))
        form.pick("list_display_cutout", option: 0)
        #expect(form.settings.resolution == StreamResolution(width: 2796, height: 1290))
        // A preset ratio's size stays; Automatic stays Automatic
        form.settings.set(.aspectRatio, .text("16:9"))
        form.settings.resolution = StreamResolution(width: 1920, height: 1080)
        form.pick("list_display_cutout", option: 1)
        #expect(form.settings.resolution == StreamResolution(width: 1920, height: 1080))
        form.settings.resolution = nil
        form.pick("list_display_cutout", option: 0)
        #expect(form.settings.resolution == nil)
    }
}
