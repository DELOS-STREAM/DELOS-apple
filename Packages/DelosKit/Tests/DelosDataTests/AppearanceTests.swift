import Foundation
import Testing
@testable import DelosData

@Suite struct AppearanceTests {
    @Test func unknownAndMissingValuesFallBackOneByOne() throws {
        // A background removed in a later version and a missing palette keep the rest of the settings
        let json = #"{"dark":false,"background":"starfield","heroBlur":90,"interfaceSize":50,"sounds":false}"#
        let a = try JSONDecoder().decode(Appearance.self, from: Data(json.utf8))
        #expect(a.dark == false)
        #expect(a.sounds == false)
        #expect(a.background == .contour)
        #expect(a.palette == .delos)
        #expect(a.heroBlur == 40)
        #expect(a.interfaceSize == InterfaceSize.min)
        // Discord status is on by default (owner, 2026-12-20), also for a profile saved before it existed
        #expect(a.discordPresence)
    }

    /// The text-only scale the interface scale replaced (`uiScale`) is not carried over (owner, 2026-12-18; Android
    /// AppearanceDefaultsTest): a profile that had 120 % of it starts on Automatic, and the next save drops it.
    @Test func theOldTextScaleIsDroppedNotMigrated() throws {
        let json = #"{"dark":false,"uiScale":120}"#
        let a = try JSONDecoder().decode(Appearance.self, from: Data(json.utf8))
        #expect(a.interfaceSize == InterfaceSize.automatic)
        #expect(a.stageSize == 1)
        let saved = try #require(String(data: try JSONEncoder().encode(a), encoding: .utf8))
        #expect(!saved.contains("uiScale"))
        #expect(saved.contains("interfaceSize"))
    }

    /// AutoThemeTest.kt `everyChoiceIsReadBack` and `autoLeavesTheLastFixedThemeForVersionsWithoutIt`.
    @Test func everyThemeIsReadBackAndAutoKeepsTheLastFixedOne() throws {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = AppearanceStore(suiteName: suite)
        var a = Appearance()
        #expect(a.theme == .auto)
        for fixed in [ThemeChoice.light, .dark] {
            a.theme = fixed
            store.save(a, profile: "a")
            #expect(store.load(profile: "a").theme == fixed)
            a.theme = .auto
            store.save(a, profile: "a")
            #expect(store.load(profile: "a").theme == .auto)
            #expect(store.load(profile: "a").dark == (fixed == .dark))
        }
    }

    /// A profile saved before Auto existed keeps its theme, and so does one with a value this version does not know.
    @Test func aProfileWithoutAutoKeepsItsTheme() throws {
        for (json, theme) in [(#"{"dark":true}"#, ThemeChoice.dark), (#"{"dark":false}"#, .light), (#"{"dark":false,"followSystem":"sepia"}"#, .light), ("{}", .auto)] {
            #expect(try JSONDecoder().decode(Appearance.self, from: Data(json.utf8)).theme == theme)
        }
    }

    @Test func settersClampToTheRanges() {
        var a = Appearance()
        a.heroOpacity = 140
        a.interfaceSize = 200
        #expect(a.heroOpacity == 100)
        #expect(a.interfaceSize == InterfaceSize.max)
    }

    @Test func eachProfileKeepsItsOwnAppearance() throws {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = AppearanceStore(suiteName: suite)
        var mine = Appearance()
        mine.palette = .mint
        store.save(mine, profile: "a")
        #expect(store.load(profile: "a").palette == .mint)
        #expect(store.load(profile: "b") == Appearance())
    }

    /// Settings → Appearance → Edge blur (EdgeBlurSettingTest.kt `aChoiceIsSavedInTheProfileAndReadAtTheNextStart`): what the
    /// row writes is in the profile's record, a new start reads it.
    @Test func anEdgeBlurChoiceIsSavedInTheProfileAndReadAtTheNextStart() {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var a = Appearance()
        #expect(a.edgeBlur == .soft)
        a.edgeBlur = .strong
        AppearanceStore(suiteName: suite).save(a, profile: "a")
        #expect(AppearanceStore(suiteName: suite).load(profile: "a").edgeBlur == .strong)
        a.edgeBlur = .off
        AppearanceStore(suiteName: suite).save(a, profile: "a")
        #expect(AppearanceStore(suiteName: suite).load(profile: "a").edgeBlur == .off)
    }

    /// EdgeBlurSettingTest.kt `switchingProfilesReadsEachOnesOwnChoice`: another profile keeps its own (the default, Soft).
    @Test func eachProfileReadsItsOwnEdgeBlur() {
        let suite = "delos.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = AppearanceStore(suiteName: suite)
        var first = Appearance()
        first.edgeBlur = .off
        store.save(first, profile: "first")
        #expect(store.load(profile: "second").edgeBlur == .soft)
        #expect(store.load(profile: "first").edgeBlur == .off)
    }

    /// The strengths in stage pixels (AppearanceStore.kt:63-65), and a stored value from an older version without the setting
    /// reads Soft.
    @Test func edgeBlurStrengthsAndTheirDefault() throws {
        #expect(EdgeBlur.allCases.map(\.sigma) == [0, 8, 16])
        let old = try JSONDecoder().decode(Appearance.self, from: Data(#"{"dark":true}"#.utf8))
        #expect(old.edgeBlur == .soft)
    }
}
