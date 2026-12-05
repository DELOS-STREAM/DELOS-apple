import Testing
@testable import DelosUI

struct PlayStationAudioRouteTests {
    private func port(_ name: String, _ kind: PlayStationAudioRoutePolicy.Port.Kind, channels: Int = 2)
        -> PlayStationAudioRoutePolicy.Port {
        .init(name: name, kind: kind, channels: channels)
    }

    @Test(arguments: [0, 1, 2, 4, 6])
    func usbDualSenseAlwaysEscapesRegardlessOfChannelCount(channels: Int) {
        #expect(PlayStationAudioRoutePolicy.action(outputs: [port("DualSense Wireless Controller", .usb, channels: channels)]) == .speaker)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [port("dualsense", .usb, channels: channels)]) == .speaker)
    }

    @Test func absentControllerBluetoothAndOtherUSBAudioAreUntouched() {
        #expect(PlayStationAudioRoutePolicy.action(outputs: []) == .keep)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [port("DualSense Wireless Controller", .bluetooth)]) == .keep)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [port("USB Headphones", .usb)]) == .keep)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [port("iPad Speaker", .speaker)]) == .keep)
    }

    /// `ps_sound_on_device` off (AndroidAudioRenderer.java:158-166): the stream's sound stays on a plugged-in DualSense.
    @Test func soundOnDeviceOffKeepsTheControllerOutput() {
        let controller = port("DualSense Wireless Controller", .usb, channels: 4)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [controller], soundOnDevice: false) == .keep)
        #expect(PlayStationAudioRoutePolicy.action(outputs: [controller], soundOnDevice: true) == .speaker)
    }

    @Test func pluggingUnpluggingAndControlCenterSelectionsOnlyEscapeTheController() {
        let speaker = port("iPad Speaker", .speaker)
        let controller = port("DualSense Wireless Controller", .usb, channels: 4)
        let airPods = port("AirPods", .bluetooth)
        let headphones = port("Headphones", .other)
        let sequence = [[speaker], [controller], [speaker], [airPods], [headphones], [controller], [speaker]]
        #expect(sequence.map { PlayStationAudioRoutePolicy.action(outputs: $0) } ==
                [.keep, .speaker, .keep, .keep, .keep, .speaker, .keep])
    }
}

/// The console stream's audio session (owner's iPad, 2026-12-05: iOS showed its own volume display in a console stream's
/// play-and-record session, next to DELOS's dial).
struct PlayStationAudioSetupTests {
    private let speaker = PlayStationAudioRoutePolicy.Port(name: "iPad Speaker", kind: .speaker, channels: 2)
    private let airPods = PlayStationAudioRoutePolicy.Port(name: "AirPods", kind: .bluetooth, channels: 2)
    private let controller = PlayStationAudioRoutePolicy.Port(name: "DualSense Wireless Controller", kind: .usb, channels: 4)

    @Test func withoutTheMicrophoneTheStreamPlaysBackAsTheShellDoes() {
        #expect(PlayStationAudioRoutePolicy.setup(microphone: false, outputs: [speaker]) == .playback)
        #expect(PlayStationAudioRoutePolicy.setup(microphone: false, outputs: [airPods]) == .playback)
        #expect(PlayStationAudioRoutePolicy.setup(microphone: false, outputs: []) == .playback)
        // Sound on device off: the sound stays on the plugged-in DualSense, which playback reaches
        #expect(PlayStationAudioRoutePolicy.setup(microphone: false, outputs: [controller], soundOnDevice: false) == .playback)
    }

    @Test func onlyTheMicrophoneAndAPluggedInDualSenseTakePlayAndRecord() {
        #expect(PlayStationAudioRoutePolicy.setup(microphone: false, outputs: [controller]) == .speakerOverride)
        #expect(PlayStationAudioRoutePolicy.setup(microphone: true, outputs: [speaker]) == .voiceChat)
        #expect(PlayStationAudioRoutePolicy.setup(microphone: true, outputs: [controller]) == .voiceChat)
    }
}
