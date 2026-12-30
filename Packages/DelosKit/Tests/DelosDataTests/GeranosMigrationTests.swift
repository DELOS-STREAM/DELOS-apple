import Foundation
import Testing
@testable import DelosData

/// What comes over from the free on-screen gamepad (`GeranosMigrationTest` of DELOS for Android).
@Suite struct GeranosMigrationTests {
    private static let shown = "checkbox_show_onscreen_controls", opacity = "seekbar_osc_opacity", vibration = "checkbox_vibrate_osc"
    private static let on = "checkbox_geranos", newOpacity = "seekbar_geranos_opacity", tick = "checkbox_geranos_haptics", rumble = "checkbox_geranos_rumble"

    /// The [stored] settings after the change.
    private func after(_ stored: [String: StoredSetting], game: Bool = false, on: Bool = false) -> [String: StoredSetting] {
        var next = stored
        for (key, value) in GeranosMigration.changes(stored, game: game, on: on) { next[key] = value }
        #expect(GeranosMigration.changes(next, game: game, on: on).isEmpty, "a second run changes nothing")
        return next
    }

    @Test func whoHadItOnGetsGeranosAndWhoTurnedItOffDoesNot() {
        #expect(after([Self.shown: .bool(true), Self.opacity: .int(40), Self.vibration: .bool(false)]) == [Self.on: .bool(true), Self.newOpacity: .int(40), Self.tick: .bool(false), Self.rumble: .bool(false)])
        #expect(after([Self.shown: .bool(false)]) == [Self.on: .bool(false)])
        #expect(after([Self.opacity: .int(90), Self.vibration: .bool(true)]).isEmpty, "the old defaults are no choice")
        #expect(after(["video_format": .text("auto")]) == ["video_format": .text("auto")], "never set, nothing changes")
    }

    /// Who had kept the old controls beside a gamepad keeps DELOS Geranos there too; the old default, away with a gamepad, is Geranos' own.
    @Test func whoPlayedWithBothKeepsBoth() {
        let hides = "checkbox_hide_osc_when_has_gamepad", without = SettingKey.geranosOnlyWithout.rawValue
        #expect(after([Self.shown: .bool(true), hides: .bool(false)]) == [Self.on: .bool(true), without: .bool(false)])
        #expect(after([Self.shown: .bool(true), hides: .bool(true)]) == [Self.on: .bool(true)])
        #expect(after([hides: .bool(true)], game: true) == [without: .bool(true)], "a game's own")
        #expect(after([hides: .bool(false), without: .bool(true)]) == [without: .bool(true)], "chosen for Geranos already")
        #expect(after([hides: .bool(false), Self.on: .bool(true)]) == [Self.on: .bool(true)])
    }

    @Test func whatWasChosenInGeranosStays() {
        #expect(after([Self.shown: .bool(true), Self.on: .bool(false), Self.opacity: .int(40), Self.newOpacity: .int(60)]) == [Self.on: .bool(false), Self.newOpacity: .int(60)])
        #expect(after([Self.shown: .bool(false), Self.on: .bool(true), Self.opacity: .int(40)]) == [Self.on: .bool(true)], "its values are the ones the player sees")
    }

    @Test func aGamesOwnValuesAlwaysCount() {
        #expect(after([Self.opacity: .int(90), Self.vibration: .bool(true)], game: true) == [Self.newOpacity: .int(90), Self.tick: .bool(true), Self.rumble: .bool(true)])
        #expect(after([Self.shown: .bool(false), Self.opacity: .int(20)], game: true, on: true).isEmpty, "over a profile with DELOS Geranos on")
    }

    @Test func everyOldKeyGoes() {
        let stored = Dictionary(uniqueKeysWithValues: GeranosMigration.old.map { ($0, StoredSetting.bool(true)) })
        #expect(after(stored) == [Self.on: .bool(true)])
        #expect(GeranosMigration.old.allSatisfy { SettingKey(rawValue: $0) == nil })
    }

    @MainActor @Test func everyProfileAndGameIsReadOnceAtTheStart() throws {
        let suite = "geranos-migration-test", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func store(_ name: String, _ values: [String: StoredSetting]) throws {
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))
            defaults.set(try JSONSerialization.data(withJSONObject: ["fps": 120, "values": json]), forKey: name)
        }
        try store("stream.a", [Self.shown: .bool(true), "seekbar_deadzone": .int(7)])
        try store("stream.b", [Self.on: .bool(true), Self.opacity: .int(10)])
        try store("gamesettings.a.host.1", [Self.opacity: .int(30)])
        try store("gamesettings.b.host.1", [Self.opacity: .int(30)])
        defaults.set(["layout.global": "{}"], forKey: "osc.a")
        _ = ProfileStore(suiteName: suite)
        let streams = StreamSettingsStore(suiteName: suite), games = GameSettingsStore(suiteName: suite)
        let a = streams.load(profile: "a"), b = streams.load(profile: "b")
        #expect(a.bool(.geranos) && a.int(.deadzone) == 7 && a.fps == 120)
        #expect(b.bool(.geranos) && b.int(.geranosOpacity) == 75)
        #expect(games.load(profile: "a", hostID: "host", appID: 1).values == [Self.newOpacity: .int(30)])
        #expect(games.load(profile: "b", hostID: "host", appID: 1).values.isEmpty)
        #expect(defaults.object(forKey: "osc.a") == nil)
        // Turned off later, it stays off
        try store("stream.a", [Self.on: .bool(false)])
        _ = ProfileStore(suiteName: suite)
        #expect(!streams.load(profile: "a").bool(.geranos))
    }

    /// Only the old keys say that something is left: what an older version writes after the first run comes over as well.
    @MainActor @Test func whatAnOlderVersionWritesLaterComesOverToo() throws {
        let suite = "geranos-migration-later", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func store(_ name: String, _ values: [String: StoredSetting]) throws {
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))
            defaults.set(try JSONSerialization.data(withJSONObject: ["values": json]), forKey: name)
        }
        GeranosMigration.run(defaults)
        try store("stream.a", [Self.shown: .bool(true)])
        try store("gamesettings.a.host.1", [Self.shown: .bool(false)])
        GeranosMigration.run(defaults)
        #expect(StreamSettingsStore(suiteName: suite).load(profile: "a").bool(.geranos))
        #expect(GameSettingsStore(suiteName: suite).load(profile: "a", hostID: "host", appID: 1).values == [Self.on: .bool(false)], "a game's own off stays")
    }

    @MainActor @Test func aConsolesSettingsToo() throws {
        let suite = "geranos-migration-console", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: Self.shown)
        defaults.set(35, forKey: Self.opacity)
        defaults.set("60", forKey: "list_fps")
        GeranosMigration.run(suite: suite)
        let stored = try #require(defaults.persistentDomain(forName: suite))
        #expect(stored[Self.on] as? Bool == true && stored[Self.newOpacity] as? Int == 35 && stored["list_fps"] as? String == "60")
        #expect(stored[Self.shown] == nil && stored[Self.opacity] == nil)
    }

    /// ``GeranosMigration/base`` is the process's: these run one after another, and put it back.
    @Test func aChosenSizeStaysAsLargeInTheHandAndIsCarriedOverOnce() {
        let old = GeranosMigration.size, new = SettingKey.geranosSize.rawValue
        defer { GeranosMigration.base.store(1, ordering: .relaxed) }
        func base(_ value: Double) { GeranosMigration.base.store(value, ordering: .relaxed) }
        base(1.6)
        #expect(after([old: .int(100)]) == [new: .int(100)])
        #expect(after([old: .int(130)]) == [new: .int(80)])
        #expect(after([old: .int(90)]) == [new: .int(80)], "the smallest there is")
        #expect(after([old: .int(160)]) == [new: .int(100)], "what the owner had set is what suits the screen")
        #expect(after([old: .int(220)]) == [new: .int(130)], "the largest there is")
        base(1.3)
        #expect(after([old: .int(130)]) == [new: .int(100)] && after([old: .int(115)], game: true) == [new: .int(90)])
        #expect(after([old: .int(130), new: .int(120)]) == [new: .int(120)], "a newer one wins")
        #expect(after([old: .int(130), Self.shown: .bool(true)]) == [new: .int(100), Self.on: .bool(true)], "beside the old gamepad's")
        base(1)
        for size in stride(from: 80, through: 130, by: 5) { #expect(after([old: .int(size)]) == [new: .int(size)], "a phone") }
    }
}
