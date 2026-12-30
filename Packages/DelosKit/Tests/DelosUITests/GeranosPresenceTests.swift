import DelosCore
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// When DELOS Geranos is over a stream: its switch, a gamepad that comes and goes, and the stream menu (`GeranosPresenceTest` of DELOS for Android).
@MainActor
@Suite struct GeranosPresenceTests {
    private func presence(_ on: Bool = true, only: Bool = true, _ gamepads: Int) -> GeranosPresence { GeranosPresence(on: on, onlyWithout: only, gamepads: gamepads) }

    @Test func theStartIsWhatTheSwitchesAndTheGamepadsSay() {
        for on in [false, true] { for only in [false, true] { for gamepads in 0...2 {
            #expect(presence(on, only: only, gamepads).shown == (on && !(only && gamepads > 0)), "\(on) \(only) \(gamepads)")
        } } }
    }

    @Test func aGamepadTakesThemAwayAtOnceAndTheLastOneBringsThemBackOnceItStaysAway() {
        var it = presence(true, 0)
        #expect(!it.seen(1) && !it.shown)
        #expect(!it.seen(2) && it.seen(1))
        it.settled()
        #expect(!it.shown, "one is still there")
        #expect(it.seen(0) && !it.shown, "not yet")
        it.settled()
        #expect(it.shown)
    }

    @Test func aGamepadThatIsBackInTimeChangesNothing() {
        var it = presence(true, 1)
        it.choose(true)
        #expect(it.seen(0) && !it.seen(1))
        it.settled()
        #expect(it.shown, "the menu's choice too")
        var hidden = presence(true, 1)
        _ = hidden.seen(0)
        _ = hidden.seen(1)
        hidden.settled()
        #expect(!hidden.shown)
    }

    @Test func offTheyNeverComeAndBesideAGamepadTheyStayWhereThePlayerWantsThat() {
        var off = presence(false, 1)
        _ = off.seen(0)
        off.settled()
        #expect(!off.shown)
        var always = presence(true, only: false, 0)
        _ = always.seen(1)
        #expect(always.shown)
        always.onlyWithout = true
        #expect(!always.shown, "at once")
        always.onlyWithout = false
        #expect(always.shown)
    }

    @Test(arguments: [0, 2]) func theMenuShowsThemBesideAGamepadUntilOneComesOrGoes(next: Int) {
        var it = presence(true, 1)
        it.choose(true)
        #expect(it.shown)
        if it.seen(next) { it.settled() }
        #expect(it.shown == (next == 0))
    }

    @Test func hidingThemAgainBesideAGamepadLeavesTheSwitchAsItWas() {
        var on = presence(true, 1)
        on.choose(true)
        on.choose(false)
        #expect(on.on && !on.shown)
        _ = on.seen(0)
        on.settled()
        #expect(on.shown, "they still come without the gamepad")
        var off = presence(false, 1)
        off.choose(true)
        #expect(off.on && off.shown)
        off.choose(false)
        #expect(!off.on && !off.shown)
    }

    @Test func theMenusSwitchIsTheSettingWhereNoGamepadDecides() {
        var it = presence(false, 0)
        it.choose(true)
        #expect(it.on && it.shown)
        it.choose(false)
        #expect(!it.on && !it.shown)
        // Turned on beside a gamepad they stay on for good
        var beside = presence(false, 1)
        beside.choose(true)
        _ = beside.seen(2)
        #expect(beside.on && !beside.shown)
    }

    // MARK: Over a stream (`GeranosOnStreamTest`)

    private final class Log { var lines: [String] = [] }

    private func controls(gamepads: Int = 0, settle: Duration = .milliseconds(40), _ log: Log = Log()) -> GeranosControls {
        var values = StreamSettings()
        values.set(.geranos, .bool(true))
        let controls = GeranosControls(values: values, gamepads: gamepads, settle: settle, output: GeranosOutput(send: { log.lines.append($0 == ControllerState() ? "let go" : "held") }))
        controls.layOut(size: CGSize(width: 150, height: 65), insets: EdgeInsets(), mmPerPoint: 1)
        controls.moved = { [unowned controls] in log.lines.append(controls.visible ? "came" : "left") }
        return controls
    }

    @Test func theyLetGoFirstLeaveGrowBackInAfterAWhileAndTakeNoFingerOnTheWayOut() async throws {
        let log = Log(), it = controls(log)
        #expect(it.entered == 1, "at the start without a motion")
        let a = try #require(it.touch?.layout.controls.first { $0.button == .y }), at = CGPoint(x: CGFloat(a.x), y: CGFloat(a.y))
        it.touch(1, .began, at: at, time: 1000)
        _ = it.step(at: 1.2)
        it.setGamepads(1)
        #expect(log.lines == ["held", "let go", "left"], "let go as player 1")
        #expect(it.entered == 1 && it.shownPlaces.isEmpty && !it.touch(2, .began, at: at, time: 1010))
        for i in 1...40 { _ = it.step(at: 1.3 + Double(i) / 60) }
        #expect(it.entered == 0)
        it.setGamepads(0)
        #expect(!it.visible)
        for _ in 0..<200 where !it.visible { try await Task.sleep(for: .milliseconds(10)) }
        #expect(it.visible && it.entered < 1 && log.lines.last == "came")
        for i in 1...40 { _ = it.step(at: 3 + Double(i) / 60) }
        #expect(it.entered == 1)
        it.still = true
        it.setGamepads(1)
        #expect(it.entered == 0, "reduced motion")
    }

    @Test func theMenusSwitchIsStoredOnlyWhereItIsASetting() {
        let it = controls(gamepads: 1)
        #expect(!it.set(.geranos, .bool(true)) && it.visible, "shown for now")
        #expect(!it.set(.geranos, .bool(false)) && !it.visible && it.values.bool(.geranos))
        #expect(it.set(.geranosOnlyWithout, .bool(false)) && it.visible, "beside the gamepad")
        #expect(it.set(.geranos, .bool(false)) && !it.visible && !it.values.bool(.geranos))
        #expect(it.set(.geranosSize, .int(90)) && it.settings.size == 0.9)
    }
}
