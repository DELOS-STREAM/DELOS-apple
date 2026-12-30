import Foundation
import Synchronization

/// The free on-screen gamepad is gone (owner, 2026-12-29) and DELOS Geranos is the only touch gamepad: what a player had stored for the old one becomes
/// the settings of DELOS Geranos (`GeranosMigration` of DELOS for Android). A second run changes nothing. The size of DELOS Geranos itself went the same way
/// when 100 % became what suits the screen (owner, 2026-12-30): a size the player had set stays as large in the hand, 100 stays 100.
package enum GeranosMigration {
    private static let shown = "checkbox_show_onscreen_controls", opacity = "seekbar_osc_opacity", opacityDefault = 90, vibration = "checkbox_vibrate_osc"
    private static let hides = "checkbox_hide_osc_when_has_gamepad"
    static let old = [
        shown, opacity, vibration, hides, "checkbox_enable_analog_stick_new", "checkbox_only_show_L3R3", "checkbox_show_guide_button",
        "seekbar_osc_free_analog_stick_opacity",
    ]
    /// The size in percent of one size for every screen.
    static let size = "seekbar_geranos_size"
    /// What suits this device's screen (`GeranosLayout.base` in DelosUI), for ``size``; the app says it before anything reads the settings.
    package static let base = Atomic<Double>(1)

    /// The moved buttons of each profile.
    private static let layouts = "osc."

    /// What to write into the [stored] settings, nil for a key to delete: the old gamepad on or off is DELOS Geranos on or off unless that was chosen
    /// already; the old opacity and vibration, and whether it went away with a gamepad, are taken over where the player had changed them (in a [game]'s own
    /// settings always), but not under a DELOS Geranos that is on already ([on]: in the settings the game's lie over), whose values the player sees.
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
            if let hides = stored[hides]?.bool, game || !hides { take(.geranosOnlyWithout, .bool(hides)) }
        }
        for key in old where stored[key] != nil { changes.updateValue(nil, forKey: key) }
        return changes
    }

    /// The old [percent] as one of ``base``, on the slider's steps and in its range.
    private static func sized(_ percent: Int) -> Int {
        let range = SettingKey.geranosSize.range ?? 80...130
        return percent == 100 ? 100 : min(max(Int((Double(percent) / base.load(ordering: .relaxed) / 5).rounded()) * 5, range.lowerBound), range.upperBound)
    }

    /// Every profile's settings, its games' own (``StoredSettings``) and the stored layouts.
    static func run(_ defaults: UserDefaults) {
        StoredSettings.rewrite(defaults, old: old + [size]) { stored, profile in
            changes(stored, game: profile != nil, on: profile?[SettingKey.geranos.rawValue]?.bool == true)
        }
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(layouts) { defaults.removeObject(forKey: name) }
    }

    static func run(suite: String) { StoredSettings.rewrite(suite: suite) { stored, _ in changes(stored) } }
}
