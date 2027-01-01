import Foundation

/// A way to play a cue's haptics on the iPhone. Every cue offers one or more (``CuePatterns/choices(_:)``), the first is the app's.
enum CueVariant: String, CaseIterable, Sendable {
    /// One tap where the sound has one, two where it has two.
    case taps
    /// The same taps over a soft body that rises or falls with the sound.
    case swell
    /// Only the soft body.
    case glide
    /// One tap for the whole sound.
    case single
    /// A duller, rounder tap.
    case round
    /// No haptics.
    case off
}

/// The iPhone's interface haptics as data: each cue's taps at the onsets of its sound (ui_*.wav, its first take), measured from
/// the files: the time of every onset, its strength relative to the sound's loudest one and its brightness as the sharpness
/// (`CuePatternTests` compares them with the sounds). The strengths stay well below full, like the system's time wheel.
enum CuePatterns {
    struct Choice: Equatable, Sendable {
        let variant: CueVariant
        let taps: [CueTap]
    }

    /// A step of a held direction or of a quick run, against a single one: clearly weaker.
    static let heldStrength: Float = 0.55

    static func choices(_ cue: Cue) -> [Choice] { table[cue] ?? [] }

    private static func taps(_ taps: (ms: Double, intensity: Float, sharpness: Float)...) -> [CueTap] {
        taps.map { CueTap(time: $0.ms / 1000, intensity: $0.intensity, sharpness: $0.sharpness) }
    }

    /// The soft body of a swell. It starts with the pattern and lasts past its last tap: its curve scales everything that plays.
    private static func body(_ ms: Double, _ intensity: Float, _ sharpness: Float, _ envelope: CueTap.Envelope) -> CueTap {
        CueTap(time: 0, intensity: intensity, sharpness: sharpness, duration: ms / 1000, envelope: envelope)
    }

    private static func choices(_ taps: [CueTap], swell: CueTap) -> [Choice] {
        [Choice(variant: .taps, taps: taps), Choice(variant: .swell, taps: taps + [swell])]
    }

    /// Cues that never vibrate unless the trial page turns them on: ``CueHaptics/noHaptics``.
    private static func silent(_ taps: [CueTap]) -> [Choice] { [Choice(variant: .off, taps: []), Choice(variant: .taps, taps: taps)] }

    private static let table: [Cue: [Choice]] = {
        let select = taps((0, 0.46, 0.25), (53, 0.41, 0.39))
        let back = taps((0, 0.36, 0.42), (53, 0.34, 0.37))
        let open = taps((0, 0.41, 0.21), (43, 0.40, 0.30), (88, 0.41, 0.35), (133, 0.43, 0.39))
        let error = taps((0, 0.65, 0.16), (129, 0.65, 0.16))
        let complete = taps((0, 0.49, 0.24), (68, 0.46, 0.33), (138, 0.45, 0.38), (208, 0.44, 0.46))
        let streamStart = taps((0, 0.43, 0.16), (58, 0.42, 0.20), (118, 0.43, 0.25), (178, 0.44, 0.30), (238, 0.45, 0.34),
                               (298, 0.46, 0.37), (358, 0.47, 0.40))
        let streamEnd = taps((0, 0.37, 0.34), (58, 0.34, 0.35), (118, 0.33, 0.32), (178, 0.33, 0.28), (238, 0.32, 0.24),
                             (298, 0.32, 0.18), (359, 0.32, 0.16))
        return [
            .move: [Choice(variant: .taps, taps: taps((0, 0.36, 0.73))), Choice(variant: .round, taps: taps((0, 0.40, 0.31)))],
            .step: [Choice(variant: .taps, taps: taps((0, 0.38, 0.73))), Choice(variant: .round, taps: taps((0, 0.42, 0.44)))],
            .select: choices(select, swell: body(81, 0.25, 0.15, .fall)) + [Choice(variant: .single, taps: taps((0, 0.46, 0.25)))],
            .back: choices(back, swell: body(97, 0.25, 0.10, .fall)),
            .open: choices(open, swell: body(162, 0.30, 0.20, .rise)),
            .error: choices(error, swell: body(190, 0.30, 0.05, .flat)),
            .toggle: [Choice(variant: .taps, taps: taps((0, 0.41, 0.74), (38, 0.29, 0.33))),
                      Choice(variant: .single, taps: taps((0, 0.41, 0.74)))],
            .tab: [Choice(variant: .taps, taps: taps((0, 0.39, 0.16), (48, 0.32, 0.28))),
                   Choice(variant: .glide, taps: [body(80, 0.38, 0.35, .sweep)])],
            .complete: choices(complete, swell: body(238, 0.28, 0.20, .rise)),
            .screenshot: [Choice(variant: .taps, taps: taps((0, 0.46, 0.78), (32, 0.36, 0.80), (68, 0.37, 0.40)))],
            .menuOpen: [Choice(variant: .taps, taps: taps((0, 0.36, 0.43), (42, 0.30, 0.63))),
                        Choice(variant: .glide, taps: [body(53, 0.36, 0.43, .rise)])],
            .menuClose: [Choice(variant: .taps, taps: taps((0, 0.34, 0.54), (42, 0.27, 0.57))),
                         Choice(variant: .glide, taps: [body(54, 0.34, 0.54, .fall)])],
            .streamStart: choices(streamStart, swell: body(387, 0.30, 0.15, .rise)),
            .streamEnd: silent(streamEnd) + [Choice(variant: .swell, taps: streamEnd + [body(451, 0.28, 0.10, .fall)])],
            .undo: silent(taps((0, 0.36, 0.46), (48, 0.33, 0.44), (98, 0.34, 0.39))),
            .toastInfo: silent(taps((0, 0.19, 0.34))),
            .toastWarning: silent(taps((0, 0.24, 0.19), (108, 0.23, 0.23))),
            .toastSuccess: silent(taps((0, 0.21, 0.28), (78, 0.19, 0.42))),
            .padConnect: silent(taps((0, 0.23, 0.16), (88, 0.22, 0.29))),
            .padDisconnect: silent(taps((0, 0.20, 0.33), (88, 0.20, 0.26))),
        ]
    }()
}

/// What the trial page (``HapticsTrial``) changes: the strength and sharpness of every cue, the sound, and the way each cue plays.
/// A release build always has the defaults.
struct CueTuning: Codable, Equatable, Sendable {
    static let strengths = 0...150, sharpnesses = 0...200

    var strength = 100
    var sharpness = 100
    var sound = true
    /// The cues that do not play their first choice (``Cue/rawValue`` → ``CueVariant/rawValue``).
    private var chosen: [String: String] = [:]

    func variant(_ cue: Cue) -> CueVariant { choice(cue)?.variant ?? .off }

    mutating func choose(_ variant: CueVariant, for cue: Cue) {
        let choices = CuePatterns.choices(cue)
        guard choices.contains(where: { $0.variant == variant }) else { return }
        chosen[cue.rawValue] = variant == choices.first?.variant ? nil : variant.rawValue
    }

    /// The taps of [cue] as they play; [held]: a step of a held direction. Empty: nothing plays.
    func taps(_ cue: Cue, held: Bool = false) -> [CueTap] {
        guard strength > 0, let choice = choice(cue) else { return [] }
        let intensity = Float(strength) / 100 * (held ? CuePatterns.heldStrength : 1), sharpness = Float(sharpness) / 100
        return choice.taps.map {
            var tap = $0
            tap.intensity = min(tap.intensity * intensity, 1)
            tap.sharpness = min(tap.sharpness * sharpness, 1)
            return tap
        }
    }

    private func choice(_ cue: Cue) -> CuePatterns.Choice? {
        let choices = CuePatterns.choices(cue)
        return choices.first { $0.variant.rawValue == chosen[cue.rawValue] } ?? choices.first
    }

    /// The whole choice on one line, for the diagnostic log.
    var logLine: String {
        "strength=\(strength)% sharpness=\(sharpness)% sound=\(sound ? "on" : "off") "
            + Cue.allCases.map { "\($0.rawValue)=\(variant($0).rawValue)" }.joined(separator: " ")
    }
}

/// The trial's choice on this device, one value in UserDefaults for the whole app; an unreadable one is the default.
struct CueTuningStore {
    static let key = "debug.cueHaptics"
    var defaults = UserDefaults.standard

    func load() -> CueTuning {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(CueTuning.self, from: $0) } ?? CueTuning()
    }

    func save(_ tuning: CueTuning) {
        if tuning == CueTuning() {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(try? JSONEncoder().encode(tuning), forKey: Self.key)
        }
    }
}
