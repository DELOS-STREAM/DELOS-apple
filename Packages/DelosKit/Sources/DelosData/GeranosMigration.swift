import Foundation

/// The free on-screen gamepad is gone (owner, 2026-12-29) and DELOS Geranos is the only touch gamepad: what a player had stored for the old one becomes
/// the settings of DELOS Geranos (`GeranosMigration` of DELOS for Android). A second run changes nothing.
package enum GeranosMigration {
    private static let shown = "checkbox_show_onscreen_controls", opacity = "seekbar_osc_opacity", opacityDefault = 90, vibration = "checkbox_vibrate_osc"
    static let old = [
        shown, opacity, vibration, "checkbox_enable_analog_stick_new", "checkbox_hide_osc_when_has_gamepad", "checkbox_only_show_L3R3", "checkbox_show_guide_button",
        "seekbar_osc_free_analog_stick_opacity",
    ]
    /// The moved buttons of each profile.
    private static let layouts = "osc."
    private static let done = "geranos.migrated"

    /// What to write into the [stored] settings, nil for a key to delete: the old gamepad on or off is DELOS Geranos on or off unless that was chosen
    /// already; the old opacity and vibration are taken over where the player had changed them (in a [game]'s own settings always), but not under a DELOS
    /// Geranos that is on already ([on]: in the settings the game's lie over), whose values the player sees.
    static func changes(_ stored: [String: StoredSetting], game: Bool = false, on: Bool = false) -> [String: StoredSetting?] {
        guard old.contains(where: { stored[$0] != nil }) else { return [:] }
        var changes: [String: StoredSetting?] = [:]
        func take(_ key: SettingKey, _ value: StoredSetting) { if stored[key.rawValue] == nil { changes[key.rawValue] = value } }
        if !on, stored[SettingKey.geranos.rawValue]?.bool != true {
            if let on = stored[shown]?.bool { take(.geranos, .bool(on)) }
            if let percent = stored[opacity]?.int.map({ min(max($0, 0), 100) }), game || percent != opacityDefault { take(.geranosOpacity, .int(percent)) }
            if let vibrates = stored[vibration]?.bool, game || !vibrates {
                // One switch was both the tick of a button and the game's rumble
                take(.geranosHaptics, .bool(vibrates))
                take(.geranosRumble, .bool(vibrates))
            }
        }
        for key in old where stored[key] != nil { changes.updateValue(nil, forKey: key) }
        return changes
    }

    /// Every profile's settings, its games' own and the stored layouts, once; a deleted profile's too, which Undo may still bring back.
    static func run(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: done) else { return }
        let names = defaults.dictionaryRepresentation().keys
        var on: Set<String> = []
        for name in names where name.hasPrefix("stream.") {
            if migrate(defaults, name) { on.insert(String(name.dropFirst("stream.".count))) }
        }
        for name in names where name.hasPrefix("gamesettings.") {
            migrate(defaults, name, game: true, on: on.contains(String(name.split(separator: ".")[1])))
        }
        for name in names where name.hasPrefix(layouts) { defaults.removeObject(forKey: name) }
        defaults.set(true, forKey: done)
    }

    /// One JSON value with its `values`; everything else in it stays as it is. Whether DELOS Geranos was on before.
    @discardableResult
    private static func migrate(_ defaults: UserDefaults, _ name: String, game: Bool = false, on: Bool = false) -> Bool {
        guard let data = defaults.data(forKey: name), var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var values = object["values"] as? [String: Any] else { return false }
        func setting(_ key: String) -> StoredSetting? {
            values[key].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(StoredSetting.self, from: $0) }
        }
        let was = setting(SettingKey.geranos.rawValue)?.bool == true
        let stored = Dictionary(uniqueKeysWithValues: values.keys.compactMap { key in setting(key).map { (key, $0) } })
        let changes = changes(stored, game: game, on: on)
        guard !changes.isEmpty else { return was }
        for (key, value) in changes {
            values[key] = value.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        object["values"] = values
        if let next = try? JSONSerialization.data(withJSONObject: object) { defaults.set(next, forKey: name) }
        return was
    }

    /// A console's own settings, the values of [suite] under their keys.
    package static func run(suite: String) {
        guard let defaults = UserDefaults(suiteName: suite), let all = defaults.persistentDomain(forName: suite) else { return }
        // Its own stored values only: the registered defaults are the whole process's
        let stored = all.compactMapValues { value -> StoredSetting? in
            switch value {
            case let text as String: .text(text)
            case let number as NSNumber: CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .int(number.intValue)
            default: nil
            }
        }
        for (key, value) in changes(stored) {
            switch value {
            case .bool(let on): defaults.set(on, forKey: key)
            case .int(let number): defaults.set(number, forKey: key)
            case .text(let text): defaults.set(text, forKey: key)
            case nil: defaults.removeObject(forKey: key)
            }
        }
    }
}
