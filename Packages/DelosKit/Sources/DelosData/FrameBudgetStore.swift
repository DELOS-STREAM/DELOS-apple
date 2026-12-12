import DelosMedia
import Foundation

/// A combination whose last measured stream on this device missed its frame budget (``FrameBudget``).
public enum FrameBudgetMiss: Sendable, Equatable {
    /// Without supersampling.
    case plain
    /// While supersampling ran.
    case supersampled
}

/// The frame budget results of this device (Android `FrameBudgetStore.kt`): all profiles and hosts share them, the budget is
/// the device's. One entry per combination that missed it; a later stream that kept the budget with it removes the entry.
/// Written at the end of a stream, read by the Settings note of the upscaler, supersampling and DELOS Tide rows.
public struct FrameBudgetStore: Sendable, Equatable {
    static let prefix = "frameBudget."

    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    /// One stream's verdicts: a miss is stored (with whether supersampling ran), a kept budget clears the combination.
    public func record(_ verdicts: [String: FrameBudgetVerdict]) {
        for (combination, verdict) in verdicts {
            if verdict.kept {
                defaults.removeObject(forKey: Self.prefix + combination)
            } else {
                defaults.set(verdict.supersampled, forKey: Self.prefix + combination)
            }
        }
    }

    /// The miss recorded for `combination`, or nil (kept, or never measured).
    public func miss(_ combination: String) -> FrameBudgetMiss? {
        guard let supersampled = defaults.object(forKey: Self.prefix + combination) as? Bool else { return nil }
        return supersampled ? .supersampled : .plain
    }

    /// The rows that carry the note (Android `BUDGET_NOTE_KEYS`): the upscaler, its supersampling and DELOS Tide.
    public static let noteKeys: Set<SettingKey> = [.upscaler, .upscalerSupersampling, .frameGeneration]

    /// The miss behind the note of row `id` for `settings` (Android `frameBudgetNote`), or nil: only the upscaler, supersampling
    /// and DELOS Tide rows carry it, and only while the device's last measured stream with exactly this combination dropped frames.
    public func note(_ id: String, settings: StreamSettings) -> FrameBudgetMiss? {
        guard let key = SettingKey(rawValue: id), Self.noteKeys.contains(key) else { return nil }
        return miss(settings.frameBudgetCombination)
    }
}

extension StreamSettings {
    /// The combination these settings stream with, as ``FrameBudget/combination(fps:upscaler:frameGeneration:)`` keys it
    /// (Android `frameBudgetCombination`).
    public var frameBudgetCombination: String {
        FrameBudget.combination(
            fps: Double(fps), upscaler: upscalerSettings, frameGeneration: FrameGenerationSettings(value: text(.frameGeneration)))
    }
}
