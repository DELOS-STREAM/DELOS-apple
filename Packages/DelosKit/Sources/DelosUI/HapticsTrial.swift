import Foundation

/// The rows of the interface haptics trial (Settings → About → Interface haptics trial; an iPhone's debug build only): every cue
/// plays with its sound, and its variants stand under the one pressed last. What is chosen counts for the whole app at once, is
/// kept on the device and goes to the diagnostic log as one line (``CueTuning/logLine``). English only, like the other debug rows.
@MainActor @Observable
final class HapticsTrial {
    private(set) var tuning: CueTuning
    /// The cue pressed last: its variants are open.
    private(set) var selected: Cue?

    @ObservationIgnored private let feedback: Feedback
    @ObservationIgnored private let store: CueTuningStore
    @ObservationIgnored private var hold: Task<Void, Never>?
    @ObservationIgnored private var logging: Task<Void, Never>?

    static let strengthID = "haptics_strength", sharpnessID = "haptics_sharpness", soundID = "haptics_sound"
    static let heldID = "haptics_held", resetID = "haptics_reset", outputID = "haptics_output"
    static func cueID(_ cue: Cue) -> String { "haptics_cue_\(cue.rawValue)" }
    static func variantID(_ cue: Cue, _ variant: CueVariant) -> String { "haptics_variant_\(cue.rawValue)_\(variant.rawValue)" }

    init(feedback: Feedback, store: CueTuningStore = CueTuningStore()) {
        self.feedback = feedback
        self.store = store
        tuning = feedback.tuning
    }

    isolated deinit { hold?.cancel() }

    // MARK: Rows

    func rows() -> [DebugRow] {
        var rows = [
            DebugRow(id: Self.outputID, section: .hapticsTuning, icon: Symbols.deviceVibration, label: "Interface haptics play on", // l10n-ignore
                value: .info(Self.name(feedback.hapticsOutput)), description: Self.about(feedback.hapticsOutput)),
            DebugRow(id: Self.strengthID, section: .hapticsTuning, icon: Symbols.strength, label: "Strength", // l10n-ignore
                value: .slider(value: tuning.strength, range: CueTuning.strengths, step: 5, divisor: 1, unit: "%"),
                description: "How strong every cue is. 100% is the design, 0% is off."), // l10n-ignore
            DebugRow(id: Self.sharpnessID, section: .hapticsTuning, icon: Symbols.curve, label: "Sharpness", // l10n-ignore
                value: .slider(value: tuning.sharpness, range: CueTuning.sharpnesses, step: 5, divisor: 1, unit: "%"),
                description: "Lower is round and dull, higher is crisp. 100% follows each sound's brightness."), // l10n-ignore
            DebugRow(id: Self.soundID, section: .hapticsTuning, icon: Symbols.playerSound, label: "Sound", // l10n-ignore
                value: .toggle(tuning.sound), description: "Off: the whole app only vibrates, so the haptics can be judged alone."), // l10n-ignore
            DebugRow(id: Self.heldID, section: .hapticsTuning, icon: Symbols.continuous, label: "Held direction", // l10n-ignore
                value: .action(label: nil), description: "One step, then the weaker run of a held direction, like a wheel."), // l10n-ignore
            DebugRow(id: Self.resetID, section: .hapticsTuning, icon: Symbols.reset, label: "Back to the design", // l10n-ignore
                value: .action(label: nil), description: "100% strength and sharpness, sound on, every cue's first variant."), // l10n-ignore
        ]
        for cue in Cue.allCases {
            let current = tuning.variant(cue), choices = CuePatterns.choices(cue)
            rows.append(DebugRow(id: Self.cueID(cue), section: .hapticsCues, icon: Symbols.vibration, label: Self.name(cue),
                value: .text(Self.name(current)), description: Self.about(cue), details: Self.details(tuning.taps(cue))))
            guard selected == cue, choices.count > 1 else { continue }
            rows += choices.map(\.variant).map { variant in
                DebugRow(id: Self.variantID(cue, variant), section: .hapticsCues, icon: variant == current ? Symbols.checkCircle : Symbols.faceCircle,
                    label: "\(Self.name(cue)): \(Self.name(variant))", value: .text(variant == current ? "Selected" : "Select"), // l10n-ignore
                    description: Self.about(variant))
            }
        }
        return rows
    }

    // MARK: Input

    /// Whether row [id] plays its own cue when it is pressed, so the press has none.
    static func playsItself(_ id: String) -> Bool {
        id == heldID || id.hasPrefix("haptics_cue_") || id.hasPrefix("haptics_variant_")
    }

    func activate(_ id: String) {
        switch id {
        case Self.strengthID, Self.sharpnessID, Self.soundID: step(id, by: 1)
        case Self.heldID: playHeld()
        case Self.resetID: change { $0 = CueTuning() }
        default:
            for cue in Cue.allCases {
                if id == Self.cueID(cue) {
                    selected = cue
                    play(cue)
                    return
                }
                if let choice = CuePatterns.choices(cue).first(where: { id == Self.variantID(cue, $0.variant) }) {
                    change { $0.choose(choice.variant, for: cue) }
                    play(cue)
                    return
                }
            }
        }
    }

    /// Left or right on a slider or the switch; true when the value changed.
    @discardableResult
    func step(_ id: String, by direction: Int) -> Bool {
        switch id {
        case Self.strengthID: change { $0.strength = Self.clamp($0.strength + direction * 5, CueTuning.strengths) }
        case Self.sharpnessID: change { $0.sharpness = Self.clamp($0.sharpness + direction * 5, CueTuning.sharpnesses) }
        case Self.soundID: change { $0.sound.toggle() }
        default: false
        }
    }

    /// A slider set by a finger; true when the value changed.
    func slide(_ id: String, to value: Int) -> Bool {
        let snapped = Int((Double(value) / 5).rounded()) * 5
        return switch id {
        case Self.strengthID: change { $0.strength = Self.clamp(snapped, CueTuning.strengths) }
        case Self.sharpnessID: change { $0.sharpness = Self.clamp(snapped, CueTuning.sharpnesses) }
        default: false
        }
    }

    /// Leaving the page: the run of steps stops and a choice not logged yet is.
    func stop() {
        hold?.cancel()
        hold = nil
        if logging != nil { log() }
    }

    private func play(_ cue: Cue) {
        hold?.cancel()
        feedback.audition(cue)
    }

    private func playHeld() {
        hold?.cancel()
        feedback.audition(.move)
        hold = Task { [weak self] in
            // The pace of a held direction (``MenuInput``)
            try? await Task.sleep(for: .milliseconds(500))
            for _ in 0..<20 {
                guard !Task.isCancelled, let self else { return }
                feedback.audition(.move, repeating: true)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    @discardableResult
    private func change(_ edit: (inout CueTuning) -> Void) -> Bool {
        var next = tuning
        edit(&next)
        guard next != tuning else { return false }
        tuning = next
        feedback.tune(next)
        store.save(next)
        // One line for a whole drag of a slider
        logging?.cancel()
        logging = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.log() }
        }
        return true
    }

    private func log() {
        logging?.cancel()
        logging = nil
        feedback.logTuning()
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(max(value, range.lowerBound), range.upperBound) }

    // MARK: Texts

    private static func name(_ output: Feedback.HapticsOutput) -> String {
        switch output {
        case .phone: "This iPhone" // l10n-ignore
        case .controller: "Controller" // l10n-ignore
        case .off: "Off" // l10n-ignore
        case .none: "Nothing" // l10n-ignore
        }
    }

    private static func about(_ output: Feedback.HapticsOutput) -> String {
        switch output {
        case .phone: "The whole app vibrates as chosen here." // l10n-ignore
        case .controller: "A connected controller gets the app's haptics. The cues below still play on the iPhone." // l10n-ignore
        case .off: "Interface haptics are off in Settings. The cues below still play." // l10n-ignore
        case .none: "This device has no haptic engine. Only the sounds play." // l10n-ignore
        }
    }

    static func name(_ variant: CueVariant) -> String {
        switch variant {
        case .taps: "Taps" // l10n-ignore
        case .swell: "Taps with swell" // l10n-ignore
        case .glide: "Swell only" // l10n-ignore
        case .single: "One tap" // l10n-ignore
        case .round: "Round tap" // l10n-ignore
        case .off: "Off" // l10n-ignore
        }
    }

    private static func about(_ variant: CueVariant) -> String {
        switch variant {
        case .taps: "A tap at every beat of the sound." // l10n-ignore
        case .swell: "The same taps over a soft body that rises or falls with the sound." // l10n-ignore
        case .glide: "Only the soft body, without taps." // l10n-ignore
        case .single: "One tap for the whole sound." // l10n-ignore
        case .round: "A duller, softer tap." // l10n-ignore
        case .off: "No vibration, only the sound." // l10n-ignore
        }
    }

    static func name(_ cue: Cue) -> String {
        switch cue {
        case .move: "Move" // l10n-ignore
        case .select: "Select" // l10n-ignore
        case .back: "Back" // l10n-ignore
        case .open: "Open" // l10n-ignore
        case .error: "Error" // l10n-ignore
        case .toggle: "Switch" // l10n-ignore
        case .step: "Slider step" // l10n-ignore
        case .tab: "Tab" // l10n-ignore
        case .complete: "Complete" // l10n-ignore
        case .undo: "Undo" // l10n-ignore
        case .screenshot: "Screenshot" // l10n-ignore
        case .toastInfo: "Info message" // l10n-ignore
        case .toastWarning: "Warning message" // l10n-ignore
        case .toastSuccess: "Success message" // l10n-ignore
        case .padConnect: "Controller connected" // l10n-ignore
        case .padDisconnect: "Controller disconnected" // l10n-ignore
        case .streamStart: "Stream start" // l10n-ignore
        case .streamEnd: "Stream end" // l10n-ignore
        case .menuOpen: "Menu opens" // l10n-ignore
        case .menuClose: "Menu closes" // l10n-ignore
        }
    }

    private static func about(_ cue: Cue) -> String {
        switch cue {
        case .move: "One light tick when the focus moves." // l10n-ignore
        case .select: "Two soft taps, the second a little brighter." // l10n-ignore
        case .back: "Two soft taps, the second a little duller." // l10n-ignore
        case .open: "Four quick taps, getting brighter." // l10n-ignore
        case .error: "Two dull, firm taps, the strongest cue." // l10n-ignore
        case .toggle: "A crisp click and a light, dull echo." // l10n-ignore
        case .step: "One light tick for each step of a slider or a choice." // l10n-ignore
        case .tab: "A dull tap and a lighter one right after it." // l10n-ignore
        case .complete: "Four unhurried taps, getting brighter." // l10n-ignore
        case .undo: "Three even taps, getting duller. Off in the design." // l10n-ignore
        case .screenshot: "A shutter: two crisp clicks and a softer one." // l10n-ignore
        case .toastInfo: "One very light tap. Off in the design." // l10n-ignore
        case .toastWarning: "Two light, dull taps with a pause. Off in the design." // l10n-ignore
        case .toastSuccess: "Two light taps, the second brighter. Off in the design." // l10n-ignore
        case .padConnect: "Two light taps, the second brighter. Off in the design." // l10n-ignore
        case .padDisconnect: "Two light taps, the second duller. Off in the design." // l10n-ignore
        case .streamStart: "Seven even taps climbing with the sound." // l10n-ignore
        case .streamEnd: "Seven even taps sinking with the sound. Off in the design." // l10n-ignore
        case .menuOpen: "Two quick ticks, the second brighter." // l10n-ignore
        case .menuClose: "Two quick ticks, the second weaker." // l10n-ignore
        }
    }

    /// The taps as they play now: when, how strong and how sharp.
    private static func details(_ taps: [CueTap]) -> String? {
        guard !taps.isEmpty else { return nil }
        return taps.map { tap in
            String(format: "%3.0f ms  %@  strength %.2f  sharpness %.2f", tap.time * 1000,
                   tap.duration > 0 ? String(format: "body %.0f ms", tap.duration * 1000) : "tap", tap.intensity, tap.sharpness) // l10n-ignore
        }.joined(separator: "\n")
    }
}

/// About → Diagnostics → Interface haptics trial, beside Debug info: an iPhone's debug build only.
enum HapticsTrialSetting {
    static let id = "pref_haptics_trial"

    static func rows(_ tab: SettingsTab, offered: Bool = AboutSetting.debugBuild && DeviceHardware.haptics) -> [SettingRow] {
        guard tab == .about, offered else { return [] }
        return [SettingRow(
            id: id, tab: .about, section: L("title_settings_misc"), icon: Symbols.haptics, label: HapticsTrial.title,
            value: .action(label: nil), help: "Debug builds only. Feel every sound of the interface as haptics and tune them for the whole app.")] // l10n-ignore
    }
}

extension HapticsTrial {
    nonisolated static let title = "Interface haptics trial" // l10n-ignore
}
