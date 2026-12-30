import DelosInput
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
            ConsoleStorage.carry(suite: $0, profile: profile)
            return PlayStationSettings(defaults: UserDefaults(suiteName: $0)!, profileID: "one", streamStore: store)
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
                    #expect(stream.text(.statsPosition) == "BOTTOM_RIGHT", "a console never had one of its own")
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
