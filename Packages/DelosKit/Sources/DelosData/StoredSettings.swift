import Foundation

/// Every place an older version stored settings in, for a migration of their keys (`StoredSettings` of DELOS for Android). A migration is a pure function from
/// what is stored to what to write (nil: delete the key) and has no "done" flag: only the old keys say that something is left to do, so a second run
/// changes nothing and what an older version or its backup writes later is carried over as well.
package enum StoredSettings {
    typealias Changes = (_ stored: [String: StoredSetting], _ profile: [String: StoredSetting]?) -> [String: StoredSetting?]

    /// Every profile's settings and its games' own, a deleted profile's too, which Undo may still bring back; [changes] gets a game's with the ones of its
    /// profile. The games go first: they need what their profile said before. [old]: the keys that say there is something to do.
    static func rewrite(_ defaults: UserDefaults, old: [String], _ changes: Changes) {
        let names = defaults.dictionaryRepresentation().keys
        for name in names where name.hasPrefix("gamesettings.") {
            rewrite(defaults, name, old) { changes($0, profile(defaults, "stream.\(name.split(separator: ".")[1])")) }
        }
        for name in names where name.hasPrefix("stream.") { rewrite(defaults, name, old) { changes($0, nil) } }
    }

    /// One JSON value with its `values`; everything else in it stays as it is.
    private static func rewrite(_ defaults: UserDefaults, _ name: String, _ old: [String], _ changes: ([String: StoredSetting]) -> [String: StoredSetting?]) {
        guard let data = defaults.data(forKey: name), old.contains(where: { data.range(of: Data($0.utf8)) != nil }),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], var values = object["values"] as? [String: Any] else { return }
        let changes = changes(settings(values))
        guard !changes.isEmpty else { return }
        for (key, value) in changes {
            values[key] = value.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        object["values"] = values
        if let next = try? JSONSerialization.data(withJSONObject: object) { defaults.set(next, forKey: name) }
    }

    /// The settings of the profile stored as [name], the device's vibration under its keys too: a profile keeps it with its rumble, a game among its values.
    private static func profile(_ defaults: UserDefaults, _ name: String) -> [String: StoredSetting] {
        guard let data = defaults.data(forKey: name), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var stored = settings(object["values"] as? [String: Any] ?? [:])
        let rumble = object["rumble"] as? [String: Any] ?? [:]
        if let use = rumble["device"] as? String { stored[ControlsMigration.vibration.choice] = .text(use) }
        if let on = rumble["deviceFallback"] as? Bool { stored[ControlsMigration.vibration.fallback] = .bool(on) }
        if let on = rumble["deviceEnabled"] as? Bool { stored[ControlsMigration.vibration.always] = .bool(on) }
        return stored
    }

    private static func settings(_ values: [String: Any]) -> [String: StoredSetting] {
        values.compactMapValues { value in
            (try? JSONSerialization.data(withJSONObject: value)).flatMap { try? JSONDecoder().decode(StoredSetting.self, from: $0) }
        }
    }

    /// A console's own settings, the values of [suite] under their keys.
    static func rewrite(suite: String, _ changes: Changes) {
        guard let defaults = UserDefaults(suiteName: suite), let all = defaults.persistentDomain(forName: suite) else { return }
        // Its own stored values only: the registered defaults are the whole process's
        let stored = all.compactMapValues(setting)
        for (key, value) in changes(stored, nil) {
            switch value {
            case .bool(let on): defaults.set(on, forKey: key)
            case .int(let number): defaults.set(number, forKey: key)
            case .text(let text): defaults.set(text, forKey: key)
            case nil: defaults.removeObject(forKey: key)
            }
        }
    }

    /// A value of `UserDefaults` as a setting; nil: another kind.
    static func setting(_ value: Any) -> StoredSetting? {
        switch value {
        case let text as String: .text(text)
        case let number as NSNumber: CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .int(number.intValue)
        default: nil
        }
    }

    /// Every migration of a console's [suite].
    package static func migrate(suite: String) {
        GeranosMigration.run(suite: suite)
        ControlsMigration.run(suite: suite)
    }
}
