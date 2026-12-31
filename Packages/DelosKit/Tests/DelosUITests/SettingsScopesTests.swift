import Testing
@testable import DelosUI
#if DELOS_XBOX

/// The badge of a settings row and the sentence in its help say whose value it is (`SettingsScopesTest` of DELOS for Android).
@MainActor @Suite struct SettingsScopesTests {
    private let all: [PlatformSide] = [.pc, .playStation, .xbox]

    private func row(_ id: String, _ value: SettingValue = .toggle(true), label: String = "Name") -> SettingRow {
        SettingRow(id: id, tab: .controls, section: "", icon: "", label: label, value: value, help: "")
    }

    private func scoped(_ row: SettingRow, _ side: PlatformSide) -> SettingRow {
        var row = row
        row.scopes = SettingsScopes.badges(row.id, side, shown: all)
        return row
    }

    @Test func theBadgeAndTheSentenceSayWhoseValueItIs() {
        let rumble = scoped(row("checkbox_enable_rumble"), .xbox), clicks = scoped(row("ui_haptics"), .xbox)
        var entry = row("page:rumble", .action(label: nil))
        entry.scopes = SettingsScopes.badges(behind: [clicks, rumble])
        #expect(rumble.scopes == [.own(.xbox)] && clicks.scopes == [.global] && entry.scopes == [.own(.xbox), .global])
        func text(_ row: SettingRow, _ side: PlatformSide = .xbox) -> String? { SettingsScopes.line(row, side, shown: all)?.text }
        #expect(text(clicks) == "Applies to PC, PlayStation and XBOX.")
        #expect(text(rumble) == "Applies only to XBOX. PC and PlayStation have their own values.")
        #expect(text(entry) == "Some of it applies only to XBOX, some to every platform.")
        #expect(text(scoped(row("checkbox_use_virtual_display"), .pc), .pc)?.contains(L("settings_scope_nowhere_else")) == true)
        #expect(text(scoped(row("about_version", .info("1")), .pc), .pc) == "The same for PC, PlayStation and XBOX.")
        #expect(SettingsScopes.badges("checkbox_enable_rumble", .pc, shown: [.pc]).isEmpty, "an app with one platform says nothing")
    }
}
#endif
