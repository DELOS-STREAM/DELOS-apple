import AVFoundation
import DelosCore
import DelosData
import DelosMedia
import DelosInput
import Foundation
import Testing
@testable import DelosUI

private final class FrameGenerationRenderer: VideoRenderer, @unchecked Sendable {
    let name = "Test"
    var supportsFrameGeneration: Bool { true }
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { true }
    func flush() {}
    func presentationCounters() async -> VideoPresentationCounters? { nil }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}

@MainActor
private final class FrameGenerationSteps: StreamSteps {
    let pcName = "PC"
    let appName = "Game"
    let events = AsyncStream<StreamEvent> { $0.finish() }
    var input: (any StreamInputSink)? { nil }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {}
    func stop() async {}
    func quitApp() async -> Bool { true }
}

@MainActor @Suite struct StreamFrameGenerationTests {
    @Test func multiplierIsSelectableWhileOffAndDoesNotEnableGeneration() {
        let tide = StreamFrameGeneration(renderer: FrameGenerationRenderer())
        let controller = StreamController(frameGeneration: tide) { FrameGenerationSteps() }
        let row = controller.frameGenerationRows[1]
        #expect(row.enabled)
        #expect(row.icon == Symbols.highQuality)
        row.set?(2)
        #expect(tide.settings.multiplier == 4)
        #expect(!tide.settings.enabled)
        #expect(tide.pill == L("common_off"))
        tide.set(enabled: true)
        #expect(tide.pill == "4×")
        tide.set(multiplier: 3)
        #expect(tide.pill == "3×")
        tide.set(multiplier: 2)
        #expect(tide.pill == "2×")
    }

    @Test func pcAndConsoleChangesAreKept() async {
        let suite = "StreamFrameGenerationTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let tide = StreamFrameGeneration(renderer: FrameGenerationRenderer())
        let controller = StreamController(frameGeneration: tide) { FrameGenerationSteps() }
        var saved: [[SettingKey: StoredSetting]] = []
        controller.saveMenuSettings = { saved.append($0) }
        controller.start(display: DisplayInfo(pixelWidth: 1920, pixelHeight: 1080, maxFramesPerSecond: 60))
        while controller.phase == .connecting { await Task.yield() }
        tide.set(enabled: true)
        tide.set(multiplier: 3)
        controller.frameGenerationChanged()
        controller.openMenu()
        controller.closeMenu()
        // A PC keeps it where its value comes from (MenuSaveRule), written when the menu closes (StreamMenu.kt:535-539)
        #expect(saved == [[.frameGeneration: .text(tide.settings.storedValue)]])
        controller.menuVariant = .playStation
        controller.playStationSettings = PlayStationSettings(defaults: defaults)
        controller.frameGenerationChanged()
        #expect(controller.playStationSettings.string(SettingKey.frameGeneration.rawValue) == tide.settings.storedValue)
        // Gyro smoothing of a console stream goes to the PlayStation settings too (StreamMenu.kt:375-377)
        controller.setGyroSmoothing(60)
        #expect(controller.playStationSettings.integer(SettingKey.gyroSmoothing.rawValue) == 60)
        controller.openMenu()
        controller.closeMenu()
        #expect(saved.count == 1)
        await controller.leave(quit: false)
    }
}
