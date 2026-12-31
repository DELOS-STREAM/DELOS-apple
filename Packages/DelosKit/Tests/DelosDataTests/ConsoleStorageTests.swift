import DelosInput
import DelosPlayStation
import Foundation
import Testing
@testable import DelosData

/// The rows every platform shares have one value; an update of the app changes no stream, whichever version wrote its settings (`ConsoleStorageTest` of
/// DELOS for Android).
@MainActor @Suite struct ConsoleStorageTests {
    private let id = UUID().uuidString
    private var consoles: [String] { ["\(id).ps5", "\(id).ps4", "\(id).other"] }
    private var store: StreamSettingsStore { StreamSettingsStore(suiteName: id, consoles: consoles) }

    private func cleaned(_ body: () throws -> Void) rethrows {
        defer {
            for suite in [id] + consoles + consoles.map(ConsoleStorage.backup) { UserDefaults.standard.removePersistentDomain(forName: suite) }
        }
        try body()
    }

    private func write(_ suite: String, _ values: [String: Any]) {
        for (key, value) in values { UserDefaults(suiteName: suite)!.set(value, forKey: key) }
    }
    private func own(_ suite: String) -> [String: Any] { UserDefaults(suiteName: suite)!.persistentDomain(forName: suite) ?? [:] }

    /// The settings as the app opens them.
    private func open() -> [PlayStationSettings] {
        let profile = store.load(profile: "one")
        return consoles.map {
            ConsoleStorage.carry(suite: $0, profiles: [profile])
            return PlayStationSettings(defaults: UserDefaults(suiteName: $0)!, profileID: "one", streamStore: store)
        }
    }

    /// What DELOS has stored itself: the one player with `profile`, and the paired consoles.
    private func player(_ profile: StreamSettings, paired: [PSTarget] = []) throws {
        write(id, ["profiles": Data(#"{"all":[{"id":"one","name":"Player"}],"currentID":"one"}"#.utf8)])
        try pair(paired)
        store.save(profile, profile: "one")
    }

    private func pair(_ targets: [PSTarget]) throws {
        write(id, ["ps_consoles.list": try JSONEncoder().encode(targets.map {
            PSConsoleRecord(id: $0.rawValue, name: "Console", address: "192.0.2.1", mac: [], targetRawValue: $0.rawValue, nickname: nil)
        })])
    }

    /// A PlayStation's settings as a stream and their screen open them.
    private func opened(ps5: Bool) -> PlayStationSettings {
        PlayStationSettings(defaults: PlayStationSettings.defaults(ps5: ps5, ps5Suite: consoles[0], ps4Suite: consoles[1], appSuite: id), profileID: "one", streamStore: store)
    }

    private static func ownChoices() -> StreamSettings {
        var profile = StreamSettings()
        profile.set(.displayCutout, .text(CameraCutout.beside))
        profile.set(.ignoreGpuFit, .bool(true))
        profile.set(.statsSize, .int(110))
        profile.set(.statsPosition, .text("BOTTOM_RIGHT"))
        profile.set(.multiController, .bool(false))
        profile.set(.controllerRumbleIntensity, .int(40))
        return profile
    }
    private static let shared: [SettingKey] = [.displayCutout, .ignoreGpuFit, .statsSize, .statsPosition, .multiController]

    @Test func aPlayStationIsCarriedOverAsItIsOpened() throws {
        try cleaned {
            try player(Self.ownChoices(), paired: [.ps5v1, .ps4v10])
            for suite in consoles { write(suite, ["list_resolution": "1280x720", "seekbar_stats_size": 90]) }
            for (ps5, suite) in [(true, consoles[0]), (false, consoles[1])] {
                let stream = opened(ps5: ps5).streamSettings
                #expect(stream.rumble.controllerIntensity == 40, "the profile's was every stream's")
                #expect(stream.int(.statsSize) == 90 && stream.text(.displayCutout) == CameraCutout.whole)
                #expect(own(ConsoleStorage.backup(of: suite))["seekbar_stats_size"] as? Int == 90)
            }
            // The PC's screen reaches a console that was carried over
            var profile = store.load(profile: "one")
            profile.set(.statsSize, .int(80))
            store.save(profile, profile: "one")
            #expect([true, false].allSatisfy { opened(ps5: $0).integer("seekbar_stats_size") == 80 })
        }
    }

    /// Version 1.7.4 wrote nothing for a PS5 whose settings the player never touched: he streamed with the defaults, not with his PC's settings.
    @Test func aPlayStationStreamedWithTheDefaultsKeepsThem() throws {
        for paired in [[PSTarget.ps5v1], [.ps4v10], []] {
            try cleaned {
                let profile = Self.ownChoices()
                try player(profile, paired: paired)
                _ = ProfileStore(suiteName: id, consoles: consoles)
                // One that is paired later is new
                try pair([.ps5v1])
                for _ in 0..<2 {
                    let stream = opened(ps5: true).streamSettings, streamed = paired == [.ps5v1]
                    for key in Self.shared { #expect(stream.value(key) == (streamed ? key.defaultValue : profile.value(key)), "\(key) \(paired)") }
                    #expect(stream.rumble.controllerIntensity == 40)
                }
            }
        }
    }

    /// Version 1.7.4 streamed a console with the same values whoever played: one that agrees with the current profile alone still differs for the other. Its
    /// gamepad rumbled as the profile that played had it, until the console has a strength of its own.
    @Test func aConsoleKeepsItsValuesForEveryProfile() throws {
        for written in [false, true] {
            try cleaned {
                write(id, ["profiles": Data(#"{"all":[{"id":"one","name":"A"},{"id":"two","name":"B"}],"currentID":"one"}"#.utf8)])
                try pair([.ps5v1, .ps4v10])
                store.save(StreamSettings(), profile: "one")
                store.save(Self.ownChoices(), profile: "two")
                if written { for suite in consoles { write(suite, ["list_resolution": "1280x720", "seekbar_stats_size": 100, "controller_rumble_intensity": 95]) } }
                let profiles = ProfileStore(suiteName: id, consoles: consoles)
                @MainActor func console(_ ps5: Bool, _ profile: String) -> PlayStationSettings {
                    PlayStationSettings(
                        defaults: PlayStationSettings.defaults(ps5: ps5, ps5Suite: consoles[0], ps4Suite: consoles[1], appSuite: id), profileID: profile, streamStore: store)
                }
                @MainActor func check(_ profile: String, rumble: Int) {
                    for ps5 in [true, false] {
                        let stream = console(ps5, profile).streamSettings
                        for key in Self.shared { #expect(stream.value(key) == key.defaultValue, "\(key) \(profile) \(written) \(ps5)") }
                        #expect(stream.rumble.controllerIntensity == rumble, "\(profile) \(written) \(ps5)")
                    }
                }
                check("one", rumble: 100)
                profiles.switchTo("two")
                check("two", rumble: 40)
                // The row set for one console is that console's, whoever plays, and nobody else's
                console(true, "two").set("controller_rumble_intensity", 70)
                #expect(["one", "two"].map { console(true, $0).streamSettings.rumble.controllerIntensity } == [70, 70])
                #expect(["one", "two"].map { console(false, $0).streamSettings.rumble.controllerIntensity } == [100, 40])
                #expect(["one", "two"].map { store.load(profile: $0).rumble.controllerIntensity } == [100, 40])
            }
        }
    }

    @Test func anotherProfileTakesNothingFromTheConsoles() throws {
        try cleaned {
            try player(Self.ownChoices(), paired: [.ps5v1])
            let profiles = ProfileStore(suiteName: id, consoles: consoles)
            let second = try #require(profiles.create(name: "Second", avatar: 1))
            #expect(store.load(profile: second.id) == store.load(profile: "one"))
            let stream = opened(ps5: true).streamSettings
            for key in Self.shared { #expect(stream.value(key) == key.defaultValue, "\(key)") }
        }
    }

    @Test func aConsoleKeepsItsOwnValueOfASharedRowAfterTheUpdate() {
        cleaned {
            var profile = StreamSettings()
            profile.set(.displayCutout, .text(CameraCutout.beside))
            profile.set(.ignoreGpuFit, .bool(true))
            profile.set(.statsPosition, .text("BOTTOM_RIGHT"))
            store.save(profile, profile: "one")
            let old: [String: Any] = ["list_fps": "30", "seekbar_stats_size": 110, "checkbox_multi_controller": false, "checkbox_ignore_gpu_fit": true]
            for suite in consoles { write(suite, old) }
            for _ in 0..<3 {
                for console in open() {
                    // What the suite held, and the default of what it did not
                    let stream = console.streamSettings
                    #expect(!stream.bool(.multiController) && stream.int(.statsSize) == 110)
                    #expect(stream.text(.displayCutout) == CameraCutout.whole && stream.bool(.ignoreGpuFit) && stream.fps == 30)
                    #expect(stream.text(.statsPosition) == "TOP_LEFT", "it had no row for the corner, and its panel was always there")
                }
            }
            for suite in consoles {
                #expect(own(suite)["checkbox_ignore_gpu_fit"] == nil, "the same value is the shared one from now on")
                #expect(own(ConsoleStorage.backup(of: suite)) as NSDictionary == old as NSDictionary, "what the suite held is still there")
            }
            #expect(store.load(profile: "one") == profile)
        }
    }

    @Test func theFirstChangeOnAnySideIsTheOneValueForAll() {
        cleaned {
            for suite in consoles { write(suite, ["seekbar_stats_size": 110, "checkbox_multi_controller": false]) }
            open()[2].set("seekbar_stats_size", 120)
            #expect(open().map { $0.integer("seekbar_stats_size") } == [120, 120, 120])
            #expect(store.load(profile: "one").int(.statsSize) == 120)
            // On the PC's screen
            for there in [false, true] {
                var profile = store.load(profile: "one")
                profile.set(.multiController, .bool(there))
                store.save(profile, profile: "one")
            }
            #expect(open().allSatisfy { $0.bool("checkbox_multi_controller") })
            #expect(consoles.allSatisfy { own($0)["seekbar_stats_size"] == nil && own($0)["checkbox_multi_controller"] == nil })
            // Choosing the value the profile already has counts too: the console's own goes
            write(consoles[0], ["seekbar_stats_size": 90])
            open()[1].set("seekbar_stats_size", 120)
            #expect(open()[0].integer("seekbar_stats_size") == 120)
        }
    }

    @Test func anOwnRowDoesNotLeakAndTheRumbleStartsAsItWas() {
        cleaned {
            var profile = StreamSettings()
            profile.set(.controllerRumbleIntensity, .int(40))
            store.save(profile, profile: "one")
            // A value the suite held was never read
            for suite in consoles { write(suite, ["controller_rumble_intensity": 95, "list_fps": "60"]) }
            #expect(open().map(\.streamSettings.rumble.controllerIntensity) == [40, 40, 40])
            open()[2].set("controller_rumble_intensity", 70)
            open()[2].set("list_fps", "120")
            profile.set(.controllerRumbleIntensity, .int(10))
            store.save(profile, profile: "one")
            #expect(open().map(\.streamSettings.rumble.controllerIntensity) == [40, 40, 70])
            #expect(open().map(\.framesPerSecond) == [60, 60, 120])
        }
    }

    @Test func aNewConsoleStartsWithTheSharedValues() {
        cleaned {
            var profile = StreamSettings()
            profile.set(.multiController, .bool(false))
            profile.set(.controllerRumbleIntensity, .int(55))
            store.save(profile, profile: "one")
            for console in open() {
                #expect(!console.streamSettings.bool(.multiController) && console.streamSettings.rumble.controllerIntensity == 55)
            }
            #expect(consoles.allSatisfy { own(ConsoleStorage.backup(of: $0)).isEmpty })
        }
    }

    @Test func oldSettingsThatComeBackAreCarriedOverAgain() {
        cleaned {
            write(consoles[0], ["checkbox_multi_controller": false])
            open()[0].set("checkbox_multi_controller", true)
            #expect(open()[0].bool("checkbox_multi_controller"))
            UserDefaults.standard.removePersistentDomain(forName: consoles[0])
            write(consoles[0], ["checkbox_multi_controller": false, "controller_rumble_intensity": 5])
            #expect(open().map { $0.bool("checkbox_multi_controller") } == [false, true, true])
            #expect(open()[0].integer("controller_rumble_intensity") == 100)
        }
    }
}
