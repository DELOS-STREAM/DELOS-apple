import DelosData

/// The stored choices of DELOS Geranos (`GeranosPrefs` of DELOS for Android; Settings → Controls), kept like every other stream
/// setting: per profile, or per game.
enum GeranosPrefs {
    /// Every row of DELOS Geranos in its order.
    static let keys: [SettingKey] = [
        .geranos, .geranosOnlyWithout, .geranosLayout, .geranosPins, .geranosMain, .geranosCamera, .geranosSensitivity, .geranosInvert, .geranosDeadZone,
        .geranosSize, .geranosOpacity, .geranosToggles, .geranosHaptics, .geranosRumble,
    ]

    /// The settings of the vibration section that shape this rumble too, listed again after ``SettingKey/geranosRumble``: one stored value, two places.
    static let feelRow = "geranos_rumble_feel", strengthRow = "geranos_vibrate_strength"
    static let places = [feelRow: StreamSettingsForm.rumbleFeel, strengthRow: StreamSettingsForm.rumbleStrength]
    /// The setting that row [id] shows.
    static func setting(_ id: String) -> String { places[id] ?? id }

    private static let names = Set(keys.map(\.rawValue))

    static func owns(_ id: String) -> Bool { names.contains(id) }

    /// The controls [settings] describe; an unknown choice is the default, a number out of range its nearest limit.
    static func read(_ settings: StreamSettings) -> GeranosSettings {
        func number(_ key: SettingKey) -> Float {
            let range = key.range ?? 0...100
            return Float(min(max(settings.int(key), range.lowerBound), range.upperBound)) / 100
        }
        let main: GeranosButton = switch settings.text(.geranosMain) {
        case "x": .x
        case "rt": .rt
        default: .a
        }
        let pins: Set<GeranosPin> = switch settings.text(.geranosPins) {
        case "shoulders": [.lb, .rb]
        case "dpad": [.dpad]
        case "both": [.lb, .rb, .dpad]
        default: []
        }
        return GeranosSettings(
            kind: GeranosKind(rawValue: settings.text(.geranosLayout)) ?? .clean,
            camera: GeranosCamera(rawValue: settings.text(.geranosCamera)) ?? .stick, main: main, pins: pins,
            sensitivity: number(.geranosSensitivity), invert: settings.bool(.geranosInvert), size: number(.geranosSize),
            floor: number(.geranosDeadZone), toggles: settings.bool(.geranosToggles))
    }

    /// The rows that show with [settings], in their order: the switch alone while it is off. [haptics]: this device has a motor.
    static func rows(_ settings: StreamSettings, haptics: Bool) -> [String] {
        (keys.map(\.rawValue) + [feelRow, strengthRow]).filter { shows($0, settings) && (haptics || !vibrates($0)) }
    }

    /// The rows a device without a motor has no use for.
    static func vibrates(_ id: String) -> Bool { [SettingKey.geranosHaptics.rawValue, SettingKey.geranosRumble.rawValue].contains(id) || places[id] != nil }

    /// Whether a settings row shows while DELOS Geranos is on or off: off, only its switch. What only one layout uses shows with that layout.
    static func shows(_ id: String, _ settings: StreamSettings) -> Bool {
        let on = settings.bool(.geranos)
        if places[id] != nil { return on && settings.bool(.geranosRumble) }
        let layout = settings.text(.geranosLayout)
        switch SettingKey(rawValue: id) {
        case .geranosOnlyWithout, .geranosLayout, .geranosSize, .geranosOpacity, .geranosHaptics, .geranosRumble: return on
        case .geranosMain, .geranosCamera, .geranosSensitivity, .geranosInvert, .geranosToggles: return on && layout != "gamepad"
        case .geranosDeadZone: return on && layout != "gamepad" && settings.text(.geranosCamera) != "mouse"
        case .geranosPins: return on && layout == "clean"
        default: return true
        }
    }
}
