import DelosMedia
import Foundation

/// The Debug info screen's renderer row: the override of ``RendererChoice`` (automatic removes it), applied at the next
/// stream, in every build so a tester can compare (DELOS-apple#103).
extension RendererChoice {
    static let rowID = "video_renderer"

    var label: String {
        switch self {
        case .automatic: L("debug_video_renderer_automatic")
        case .metal: L("debug_video_renderer_metal")
        case .layer: L("debug_video_renderer_layer")
        }
    }

    static func read(from defaults: UserDefaults = .standard) -> Self {
        RendererChoice(switchValue: defaults.string(forKey: defaultsKey)) ?? .automatic
    }

    func store(in defaults: UserDefaults = .standard) {
        if self == .automatic {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(rawValue, forKey: Self.defaultsKey)
        }
    }

    var row: DebugRow {
        DebugRow(id: Self.rowID, section: .diagnostics, icon: Symbols.monitor, label: L("debug_video_renderer_label"),
                 value: .choice(label: label, options: Self.allCases.map(\.label), selected: Self.allCases.firstIndex(of: self)),
                 description: L("debug_video_renderer_help"))
    }
}

/// The rows of About → Diagnostics that start the interface test, in every build (DELOS-apple#93).
extension InterfaceTest {
    nonisolated static let rowID = "interface_test"
    /// The interface test and then the stream test, for one report of both.
    nonisolated static let fullRowID = "full_test"
}

/// The groups of the Debug info screen, in the order their rows appear (`DebugSection` of DELOS for Android's
/// DebugInfoScreen.kt). The shape simulator of Android's debug builds is a tool of its emulator setup and has no rows here.
enum DebugSection: CaseIterable, Sendable {
    case device, displays, diagnostics, haptics, vibrationTest, rumbleLab, rumblePatterns, rumbleAdvanced, onScreenControls, controllers
    /// The page of ``HapticsTrial``.
    case hapticsTuning, hapticsCues

    var title: String {
        switch self {
        case .device: L("debug_section_device")
        case .displays: L("debug_section_displays")
        case .diagnostics: L("debug_section_diagnostics")
        case .haptics: L("debug_section_haptics")
        case .vibrationTest: L("debug_section_vibration_test")
        case .rumbleLab: L("debug_section_rumble_lab")
        case .rumblePatterns: L("debug_section_rumble_patterns")
        case .rumbleAdvanced: L("debug_section_rumble_advanced")
        case .onScreenControls: L("debug_section_osc")
        case .controllers: L("debug_section_controllers")
        case .hapticsTuning: "All cues" // l10n-ignore
        case .hapticsCues: "Cues" // l10n-ignore
        }
    }
}

extension DebugSection {
    /// What the section is about, for its heading.
    var icon: String {
        switch self {
        case .device: Symbols.devices
        case .displays: Symbols.aspectRatio
        case .diagnostics: Symbols.debug
        case .haptics: Symbols.haptics
        case .vibrationTest: Symbols.hdrOn
        case .rumbleLab: Symbols.taskManager
        case .rumblePatterns: Symbols.viewCompact
        case .rumbleAdvanced: Symbols.advanced
        case .onScreenControls: Symbols.swipeUp
        case .controllers: Symbols.sportsEsports
        case .hapticsTuning: Symbols.tune
        case .hapticsCues: Symbols.haptics
        }
    }
}

/// A row of the Debug info screen (`DebugRow`): its [value] works like a settings row's (an action runs with A, a toggle
/// flips, a slider steps with left and right), [description] is the panel's text (and, when short, the line under the label) and
/// [details] the monospaced block under it.
struct DebugRow: Identifiable, Equatable {
    let id: String
    let section: DebugSection
    let icon: String
    let label: String
    let value: SettingValue
    let description: String
    var details: String? = nil
    /// False: the row is dimmed and its action only plays the error sound (a tool this device cannot run).
    var enabled = true
}
