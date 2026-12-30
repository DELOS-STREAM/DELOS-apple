import DelosInput
import Foundation
import Testing
@testable import DelosData

@Suite struct TouchOptionsSettingsTests {
    @Test func theDefaultsAreAndroidsAndEveryKeyIsRead() {
        #expect(TouchOptions(settings: StreamSettings()) == TouchOptions())
        var settings = StreamSettings()
        settings.set(.touchMode, .text("3"))
        settings.set(.mouseLocalCursor, .bool(true))
        settings.set(.multiTouchGestures, .bool(true))
        settings.set(.absoluteMouseMode, .bool(true))
        settings.set(.touchpadSensitivity, .int(150))
        settings.set(.trackpadSensitivity, .int(-120))
        settings.set(.trackpadSwapAxis, .bool(true))
        settings.set(.enableTouchSensitivity, .bool(true))
        settings.set(.touchSensitivityLevel, .int(250))
        settings.set(.enableGlobalTouchSensitivity, .bool(true))
        settings.set(.enableTouchSensitivityRotationAuto, .bool(false))
        settings.set(.rememberZoomPan, .bool(true))
        let options = TouchOptions(settings: settings)
        #expect(options.mode == .trackpadGaming && options.localCursor && options.multiTouchGestures)
        #expect(options.absoluteMouseMode && options.touchpadSensitivity == 150)
        #expect(options.trackpadSensitivity == -120 && options.trackpadSwapAxis)
        #expect(options.touchSensitivity && options.touchSensitivityLevel == 250)
        #expect(options.touchSensitivityGlobal && !options.touchSensitivityRotationAuto && options.rememberZoomPan)
    }

    @Test func theZoomAndPanAreKeptOnTheDevice() throws {
        let suite = "touch-options-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = ZoomPanStore(suiteName: suite)
        #expect(store.load() == nil)
        store.save(ZoomPanStore.Saved(scale: 2.5, x: -300, y: -40))
        #expect(store.load() == ZoomPanStore.Saved(scale: 2.5, x: -300, y: -40))
    }
}
