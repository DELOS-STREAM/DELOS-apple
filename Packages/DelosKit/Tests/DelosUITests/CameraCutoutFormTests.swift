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
        let fixture = ShellFixture()
        func ids(_ device: StreamDevice) -> Set<String> { Set(fixture.playStationRows(on: device).values.joined().map(\.id)) }
        #expect(ids(phone).contains("list_display_cutout") && !ids(iPad).contains("list_display_cutout"))
        // The device's own motion rows go with its motion sensors, as on a PC
        #expect(!ids(iPad).contains("list_device_motion"))
        // The console's own rows are not the catalog's
        #expect(ids(iPad).contains("ps_gyro_aim"))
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

    @Test func theScreensOwnAspectRatioIsListedOnce() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPad)
        let native = L("settings_aspect_native", "4:3")
        #expect(form.aspectRatioOptions.map(\.label) == [native, "16:9", "16:10", "21:9", "32:9", "3:2"])
        // The list's last entry is picked by its place in the shorter list, and a step wraps around to Device native
        form.pick("list_aspect_ratio", option: 5)
        #expect(form.settings.text(.aspectRatio) == "3:2")
        form.step("list_aspect_ratio", by: 1)
        #expect(form.settings.text(.aspectRatio) == AspectRatios.native)
        // A profile that saved 4:3 itself keeps it, shown as the one Device native
        form.settings.set(.aspectRatio, .text("4:3"))
        #expect(form.aspectRatioOptions.filter { $0.label == native }.map(\.value) == ["4:3"])
        #expect(form.aspectRatioOptions.count == 6)
        // A screen of no preset ratio offers them all
        #expect(StreamSettingsForm(settings: StreamSettings(), device: phone).aspectRatioOptions.count == AspectRatios.choices.count)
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

@MainActor struct StreamRoomTests {
    @Test func besideACutoutTheStreamAsksForTheRoomItHas() {
        // The automatic resolution took the whole panel's shape although the picture kept beside the cutout
        let whole = DisplayInfo(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120)
        let beside = whole.beside(StreamResolution(width: 2440, height: 1288))
        #expect(beside.pixelWidth == 2440 && beside.pixelHeight == 1288 && beside.maxFramesPerSecond == 120)
        #expect(whole.beside(nil) == whole)
    }
}
