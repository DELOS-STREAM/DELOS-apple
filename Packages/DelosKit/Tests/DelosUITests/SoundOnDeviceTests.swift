import DelosData
import DelosHost
import Foundation
import Testing
@testable import DelosUI

/// "Sound on this device" for a PC stream (`checkbox_sound_on_device`, preferences.xml:251-256 of DELOS for Android): on by
/// default, per game, a row of Settings → Audio only where the device can move the sound, and a choice of this device's
/// audio route that the launch request to the PC never carries.
@MainActor @Suite struct SoundOnDeviceTests {
    private let iPad = StreamDevice(pixelWidth: 2732, pixelHeight: 2048, maxFramesPerSecond: 120, decodable: [.h264, .hevc],
                                    touchscreen: true, dualSenseAudio: true)
    private let appleTV = StreamDevice(pixelWidth: 3840, pixelHeight: 2160, maxFramesPerSecond: 60, decodable: [.h264, .hevc])

    @Test func itIsOnByDefaultAndFollowsTheStoredChoice() {
        var settings = StreamSettings()
        #expect(LiveStream.soundOnDevice(settings, device: true))
        settings.set(.soundOnDevice, .bool(false))
        #expect(!LiveStream.soundOnDevice(settings, device: true))
    }

    /// Apple TV and the Mac cannot move the sound off a USB DualSense: the stream keeps the system's output there.
    @Test func aDeviceWithoutTheSpeakerOverrideNeverMovesTheSound() {
        #expect(!LiveStream.soundOnDevice(StreamSettings(), device: false))
    }

    /// A game's own value wins over the profile's (GameSettingsStore.AUDIO_KEYS: Stream audio in Android's order).
    @Test func aGameOverridesIt() {
        #expect(GameSettingsOverride.Key.audio.map(\.rawValue) == ["list_audio_config", "checkbox_sound_on_device", "checkbox_host_audio"])
        var game = GameSettingsOverride()
        game.values["checkbox_sound_on_device"] = .bool(false)
        #expect(game.keys == [GameSettingsOverride.Key(rawValue: "checkbox_sound_on_device")!])
        #expect(!LiveStream.soundOnDevice(game.merged(onto: StreamSettings()), device: true))
    }

    /// Settings → Audio → Stream audio in Android's order (SettingsLayout.kt:77-83), the row hidden where the device cannot
    /// move the sound (SettingsCapabilities.kt:130).
    @Test func theRowShowsOnlyWhereTheDeviceCanMoveTheSound() {
        var form = StreamSettingsForm(settings: StreamSettings(), device: iPad)
        #expect(form.rows(.audio).map(\.id) == ["list_audio_config", "checkbox_sound_on_device", "checkbox_host_audio"])
        let row = form.rows(.audio).first { $0.id == "checkbox_sound_on_device" }
        #expect(row?.value == .toggle(true))
        #expect(row?.label == L("title_checkbox_sound_on_device"))
        form.step("checkbox_sound_on_device", by: 1)
        #expect(!form.settings.bool(.soundOnDevice))
        #expect(!StreamSettingsForm(settings: StreamSettings(), device: appleTV).rows(.audio).contains { $0.id == "checkbox_sound_on_device" })
    }

    /// The PC is never told (DelosStreamActivity.java:744-750 sends only `checkbox_host_audio`): the launch request is the
    /// same either way, and "Sound on the PC" still decides `localAudioPlayMode`.
    @Test func theLaunchRequestToThePCIgnoresIt() {
        func request(soundOnDevice: Bool, hostAudio: Bool) -> LaunchRequest {
            var settings = StreamSettings()
            settings.playAudioOnHost = hostAudio
            settings.set(.soundOnDevice, .bool(soundOnDevice))
            var request = StreamPlan(app: HostApp(id: 7, title: "Desktop"), settings: settings, display: StreamResolution(width: 1920, height: 1080),
                                     decodable: [.h264, .hevc], refreshRate: 60, displaySupportsHDR: false).request
            // Each launch has a fresh random input key
            request.remoteInputKey = Data()
            request.remoteInputKeyID = 0
            return request
        }
        #expect(request(soundOnDevice: true, hostAudio: false) == request(soundOnDevice: false, hostAudio: false))
        #expect(request(soundOnDevice: false, hostAudio: true).playAudioOnHost)
        #expect(!request(soundOnDevice: true, hostAudio: false).playAudioOnHost)
    }
}
