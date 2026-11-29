import DelosData
import DelosMedia
import Observation

@MainActor
@Observable
final class StreamFrameGeneration {
    @ObservationIgnored private let renderer: (any VideoRenderer)?
    private(set) var settings: FrameGenerationSettings

    init(renderer: (any VideoRenderer)? = nil) {
        self.renderer = renderer
        settings = renderer?.frameGenerationSettings ?? FrameGenerationSettings()
    }

    var available: Bool { renderer?.supportsFrameGeneration == true }
    var help: String { available ? L("stream_help_frame_generation") : L("frame_generation_unavailable_metal") }
    var pill: String { settings.enabled ? "\(settings.multiplier)×" : L("common_off") }

    func set(enabled: Bool) {
        guard available else { return }
        settings.enabled = enabled
        renderer?.setFrameGeneration(settings)
    }

    func set(multiplier: Int) {
        guard available else { return }
        settings.multiplier = min(max(multiplier, 2), 4)
        renderer?.setFrameGeneration(settings)
    }

    var saveValues: [SettingKey: StoredSetting] { [.frameGeneration: .text(settings.storedValue)] }
}

extension StreamController {
    var frameGenerationRows: [StreamMenuRow] {
        let tide = frameGeneration
        let multipliers = [L("frame_generation_2x"), L("frame_generation_3x"), L("frame_generation_4x")]
        let index = tide.settings.multiplier - 2
        func change(_ multiplier: Int) {
            tide.set(multiplier: multiplier)
            frameGenerationChanged()
        }
        return [
            StreamMenuRow(
                id: MenuRowID.frameGenerationEnabled.rawValue, icon: Symbols.frameGeneration, label: L("stream_menu_row_enabled"),
                value: .toggle(tide.settings.enabled), enabled: tide.available, help: tide.help,
                activate: { tide.set(enabled: !tide.settings.enabled); self.frameGenerationChanged() }),
            StreamMenuRow(
                id: MenuRowID.frameGenerationMultiplier.rawValue, icon: Symbols.highQuality, label: L("stream_menu_row_multiplier"),
                value: .choice(label: multipliers[index], options: multipliers, selected: index),
                enabled: tide.available, help: tide.available ? L("stream_help_multiplier") : tide.help,
                activate: { change(2 + (index + 1) % 3) }, set: { change($0 + 2) },
                step: { change(2 + ((index + $0) % 3 + 3) % 3) })
        ]
    }
}
