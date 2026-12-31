import DelosInput
import Foundation

/// The rows of a console's settings that are one value for every platform (`ConsoleStorage` of DELOS for Android): the player's profile holds them, and
/// ``PlayStationSettings`` reads and writes them there, so a console's stream, its menu and its settings see the value a PC's do.
///
/// Before they were shared each console's suite held its own value of the ``kept`` ones. Where that differed from any profile's when the suite was carried
/// over (``changes(_:profiles:fresh:)``) it stays in the suite and is read before the profile's, so an update changes nobody's stream; the first change of
/// the row on any side is the one value from then on (``settle(_:suites:)``).
public enum ConsoleStorage {
    /// The suite was carried over; one from before (brought back from a backup too) lacks it.
    static let flag = "ui_shared_settings"

    /// The settings of a stream every platform shares.
    public static let shared: Set<SettingKey> = [.displayCutout, .ignoreGpuFit, .statsSize, .statsPosition, .multiController, .systemTextKeyboard]
    static let sharedKeys = Set(shared.map(\.rawValue))

    /// The shared ones a console's stream read from its own suite. The corner of the statistics had no row there, so it was always the default (a console's
    /// stream of DELOS for Android took the profile's).
    private static let kept: [SettingKey] = [.displayCutout, .ignoreGpuFit, .statsSize, .statsPosition, .multiController]

    /// The rows a console reads from the profile that plays while its suite holds none: the shared ones, and the gamepad's rumble strength until it is set
    /// for the console.
    static let profileKeys = sharedKeys.union([SettingKey.controllerRumbleIntensity.rawValue])

    /// Every console's suite, a PS5's first.
    static let suites: [String] = {
        var suites = ["ps_settings", "ps_settings_ps4"]
        #if DELOS_XBOX
        suites.append("xbox_settings")
        #endif
        return suites
    }()

    /// What to write into a console's `stored` settings (nil: delete the key) next to the `profiles`' ones. The gamepad's rumble strength was the playing
    /// profile's for every stream and becomes the console's own; where the profiles differ it stays theirs until the player sets it for the console.
    /// A `fresh` suite starts with the shared values as they are.
    static func changes(_ stored: [String: StoredSetting], profiles: [StreamSettings], fresh: Bool = false) -> [String: StoredSetting?] {
        guard stored[flag] != .bool(true) else { return [:] }
        var changes: [String: StoredSetting?] = [:]
        for key in stored.keys where sharedKeys.contains(key) { changes.updateValue(nil, forKey: key) }
        if !fresh {
            for key in kept {
                let console = stored[key.rawValue].flatMap { key.accepts($0) ? $0 : nil } ?? key.defaultValue
                if profiles.contains(where: { $0.value(key) != console }) { changes[key.rawValue] = .some(console) }
            }
        }
        let rumble = Set(profiles.map(\.rumble.controllerIntensity))
        changes.updateValue(rumble.count == 1 ? rumble.first.map(StoredSetting.int) : nil, forKey: SettingKey.controllerRumbleIntensity.rawValue)
        changes[flag] = .some(.bool(true))
        return changes
    }

    /// Carries a console's `suite` over next to the `profiles` when that is still to do. What it held is copied to ``backup(of:)``
    /// first. One with nothing in it is a new console's, unless a console was `streamed` with it: then it stands for the defaults, which nothing had written.
    package static func carry(suite: String, streamed: @autoclosure () -> Bool = false, profiles: @autoclosure () -> [StreamSettings] = storedProfiles()) {
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        guard stored[flag] as? Bool != true else { return }
        if !stored.isEmpty { UserDefaults(suiteName: backup(of: suite))?.setPersistentDomain(stored, forName: backup(of: suite)) }
        let settings = profiles(), fresh = stored.isEmpty && !streamed()
        StoredSettings.rewrite(suite: suite) { own, _ in changes(own, profiles: settings, fresh: fresh) }
    }

    /// Where a suite's settings from before the rows were shared are kept.
    static func backup(of suite: String) -> String { "\(suite).before-shared" }

    /// The player changed the shared rows `keys`: no console keeps a value of its own for them any more. A suite that was not carried over yet still says
    /// what its console did.
    static func settle(_ keys: some Sequence<String>, suites: [String] = Self.suites) {
        let shared = keys.filter(sharedKeys.contains)
        guard !shared.isEmpty else { return }
        for suite in suites {
            guard let own = UserDefaults(suiteName: suite), let stored = own.persistentDomain(forName: suite), stored[flag] as? Bool == true else { continue }
            for key in shared where stored[key] != nil { own.removeObject(forKey: key) }
        }
    }

    /// The settings of every profile as they are stored, the defaults without any; `suiteName`: where the app keeps its own, nil for the standard defaults.
    package static func storedProfiles(_ suiteName: String? = nil) -> [StreamSettings] {
        let stored = Profiles.stored(in: suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard), store = StreamSettingsStore(suiteName: suiteName)
        return stored.all.isEmpty ? [StreamSettings()] : stored.all.map { store.load(profile: $0.id) }
    }
}
