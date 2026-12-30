import DelosData
import DelosHost
import DelosInput
import Foundation
import Testing
@testable import DelosUI

/// Controls and its subpages: every setting has one place, the search opens it there and B leads back to its entry (`ControlsPagesTest` of DELOS for Android).
@MainActor @Suite struct SettingsPagesTests {
    private static let phone = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [.h264], touchscreen: true, trackpad: true,
                                            deviceMotion: true, haptics: true)

    private func page(_ id: String) -> SettingsPage { ControlsPages.pc.first { $0.id == id }! }
    private func row(_ id: String, _ value: SettingValue = .toggle(true)) -> SettingRow {
        SettingRow(id: id, tab: .controls, section: "", icon: "", label: id, value: value, help: "")
    }
    private func form(_ change: (inout StreamSettings) -> Void = { _ in }) -> StreamSettingsForm {
        var settings = StreamSettings()
        settings.set(.geranos, .bool(true))
        change(&settings)
        return StreamSettingsForm(settings: settings, device: Self.phone)
    }
    private var controls: [SettingRow] {
        form().rows(.controls) + AppearanceForm(appearance: Appearance(), canVibrate: true).rows(.controls)
    }

    @Test func everyControlStandsOnExactlyOnePage() {
        let keys = ControlsPages.pc.flatMap(\.keys)
        #expect(keys.count == Set(keys).count)
        let own = controls.map(\.id)
        #expect(own.count > 40 && Set(own).subtracting(keys).isEmpty, "\(Set(own).subtracting(keys))")
        #expect(Set(keys).subtracting(own).isEmpty, "and nothing Apple does not have: \(Set(keys).subtracting(own))")
        #expect(ControlsPages.console.flatMap(\.keys) == PlayStationSettingsScreen.tabKeys[3])
        // What an app can set follows the pages
        #expect(GameSettingsOverride.Key.controls.map(\.rawValue) == keys.filter { GameSettingsOverride.Key(rawValue: $0) != nil })
    }

    @Test func aSearchResultOpensItsPageAndItsAdvancedRows() {
        var place = SettingsPlace()
        for page in ControlsPages.pc {
            for key in page.keys {
                place.reveal(key, ControlsPages.pc)
                #expect(place.page == page)
                let shown = PagedRows(ControlsPages.pc.flatMap(\.keys).map { row($0) }, pages: ControlsPages.pc, page: place.page?.id, open: place.advanced).shown
                #expect(shown.contains { $0.id == key }, "\(key) is walked to")
            }
        }
        for id in [page("mouse").entry, "list_fps"] {
            place.reveal(id, ControlsPages.pc)
            #expect(place == SettingsPlace(), "\(id): no page")
        }
    }

    @Test func theSearchSaysTheWayToARowAndListsTheEntriesFirst() {
        #expect(SettingsPageText.way("seekbar_gyro_smoothing", ControlsPages.pc) == L("settings_page_gyroscope"))
        #expect(SettingsPageText.way("checkbox_gamepad_motion_other_pads", ControlsPages.pc) == "\(L("settings_page_gyroscope")) · \(L("debug_advanced_label"))")
        let found = PagedRows.searched(controls, ControlsPages.pc)
        #expect(found.prefix(7).map(\.id) == ControlsPages.pc.map(\.entry) && found.count == controls.count + 7)
        let index = SettingsSearchIndex(found.map { .init(row: $0, place: "Controls") })
        #expect(index.rows.first?.note == "Controls", "an entry has no way of its own")
        #expect(index.rows.first { $0.id == "seekbar_gyro_smoothing" }?.note == "Controls · \(L("settings_page_gyroscope"))")
    }

    @Test func backClosesAPageOnItsEntry() {
        var place = SettingsPlace()
        #expect(place.close() == nil)
        place.open(page("keyboard"))
        place.advanced = true
        #expect(place.holds("checkbox_enable_commit_text") && place.holds(SettingsPage.advancedID) && !place.holds("list_fps"))
        #expect(place.close() == "page:keyboard" && place == SettingsPlace())
    }

    @Test func onlyPagesWithARowAreListedAndTheAdvancedRowsWaitForTheirSwitch() {
        let all = ["seekbar_deadzone", "checkbox_multi_controller", "ui_haptics"].map { row($0) }
        func shown(_ page: String?, _ open: Bool) -> [String] { PagedRows(all, pages: ControlsPages.pc, page: page, open: open).shown.map(\.id) }
        #expect(shown(nil, false) == ["page:gamepad", "page:rumble"])
        #expect(shown("gamepad", false) == ["seekbar_deadzone", SettingsPage.advancedID])
        #expect(shown("gamepad", true) == ["seekbar_deadzone", SettingsPage.advancedID, "checkbox_multi_controller"])
        #expect(shown("rumble", true) == ["ui_haptics"], "no switch over nothing")
        #expect(PagedRows(all, pages: [], page: nil, open: false).shown == all, "a tab without subpages")
    }

    @Test func anEntrySaysItsMainValuesAndLeavesOutWhatTheDeviceDoesNotHave() {
        func choice(_ label: String) -> SettingValue { .choice(label: label, options: [label], selected: 0) }
        let values = ["checkbox_enable_rumble": row("a"), "list_rumble_feel": row("b", choice("Original")), "list_device_vibration": row("c", choice("Off"))]
        func line(_ id: String, _ values: [String: SettingRow], _ language: String = "en") -> String { SettingsPageText.line(page(id), language: language) { values[$0] } }
        let gamepad = L("settings_page_line_gamepad", "original"), device = L("settings_page_line_device", "off")
        #expect(line("rumble", values) == "\(gamepad) · \(device)")
        #expect(line("rumble", values, "de") == "\(L("settings_page_line_gamepad", "Original")) · \(L("settings_page_line_device", "Off"))", "German keeps its capitals")
        #expect(line("rumble", values.filter { $0.key != "list_device_vibration" }) == gamepad)
        #expect(line("menu", [:]) == "Select + Start" && line("gyroscope", [:]).isEmpty)
        #expect(line("menu", ["ui_stream_menu_swipe": row("d")]) == "Select + Start " + L("settings_page_line_menu_swipe"))
        for entry in PagedRows(controls, pages: ControlsPages.pc, page: nil, open: false).list {
            #expect(entry.line?.isEmpty == false && entry.help.hasSuffix(entry.line!) && entry.section.isEmpty, "\(entry.id)")
        }
    }

    @Test func theDevicesOwnPartsAreOneChoiceEach() {
        var form = form { $0.set(.gamepadMotionSensors, .bool(false)) }
        func enabled(_ id: String) -> Bool { form.rows(.controls).first { $0.id == id }?.enabled == true }
        #expect(!enabled("seekbar_vibrate_fallback_strength") && !enabled("seekbar_gyro_smoothing"))
        #expect(form.step("list_device_vibration", by: 1) && form.settings.rumble.device == .fallback && enabled("seekbar_vibrate_fallback_strength"))
        form.pick("list_device_vibration", option: 2)
        #expect(form.settings.rumble.device == .always)
        #expect(form.step("list_device_vibration", by: 1) && form.settings.rumble.device == .off, "round")
        form.pick("list_device_motion", option: 1)
        #expect(ControllerOptions(settings: form.settings).deviceMotion == .fallback && enabled("seekbar_gyro_smoothing"))
        let pad = StreamSettingsForm(settings: form.settings, device: StreamDevice(pixelWidth: 2752, pixelHeight: 2064, maxFramesPerSecond: 120, decodable: [.h264]))
        #expect(!pad.rows(.controls).contains { ["list_device_vibration", "list_device_motion"].contains($0.id) }, "without a motor and sensors")
    }

    /// An entry of an app's settings counts the app's own values behind it.
    @Test func anAppsEntryCountsItsOwnValues() throws {
        let suite = "SettingsPagesTests." + UUID().uuidString
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let model = GameSettingsModel(hostID: "pc", app: HostApp(id: 1, title: "Game"), profileID: "p", device: Self.phone, store: GameSettingsStore(suiteName: suite),
                                      streams: StreamSettingsStore(suiteName: suite))
        func entry(_ id: String) -> SettingRow? {
            PagedRows(model.rows(.controls), pages: ControlsPages.pc, page: nil, open: false) { SettingsPageText.custom(model.customCount($0)) }.list.first { $0.id == id }
        }
        #expect(entry("page:mouse")?.inside == nil && entry("page:menu") == nil, "a page of app-wide rows alone is not there")
        model.step("checkbox_mouse_emulation", by: 1)
        model.step("checkbox_mouse_nav_buttons", by: 1)
        #expect(entry("page:mouse")?.inside == LPlural("settings_page_custom_values", 2) && entry("page:mouse")?.customLine == nil)
        #expect(entry("page:gamepad")?.inside == nil)
    }
}
