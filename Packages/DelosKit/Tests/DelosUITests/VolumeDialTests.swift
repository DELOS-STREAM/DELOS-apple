import Testing
@testable import DelosUI

/// The hardware volume keys' dial (DELOS for Android `VolumeDial.kt`, STREAM_MENU §1.7).
@MainActor @Suite struct VolumeDialTests {
    @Test func theOutputsIconFollowsTheRoute() {
        #expect(VolumeRoute.of(port: "Speaker") == .speaker)
        #expect(VolumeRoute.of(port: "Receiver") == .speaker)
        #expect(VolumeRoute.of(port: nil) == .speaker)
        #expect(VolumeRoute.of(port: "BluetoothA2DPOutput") == .bluetooth)
        #expect(VolumeRoute.of(port: "BluetoothLE") == .bluetooth)
        #expect(VolumeRoute.of(port: "Headphones") == .wired)
        #expect(VolumeRoute.of(port: "USBAudio") == .wired)
    }

    @Test func theDialShowsThePercentageOfTheSystemVolume() {
        #expect(VolumeDialModel.percent(0) == 0)
        #expect(VolumeDialModel.percent(0.0625) == 6)
        #expect(VolumeDialModel.percent(0.5) == 50)
        #expect(VolumeDialModel.percent(1.2) == 100)
    }

    @Test func aChangeShowsTheDialFromTheLevelBeforeAndHidesItAfterAPause() async throws {
        let model = VolumeDialModel(hold: .milliseconds(50))
        #expect(!model.visible)
        model.changed(to: 0.5, route: .bluetooth)
        #expect(model.visible)
        #expect(model.level == 0.5)
        #expect(model.route == .bluetooth)
        // A second key while it shows keeps the ring's start and the dial
        model.changed(to: 0.5625, route: .bluetooth)
        #expect(model.initialLevel == 0)
        // Gone after the hold (the main actor may be busy with other tests: wait up to 5 s)
        for _ in 0..<100 where model.visible { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.visible)
    }

    @Test func onlyIPhoneAndIPadShowTheDial() {
        #if os(iOS)
        #expect(VolumeDialModel.isSupported)
        #else
        #expect(!VolumeDialModel.isSupported)
        #endif
    }
}
