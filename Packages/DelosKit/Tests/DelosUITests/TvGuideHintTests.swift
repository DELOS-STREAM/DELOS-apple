@testable import DelosInput
import Testing
@testable import DelosUI

@MainActor
struct TvGuideHintTests {
    private var xboxTV: TutorialDevice { TutorialDevice(tv: true, touchscreen: false, pad: .xbox, deviceBack: false) }

    @Test func guideHintNamesGuideOnTV() throws {
        let hint = try #require(FirstUseHintTexts.guideHint(.controller, xboxTV))
        #expect(hint.text == L("hint_guide_title"))
        #expect(hint.rows.map(\.text) == [L("hint_guide_pc")])
        #expect(hint.note == nil, "an Apple TV keeps no Guide, and no controller has a Back")
    }

    /// A touch or the pointer in the game does not take the hint away from a connected pad (336c9c0e5 of DELOS for Android).
    @Test(arguments: [InputKind.touch, .pointer, .keyboard]) func guideHintFollowsAConnectedPad(lastUsed: InputKind) {
        let glyphs = ControllerGlyphs()
        glyphs.debugForce(.controller)
        glyphs.note(lastUsed)
        #expect(currentTutorialInput(glyphs) != .controller)
        #expect(guideInput(glyphs) == .controller)
    }

    @Test func guideHintIsTheRemotesWhileTheRemoteIsUsed() {
        let glyphs = ControllerGlyphs()
        glyphs.debugForce(.controller)
        glyphs.debugForceRemote()
        #expect(guideInput(glyphs) == .remote)
    }

    @Test func aHandheldsBackIsGuideByATapOrByAHold() throws {
        let tap = try #require(FirstUseHintTexts.guideHint(.controller, TutorialDevice(pad: .handheld)))
        let hold = try #require(FirstUseHintTexts.guideHint(.controller, TutorialDevice(pad: .handheld, windowsBack: false)))
        #expect(tap.rows.map(\.text) == [L("hint_guide_back")] && tap.note == nil)
        #expect(hold.rows.map(\.text) == [L("hint_guide_handheld")] && hold.note == L("hint_windows_back"))
        let ps = try #require(FirstUseHintTexts.playStation(.controller, TutorialDevice(pad: .handheld)))
        #expect(ps.rows.first?.text == L("hint_ps_press_back"))
    }

    @Test func backIsAnActionOnlyOnTheHandheld() throws {
        let handheld = TutorialDevice(pad: .handheld)
        let hint = try #require(FirstUseHintTexts.guideHint(.controller, handheld))
        let television = try #require(FirstUseHintTexts.guideHint(.controller, xboxTV))
        #expect(hint.backIsAction)
        #expect(!television.backIsAction)
        #expect(FirstUseHintTexts.guideHint(.touch, handheld) == nil)
    }

    @Test func playStationHintNamesPSOnTV() throws {
        var dualSense = xboxTV
        dualSense.pad = .playStation
        let ps = L("hint_ps_ps")
        let dualSenseHint = try #require(FirstUseHintTexts.playStation(.controller, dualSense))
        let xboxHint = try #require(FirstUseHintTexts.playStation(.controller, xboxTV))
        #expect(dualSenseHint.rows.compactMap(\.result) == [ps])
        #expect(xboxHint.rows.compactMap(\.result) == [ps, L("hint_ps_touchpad"), L("hint_ps_create")])
        #expect(dualSenseHint.note == L("hint_ps_note_ps"))
        #expect(xboxHint.note == L("hint_ps_note_pad"))
    }
}
