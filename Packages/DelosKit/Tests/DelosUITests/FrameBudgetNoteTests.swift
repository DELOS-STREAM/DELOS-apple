import DelosData
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// The Settings note of a combination whose last stream on this device dropped frames, from measured streams (fake tallies;
/// Android `FrameBudgetNoteTest`).
@Suite struct FrameBudgetNoteTests {
    private let device = StreamDevice(pixelWidth: 1290, pixelHeight: 2796, maxFramesPerSecond: 120, decodable: [.h264, .hevc])
    private let store = FrameBudgetStore(suiteName: "delos.tests.\(UUID().uuidString)")

    private var supersampledTide: StreamSettings {
        var settings = StreamSettings()
        settings.fps = 60
        settings.set(.upscaler, .bool(true))
        settings.set(.upscalerMode, .text("pearl"))
        settings.set(.upscalerSupersampling, .text("2"))
        settings.set(.frameGeneration, .text("2"))
        return settings
    }

    /// A stream of `seconds` with these settings, `missed` of every 120 frames not shown in time.
    private func stream(_ settings: StreamSettings, seconds: Int, missed: Int, supersampled: Bool = true) {
        var tally = FrameBudgetTally()
        for _ in 0..<seconds {
            tally.add(settings.frameBudgetCombination, seconds: 1, expected: 120, missed: missed, supersampled: supersampled)
        }
        store.record(tally.verdicts)
    }

    private func help(_ key: SettingKey, _ settings: StreamSettings) -> String {
        var form = StreamSettingsForm(settings: settings, device: device)
        form.frameBudget = store
        return form.catalogRow(key.rawValue)?.help ?? ""
    }

    private var supersamplingNote: String { L("help_note_frame_budget_supersampling") }

    @Test func aStreamThatDroppedFramesNotesTheTideAndSupersamplingRows() {
        stream(supersampledTide, seconds: 60, missed: 12)
        #expect(help(.frameGeneration, supersampledTide).contains(supersamplingNote))
        #expect(help(.upscalerSupersampling, supersampledTide).contains(supersamplingNote))
        #expect(!help(.upscalerMode, supersampledTide).contains(supersamplingNote))
    }

    @Test func theNoteBelongsToThatCombinationOnly() {
        stream(supersampledTide, seconds: 60, missed: 12)
        var lighter = supersampledTide
        lighter.set(.upscalerSupersampling, .text("1"))
        #expect(!help(.frameGeneration, lighter).contains(supersamplingNote))
    }

    @Test func withoutSupersamplingTheNoteSuggestsTheOtherSettings() {
        var plain = supersampledTide
        plain.set(.upscaler, .bool(false))
        stream(plain, seconds: 60, missed: 12, supersampled: false)
        #expect(help(.frameGeneration, plain).contains(L("help_note_frame_budget")))
    }

    @Test func aLaterStreamThatKeptTheBudgetClearsItAShortOneDoesNot() {
        stream(supersampledTide, seconds: 60, missed: 12)
        stream(supersampledTide, seconds: 10, missed: 0)
        #expect(help(.frameGeneration, supersampledTide).contains(supersamplingNote))
        stream(supersampledTide, seconds: 60, missed: 2)
        #expect(!help(.frameGeneration, supersampledTide).contains(supersamplingNote))
    }
}
