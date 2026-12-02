import Foundation
import Testing
@testable import DelosUI

@Suite struct LanguageSettingsTests {
    @Test func languageIsAnAboutActionShowingTheAppsLanguageNotTheRegionsLanguage() throws {
        let row = try #require(AppLanguageSetting.rows(
            .about, supported: true, preferredLocalization: "cs", displayLocale: Locale(identifier: "en_US")).first)
        #expect(row.id == "list_languages")
        #expect(row.tab == .about)
        #expect(row.section == "MISC")
        #expect(row.icon == Symbols.language)
        #expect(row.label == "Language")
        #expect(row.value == .appSettings(language: "Czech"))
        #expect(row.help == L("help_list_languages"))
    }

    @Test func regionalLanguageNameDoesNotCollapseToTheGenericLanguage() throws {
        let row = try #require(AppLanguageSetting.rows(
            .about, supported: true, preferredLocalization: "pt-BR", displayLocale: Locale(identifier: "en_US")).first)
        #expect(row.value == .appSettings(language: "Portuguese (Brazil)"))
    }

    @Test func unsupportedSystemSettingsNeverOfferAnInertLanguageAction() {
        #expect(AppLanguageSetting.rows(.about, supported: false).isEmpty)
        // About always has the version, so every tab shows everywhere
        #expect(SettingsTab.availableCases == SettingsTab.allCases)
        #if os(tvOS)
        #expect(AppLanguageSetting.rows(.about).isEmpty)
        #endif
    }

    @Test func languageIsNotMisplacedInAppearanceOrStreamSettings() {
        for tab in [SettingsTab.stream, .audio, .controls, .appearance] {
            #expect(AppLanguageSetting.rows(tab, supported: true).isEmpty)
        }
    }

    #if os(macOS)
    @Test func macChoicesRoundTripThroughAppDefaults() throws {
        let domain = "DelosLanguageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let setting = MacAppLanguageSetting(defaults: defaults, domain: domain)
        let tags = ["en", "cs", "es", "pt-BR", "fr", "de", "ja", "ko", "zh-Hans", "uk"]
        #expect(setting.selected == 0)
        for (index, tag) in tags.enumerated() {
            #expect(setting.choose(index + 1))
            #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String] == [tag])
            #expect(setting.selected == index + 1)
            #expect(!setting.choose(index + 1))
        }
        #expect(!setting.choose(11))
        #expect(setting.choose(0))
        #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] == nil)
        #expect(setting.selected == 0)
    }

    @Test func macAboutShowsTheSelectedLanguageAutonym() throws {
        let row = try #require(MacAppLanguageSetting.rows(.about, selected: 4).first)
        guard case let .choice(label, options, selected) = row.value else {
            Issue.record("Expected an in-app language choice")
            return
        }
        #expect(selected == 4)
        #expect(label == "Português do Brasil")
        #expect(options.count == 11)
        #expect(MacAppLanguageSetting.rows(.appearance, selected: 4).isEmpty)
    }
    #endif
}
