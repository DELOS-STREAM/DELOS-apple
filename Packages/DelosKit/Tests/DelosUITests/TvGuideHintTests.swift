import Testing
@testable import DelosUI

@MainActor
struct TvGuideHintTests {
    private var xboxTV: TutorialDevice { TutorialDevice(tv: true, touchscreen: false, pad: .xbox, deviceBack: false) }

    @Test func firstStreamMenuNamesGuideOnTV() throws {
        let hint = try #require(FirstUseHintTexts.streamMenu(.controller, xboxTV, verdict: nil))
        #expect(hint.text == L("hint_guide_title"))
        #expect(hint.rows.map(\.text) == [L("hint_guide_pc")])
        #expect(hint.note == L("hint_guide_note_tv"))
    }

    @Test func tvNoteIsOnlyOnTV() throws {
        var device = xboxTV
        device.tv = false
        let hint = try #require(FirstUseHintTexts.streamMenu(.controller, device, verdict: nil))
        #expect(hint.note == nil)
    }

    @Test func playStationHintNamesPSOnTV() throws {
        var dualSense = xboxTV
        dualSense.pad = .playStation
        let ps = L("hint_ps_ps")
        let dualSenseHint = try #require(FirstUseHintTexts.playStation(.controller, dualSense))
        let xboxHint = try #require(FirstUseHintTexts.playStation(.controller, xboxTV))
        #expect(dualSenseHint.rows.compactMap(\.result) == [ps])
        #expect(xboxHint.rows.compactMap(\.result) == [ps, L("hint_ps_touchpad"), L("hint_ps_create")])
        #expect(dualSenseHint.note == L("hint_ps_note_tv"))
        #expect(xboxHint.note == L("hint_ps_note_tv"))
    }
}
