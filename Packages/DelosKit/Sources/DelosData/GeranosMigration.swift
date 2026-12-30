import Foundation
import Synchronization

/// The free on-screen gamepad is gone (owner, 2026-12-29) and DELOS Geranos is the only touch gamepad: what a player had stored for the old one becomes
/// the settings of DELOS Geranos (`GeranosMigration` of DELOS for Android). A second run changes nothing. The size of DELOS Geranos itself went the same way
/// when 100 % became what suits the screen (owner, 2026-12-30): a size the player had set stays as large in the hand, 100 stays 100.
package enum GeranosMigration {
    private static let shown = "checkbox_show_onscreen_controls", opacity = "seekbar_osc_opacity", opacityDefault = 90, vibration = "checkbox_vibrate_osc"
    static let old = [
        shown, opacity, vibration, "checkbox_enable_analog_stick_new", "checkbox_hide_osc_when_has_gamepad", "checkbox_only_show_L3R3", "checkbox_show_guide_button",
        "seekbar_osc_free_analog_stick_opacity",
    ]
    /// The size in percent of one size for every screen.
    static let size = "seekbar_geranos_size"
    /// What suits this device's screen (`GeranosLayout.base` in DelosUI), for ``size``; the app says it before anything reads the settings.
    package static let base = Atomic<Double>(1)

    /// The moved buttons of each profile.
    private static let layouts = "osc."

    /// What to write into the [stored] settings, nil for a key to delete: the old gamepad on or off is DELOS Geranos on or off unless that was chosen
    /// already; the old opacity and vibration are taken over where the player had changed them (in a [game]'s own settings always), but not under a DELOS
    /// Geranos that is on already ([on]: in the settings the game's lie over), whose values the player sees.
    static func changes(_ stored: [String: StoredSetting], game: Bool = false, on: Bool = false) -> [String: StoredSetting?] {
        var changes: [String: StoredSetting?] = [:]
        if let value = stored[size] {
            changes.updateValue(nil, forKey: size)
            if let percent = value.int, stored[SettingKey.geranosSize.rawValue] == nil { changes[SettingKey.geranosSize.rawValue] = .int(sized(percent)) }
        }
        guard old.contains(where: { stored[$0] != nil }) else { return changes }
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

    /// The old [percent] as one of ``base``, on the slider's steps and in its range.
    private static func sized(_ percent: Int) -> Int {
        let range = SettingKey.geranosSize.range ?? 80...130
        return percent == 100 ? 100 : min(max(Int((Double(percent) / base.load(ordering: .relaxed) / 5).rounded()) * 5, range.lowerBound), range.upperBound)
    }

    /// Every profile's settings, its games' own and the stored layouts; a deleted profile's too, which Undo may still bring back. There is no "done" flag: only
    /// the old keys say that something is left to do, so what an older version writes later comes over as well. The games go first: they need to know whether
    /// DELOS Geranos was on in their profile before.
    static func run(_ defaults: UserDefaults) {
        let names = defaults.dictionaryRepresentation().keys
        for name in names where name.hasPrefix("gamesettings.") { migrate(defaults, name, profile: "stream.\(name.split(separator: ".")[1])") }
        for name in names where name.hasPrefix("stream.") { migrate(defaults, name) }
        for name in names where name.hasPrefix(layouts) { defaults.removeObject(forKey: name) }
    }

    /// One JSON value with its `values`; everything else in it stays as it is. [profile]: a game's own, which lie over the settings of that name.
    private static func migrate(_ defaults: UserDefaults, _ name: String, profile: String? = nil) {
        guard let data = defaults.data(forKey: name), (old + [size]).contains(where: { data.range(of: Data($0.utf8)) != nil }),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], var values = object["values"] as? [String: Any] else { return }
        let changes = changes(settings(values), game: profile != nil, on: profile.map { isOn(defaults, $0) } ?? false)
        guard !changes.isEmpty else { return }
        for (key, value) in changes {
            values[key] = value.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        object["values"] = values
        if let next = try? JSONSerialization.data(withJSONObject: object) { defaults.set(next, forKey: name) }
    }

    private static func isOn(_ defaults: UserDefaults, _ profile: String) -> Bool {
        guard let data = defaults.data(forKey: profile), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = object["values"] as? [String: Any] else { return false }
        return settings(values)[SettingKey.geranos.rawValue]?.bool == true
    }

    private static func settings(_ values: [String: Any]) -> [String: StoredSetting] {
        values.compactMapValues { value in
            (try? JSONSerialization.data(withJSONObject: value)).flatMap { try? JSONDecoder().decode(StoredSetting.self, from: $0) }
        }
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
