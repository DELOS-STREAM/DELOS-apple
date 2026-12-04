import DelosCore
import DelosData
import DelosInput
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// Ambient mode's settings (Settings → Appearance) and the stream menu's More → Visuals (DELOS-android #174).
@MainActor
@Suite struct AmbientModeTests {
    @Test func theDefaultsAndRangesAreTheApprovedOnes() {
        #expect(StreamSettings().ambientSettings == AmbientSettings(enabled: false, style: .blur, opacity: 60, blur: 40))
        #expect(SettingKey.ambientOpacity.range == 5...100)
        #expect(SettingKey.ambientBlur.range == 20...100)
        #expect(SettingKey.ambientStyle.choices == ["blur", "glow"])
        guard case .slider(let opacity, let step, _, _)? = SettingsCatalog.spec("seekbar_ambient_opacity")?.kind,
              case .slider(let blur, _, _, _)? = SettingsCatalog.spec("seekbar_ambient_blur")?.kind
        else { Issue.record("sliders"); return }
        #expect(opacity == 5...100 && blur == 20...100 && step == 5)
    }

    @Test func theValuesAreKeptAndReadBackLeniently() throws {
        var settings = StreamSettings()
        for (key, value) in StreamController.ambientValues(AmbientSettings(enabled: true, style: .glow, opacity: 35, blur: 80)) {
            settings.set(key, value)
        }
        let read = try JSONDecoder().decode(StreamSettings.self, from: JSONEncoder().encode(settings))
        #expect(read.ambientSettings == AmbientSettings(enabled: true, style: .glow, opacity: 35, blur: 80))
        #expect(read.videoRenderOptions(displayWidth: 2048, displayHeight: 1536, decodable: [.h264], displaySupportsHDR: false).ambient
                == read.ambientSettings)
        // Out of range or unknown: the slider's nearest end, the default style
        let json = #"{"values":{"seekbar_ambient_opacity":{"int":{"_0":0}},"seekbar_ambient_blur":{"int":{"_0":500}},"list_ambient_style":{"text":{"_0":"neon"}}}}"#
        let odd = try JSONDecoder().decode(StreamSettings.self, from: Data(json.utf8)).ambientSettings
        #expect(odd.opacity == 5 && odd.blur == 100 && odd.style == .blur)
    }

    @Test func theAppearanceTabHasItsOwnSectionAfterTheBackgrounds() {
        let ids = ["checkbox_ambient_mode", "list_ambient_style", "seekbar_ambient_opacity", "seekbar_ambient_blur"]
        #expect(ids.allSatisfy { SettingsCatalog.spec($0)?.tab == .appearance })
        let places = ids.compactMap(SettingsSections.place)
        #expect(places.count == 4 && Set(places.map(\.title)) == [L("title_ambient_mode")])
        #expect(places.map(\.order) == Array(places[0].order..<(places[0].order + 4)))
        #expect(SettingsSections.place("ui_hero_opacity").map { $0.order + 1 } == places[0].order)
        #expect(ids.dropFirst().allSatisfy { SettingsCatalog.spec($0)?.dependency == "checkbox_ambient_mode" })
    }

    @Test func visualsSitsNextToDisplayAndChangesTheStreamLive() async {
        let controller = StreamController(capabilities: .init(systemKeyboard: true, brightness: true, touchscreen: true)) { AmbientSteps() }
        var saved: [[SettingKey: StoredSetting]] = []
        var applied: [AmbientSettings] = []
        controller.saveMenuSettings = { saved.append($0) }
        controller.ambientChosen = { applied.append($0) }
        controller.start(display: DisplayInfo(pixelWidth: 2048, pixelHeight: 1536, maxFramesPerSecond: 60))
        while controller.phase == .connecting { await Task.yield() }
        guard case .rows(let more) = controller.menuContent(.more) else { Issue.record("More has rows"); return }
        #expect(more.map(\.id).prefix(2) == [MenuRowID.categoryDisplay.rawValue, MenuRowID.categoryVisuals.rawValue])
        func rows() -> [StreamMenuRow] {
            guard case .rows(let rows) = controller.menuContent(.category(.visuals)) else { return [] }
            return rows
        }
        #expect(rows().map(\.id) == [MenuRowID.ambient, .ambientStyle, .ambientOpacity, .ambientBlur].map(\.rawValue))
        // Style, opacity and blur wait for the switch
        #expect(rows().map(\.enabled) == [true, false, false, false])
        controller.openMenu()
        rows()[0].activate()
        rows()[1].step?(1)
        rows()[2].set?(80)
        #expect(rows().map(\.enabled) == [true, true, true, true])
        #expect(applied.last == AmbientSettings(enabled: true, style: .glow, opacity: 80, blur: 40))
        controller.closeMenu()
        // Kept like the other live values once the menu closes (MenuSaveRule puts them in the profile)
        #expect(saved.last == StreamController.ambientValues(AmbientSettings(enabled: true, style: .glow, opacity: 80, blur: 40)))
        await controller.leave(quit: false)
    }

    @Test func aConsoleListsVisualsTooAndKeepsItInItsOwnSettings() async {
        let suite = "AmbientModeTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = StreamController { AmbientSteps() }
        controller.menuVariant = .playStation
        controller.playStationSettings = PlayStationSettings(defaults: defaults)
        guard case .rows(let more) = controller.menuContent(.more) else { Issue.record("More has rows"); return }
        #expect(more.map(\.id).contains(MenuRowID.categoryVisuals.rawValue))
        // The console's own settings start at the same defaults as a profile
        #expect(PlayStationSettings(defaults: defaults).streamSettings.ambientSettings == AmbientSettings())
        controller.setAmbient(AmbientSettings(enabled: true, style: .blur, opacity: 45, blur: 90))
        #expect(PlayStationSettings(defaults: defaults).streamSettings.ambientSettings
                == AmbientSettings(enabled: true, style: .blur, opacity: 45, blur: 90))
    }
}

@MainActor
private final class AmbientSteps: StreamSteps {
    let pcName = "PC"
    let appName = "Game"
    let events = AsyncStream<StreamEvent> { $0.finish() }
    var input: (any StreamInputSink)? { nil }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {}
    func stop() async {}
    func quitApp() async -> Bool { true }
}
