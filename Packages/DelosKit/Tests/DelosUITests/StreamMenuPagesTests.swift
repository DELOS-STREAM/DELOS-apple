import DelosCore
import DelosData
import DelosInput
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

@MainActor
private final class PagesSteps: StreamSteps {
    let pcName = "PC"
    let appName = "Game"
    let events = AsyncStream<StreamEvent> { $0.finish() }
    var input: (any StreamInputSink)? { nil }
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {}
    func stop() async {}
    func quitApp() async -> Bool { true }
}

@MainActor
@Suite struct StreamMenuPagesTests {
    @Test func moreCategoriesOpenOrderedSubpagesAndHideEmptyCategories() {
        let pcGroups: [(StreamMoreSection, [String])] = [
            (.display, ["more-zoom", "brightness-screen"]),
            (.visuals, ["more-ambient", "more-ambient-style", "more-ambient-opacity", "more-ambient-blur", "more-ambient-remove-letterbox"]),
            (.controller, ["more-rumble", "controller_rumble_intensity", "more-gyro-smoothing"]),
            (.input, ["more-mouse-mode", "more-touch-sensitivity", "more-onscreen-controls", "more-osc-opacity", "more-system-keyboard", "more-keys"]),
            (.pc, ["more-send-clipboard", "more-get-clipboard", "more-commands", "more-task-manager"])
        ]
        let psGroups: [(StreamMoreSection, [String])] = [
            (.console, ["ps-create", "ps-microphone"]),
            (.display, ["list_video_scale_mode", "more-zoom"]),
            (.visuals, ["more-ambient", "more-ambient-style", "more-ambient-opacity", "more-ambient-blur", "more-ambient-remove-letterbox"]),
            (.controller, ["more-rumble", "controller_rumble_intensity", "ps-gyro", "ps-gyro-h", "ps-gyro-v", "more-gyro-smoothing"]),
            (.input, ["more-touch-sensitivity", "more-onscreen-controls", "more-osc-opacity"])
        ]
        for (ps, groups) in [(false, pcGroups), (true, psGroups)] {
            let rows = groups.flatMap(\.1).reversed().map {
                StreamMenuRow(id: $0, icon: "", label: "", value: .action, help: "", activate: {})
            }
            #expect(StreamMoreSection.categories(rows, playStation: ps) == groups.map(\.0))
            for (category, ids) in groups {
                #expect(category.rows(in: rows, playStation: ps).map(\.id) == ids)
                let visible = rows.filter { !ids.contains($0.id) }
                #expect(!StreamMoreSection.categories(visible, playStation: ps).contains(category))
                #expect(category.rows(in: Array(rows.dropFirst()), playStation: ps).map(\.id)
                        == ids.filter { $0 != rows.first?.id })
                #expect(StreamMenuNavigation.afterBack(.category(category))
                        == PageExit(page: .more, focusTile: nil, focusRow: category.rowID))
            }
        }
        #expect(StreamMoreSection.categories([], playStation: false).isEmpty)
        #expect(StreamMoreSection.categories([], playStation: true).isEmpty)
    }

    @Test func theMenuWritesItsChangesOnceTheySettleOrWhenFlushed() {
        var now = 0.0
        var written: [[SettingKey: StoredSetting]] = []
        let save = MenuAutoSave(clock: { now }, values: { setting in
            setting == .gyroSmoothing ? [.gyroSmoothing: .int(30)] : [.upscalerSharpness: .int(40)]
        }, write: { written.append($0) })
        #expect(save.nextDelay() == nil)
        save.changed(.gyroSmoothing)
        now = 0.3
        save.changed(.gyroSmoothing)
        save.tick()
        #expect(written.isEmpty)
        now = 0.8
        save.tick()
        #expect(written == [[.gyroSmoothing: .int(30)]])
        save.changed(.upscaler)
        save.flush()
        #expect(written.last == [.upscalerSharpness: .int(40)])
        #expect(save.nextDelay() == nil)
    }

    @Test func aTapFocusesAChoiceFirstThenOpensItsListAndADisabledRowRefuses() {
        let choice = StreamMenuRow(
            id: "mode", icon: "", label: "Mode", value: .choice(label: "A", options: ["A", "B"], selected: 0), help: "", activate: {},
            set: { _ in })
        #expect(choice.tap(wasFocused: false) == .focus)
        #expect(choice.tap(wasFocused: true) == .popup)
        let off = StreamMenuRow(id: "x", icon: "", label: "", value: .action, enabled: false, help: "", activate: {})
        #expect(off.tap(wasFocused: true) == .refuse)
        let action = StreamMenuRow(id: "y", icon: "", label: "", value: .text(""), help: "", activate: {})
        #expect(action.tap(wasFocused: false) == .activate)
    }

    @Test func aSliderReadsItsMinTextAndItsDivisor() {
        let gyro = StreamMenuRow(
            id: "g", icon: "", label: "", value: .slider(value: 0, range: 0...100, step: 5, unit: " %", minText: "0 % (off)"), help: "",
            activate: {}, set: { _ in })
        #expect(gyro.sliderSpec?.label(0) == "0 % (off)")
        let bitrate = StreamMenuRow(
            id: "b", icon: "", label: "", value: .slider(value: 20_000, range: 1000...1_000_000, step: 1000, unit: " Mbps", divisor: 1000),
            help: "", activate: {}, set: { _ in })
        #expect(bitrate.sliderSpec?.label(20_000) == "20 Mbps")
        #expect(bitrate.stepped(1, steps: 5) == 25_000)
    }

    @Test func theLiveModeSwitchKeepsEachModesSharpnessAndPearlsRowsOnlyInPearl() {
        var settings = StreamSettings()
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerSharpness, .int(30))
        var options = VideoRenderOptions()
        options.upscaler = settings.upscalerSettings
        let upscaler = RendererUpscaler(renderer: RendererChoice.layer.makeRenderer(pacing: .phaseLock, fps: 60, options: options))
        let controller = StreamController(upscaler: upscaler) { PagesSteps() }
        func rows() -> [String] {
            guard case .rows(let rows) = controller.menuContent(.upscaler) else { return [] }
            return rows.map(\.id)
        }
        #expect(rows().contains(MenuRowID.neuralModel.rawValue))
        controller.setUpscalerMode(.sharpen)
        #expect(upscaler.sharpness == 30)
        #expect(!rows().contains(MenuRowID.neuralModel.rawValue) && rows().contains(MenuRowID.sharpness.rawValue))
        upscaler.setSharpness(80)
        controller.setUpscalerMode(.pearl)
        #expect(upscaler.sharpness == 30)
        // Kept with the other mode's parked value, as Settings stores it
        #expect(UpscalerSave.values(upscaler)[.upscalerSharpness] == .int(30))
        #expect(UpscalerSave.values(upscaler)[.sharpenSharpness] == .int(80) && UpscalerSave.values(upscaler)[.pearlSharpness] == nil)
    }

    @Test func anOutsideTapDoesNothingWhileTheMenuCloses() {
        #expect(StreamMenuNavigation.afterOutsideTap(.main, closing: true) == .none)
        #expect(StreamMenuNavigation.afterOutsideTap(.main) == .closeMenu)
        #expect(StreamMenuNavigation.afterBack(.rumble) == PageExit(page: .category(.controller), focusTile: nil, focusRow: .rumble))
        #expect(StreamMenuNavigation.afterBack(.upscaler) == PageExit(page: .main, focusTile: .upscaler, focusRow: nil))
    }

    @Test func theDisplayLayersUpscalerKeepsTheChoicesAndSaysUnavailable() {
        var settings = StreamSettings()
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerMode, .text("sharpen"))
        var options = VideoRenderOptions()
        options.upscaler = settings.upscalerSettings
        let upscaler = RendererUpscaler(renderer: RendererChoice.layer.makeRenderer(pacing: .phaseLock, fps: 60, options: options))
        #expect(!upscaler.available && upscaler.status == .unavailable && upscaler.mode == .sharpen)
        #expect(upscaler.status.pill == L("stream_menu_upscaler_unavailable"))
        upscaler.setSharpness(30)
        #expect(upscaler.sharpness == 30)
        #expect(UpscalerMode.pearl.next(1) == .sharpen && UpscalerMode.sharpen.next(1) == .pearl)
        #expect(UpscalerMode.pearl.next(-1) == .sharpen)
        #expect(UpscalerSave.values(upscaler)[.upscalerMode] == .text("sharpen"))
        #expect(UpscalerMode.sharpen.label == L("sgsr_quality_sharpen"))
        #expect(UpscalerMode.pearl.label == L("sgsr_quality_pearl"))
    }

    @Test func helpParagraphsFlowIntoOneLine() {
        #expect(StreamMenuText.helpLine("Off\n\nTurns it on.") == "Off \u{00B7} Turns it on.")
        #expect(StreamMenuText.helpLine("One.\nTwo") == "One. Two")
    }

    @Test func onlyTheUpscalerAndVisualsPagesShowTheStreamSharp() {
        #expect(MenuPage.upscaler.showsVideoSharp)
        #expect(MenuPage.category(.visuals).showsVideoSharp)
        let blurred: [MenuPage] = [.main, .more, .keys, .commands, .brightness, .bitrate, .frameGeneration, .mouse, .rumble]
            + StreamMoreSection.allCases.filter { $0 != .visuals }.map { .category($0) }
        #expect(blurred.allSatisfy { !$0.showsVideoSharp })
    }

    /// Switching Pearl's mode to Sharpen only drops "Neural model" while its row still animates out (FocusedListPolicyTest.kt
    /// `aRowAnimatingOutKeepsARequesterAndStaysOutsideTheList`): it stays registered but its neighbours skip it.
    @Test func aRowAnimatingOutStaysRegisteredAndOutsideTheList() {
        func row(_ id: MenuRowID) -> StreamMenuRow {
            StreamMenuRow(id: id.rawValue, icon: "", label: "", value: .action, help: "", activate: {})
        }
        let ids = [MenuRowID.upscalerEnabled, .upscalerMode, .neuralModel, .sharpness].map { StreamMenuState.rowID($0.rawValue) }
        let model = FocusModel(initial: AnyHashable(ids[1]))
        for (index, id) in ids.enumerated() {
            model.register(id, frame: CGRect(x: 0, y: Double(index) * 20, width: 10, height: 10)) {}
        }
        model.setUnreachable(StreamMenuContent.rows([row(.upscalerEnabled), row(.upscalerMode), row(.sharpness)]).leftBehind)
        #expect(model.registeredFrames[AnyHashable(ids[2])] != nil)
        #expect(model.handle(.down))
        #expect(model.focused == AnyHashable(ids[3]))
        #expect(model.handle(.up))
        #expect(model.focused == AnyHashable(ids[1]))
    }
}
