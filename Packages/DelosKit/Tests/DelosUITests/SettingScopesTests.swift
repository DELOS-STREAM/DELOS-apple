import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Every row of the settings says whose value it holds (`SettingScopesTest` of DELOS for Android).
@MainActor @Suite struct SettingScopesTests {
    /// The rows a PC's settings can have, whatever this device hides.
    private static let pc: Set<String> = Set(SettingsCatalog.all.map(\.id)).union(AppearanceForm.ids).union(CoversForm.ids).union(ControlsPages.all.flatMap(\.keys))
        .union([DeviceBenchmarkSetting.id, CoversForm.choose, StreamSettingsForm.statsPosition, StartupSetting.defaultPCID, StartupSetting.skipStartID,
                LinkGuidanceRows.testID, LinkGuidanceRows.useID, DebugInfoSetting.id])
        .union((AboutSetting.rows(.about, debug: true) + DevicesSetting.rows(.devices) + GameDataSetting.rows(.about, enabled: true)).map(\.id))

    @Test func everyRowHasAScopeAndAPlace() {
        for id in Self.pc { #expect(SettingScopes.known(id), "\(id) has no scope") }
        for section in SettingsSections.sections {
            for id in section.keys where SettingScopes.known(id) { #expect(SettingsSections.tab(id) == section.tab, "\(id)") }
        }
        let places = SettingsSections.sections.flatMap(\.keys)
        #expect(places.count == Set(places).count, "a row stands in one place")
        for side in PlatformSide.allCases {
            for id in Self.pc.union(ConsoleRows.keys) where SettingScopes.of(id, side) != nil {
                // The catalog's phone-only rows are never met
                if SettingsCatalog.spec(id)?.phoneOnly == true { continue }
                #expect(SettingsSections.place(id) != nil, "\(id) has no place")
            }
        }
    }

    /// About holds what reports a problem on every side; Share says so while it puts the log together and does nothing then.
    @Test func aboutHoldsTheDiagnosticsRows() {
        let all = DiagnosticsActions.rows(.about, reading: false, uploads: true, handOver: true)
        #expect(all.first?.id == DiagnosticsActions.report && all.map(\.id).suffix(4) == [DiagnosticsActions.clear] + DiagnosticsActions.tests)
        #expect(DiagnosticsActions.rows(.about, reading: false, uploads: false, handOver: true).map(\.id) == [DiagnosticsActions.share, DiagnosticsActions.clear] + DiagnosticsActions.tests)
        let share = DiagnosticsActions.rows(.about, reading: true, uploads: true, handOver: true).first { $0.id == DiagnosticsActions.share }
        #expect(share?.value == .info(L("debug_log_reading")))
        for row in all { #expect(SettingScopes.global(row.id) && SettingsSections.place(row.id)?.title == L("settings_native_section_diagnostics"), "\(row.id)") }
    }

    @Test func aRowKeptUnderAnotherKeyIsOneRow() {
        #expect(SettingScopes.key("seekbar_metered_bitrate_kbps", on: .playStation) == "ps_metered_bitrate")
        #expect(SettingScopes.key("ps_sound_on_device", on: .pc) == "checkbox_sound_on_device")
        #expect(SettingScopes.key("ui_clock", on: .playStation) == nil, "a global row has no other place")
        #expect(SettingScopes.others("ps_unlock_bitrate", .playStation).isEmpty)
        #if DELOS_XBOX
        #expect(SettingScopes.key("list_resolution", on: .xbox) == "xbox_resolution" && SettingScopes.key("xbox_format", on: .playStation) == "video_format")
        #expect(SettingScopes.others("list_fps", .pc) == [.playStation, .xbox] && SettingScopes.others("checkbox_enable_hdr", .pc) == [.playStation])
        #endif
    }

    /// What the consoles read from the profile is what the table calls global among the settings of a stream.
    @Test func theSharedStreamSettingsAreTheGlobalOnes() {
        #expect(Set(SettingKey.allCases.filter { SettingScopes.global($0.rawValue) }) == ConsoleStorage.shared)
    }
}
