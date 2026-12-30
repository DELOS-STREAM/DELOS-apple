import DelosInput
import Foundation

/// Carries the rows of Settings → Controls that became one over (`ControlsMigration` of DELOS for Android; ``StoredSettings``): a speed with a horizontal and
/// a vertical value keeps the horizontal one for both, and the two switches of the device's vibration and of its gyroscope become one choice
/// (``DeviceUse``). A profile keeps the vibration with its rumble, which reads the two switches itself (``RumbleConfiguration``).
enum ControlsMigration {
    /// The vertical speeds; the horizontal keys keep the one value.
    static let vertical = ["seekbar_trackpad_sensitivity_y", "seekbar_touchpad_sensitivity_y_opacity", "seekbar_touch_sensitivity_opacity_y"]

    /// Two switches and the choice they became. [forces]: the second switch acted without the first one.
    struct Switches {
        let fallback: String, always: String, choice: String, forces: Bool
    }

    static let vibration = Switches(fallback: "checkbox_vibrate_fallback", always: "checkbox_enable_device_rumble", choice: "list_device_vibration", forces: true)
    static let motion = Switches(fallback: "checkbox_gamepad_motion_fallback", always: "checkbox_force_device_motion", choice: "list_device_motion", forces: false)
    private static let pairs = [vibration, motion]

    static let old = vertical + pairs.flatMap { [$0.fallback, $0.always] }

    /// What to write into the [stored] settings, nil for a key to delete. A game that had overridden one switch of a pair gets the choice its two effective
    /// switches meant, the other one its [profile]'s. A choice that is stored already wins.
    static func changes(_ stored: [String: StoredSetting], profile: [String: StoredSetting]? = nil) -> [String: StoredSetting?] {
        var changes: [String: StoredSetting?] = [:]
        for pair in pairs where (stored[pair.fallback] != nil || stored[pair.always] != nil) && stored[pair.choice] == nil {
            // Without the old switch the profile may hold the choice already: the switch it stands for
            let meant = profile?[pair.choice]?.text.flatMap(DeviceUse.init)
            func on(_ key: String, _ meant: Bool) -> Bool { stored[key]?.bool ?? profile?[key]?.bool ?? meant }
            let fallback = on(pair.fallback, meant ?? .off != .off), always = on(pair.always, meant == .always)
            changes[pair.choice] = .text(DeviceUse(fallback: fallback, always: always && (fallback || pair.forces)).rawValue)
        }
        for key in old where stored[key] != nil { changes.updateValue(nil, forKey: key) }
        return changes
    }

    static func run(_ defaults: UserDefaults) { StoredSettings.rewrite(defaults, old: old) { changes($0, profile: $1) } }
    static func run(suite: String) { StoredSettings.rewrite(suite: suite) { changes($0, profile: $1) } }
}
