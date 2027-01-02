import CoreGraphics
import DelosCore
import DelosData
import SwiftUI
import Synchronization
import Testing
@testable import DelosUI

/// What DELOS Geranos tells the views that draw it, a display frame of 120 Hz at a time: every change of its picture and nothing else, while the PC
/// gets every state at the frame it always did.
@MainActor
@Suite struct GeranosRedrawTests {
    private final class Sent {
        var states: [ControllerState] = []
    }

    private final class Told: Sendable {
        let value = Mutex(false)
    }

    /// Everything the canvas draws of the controls.
    private struct Look: Equatable {
        let entered: Double, shown: [Float], spots: [GeranosSpot], on: [Bool], latched: [Bool]
        let left: GeranosStick?, right: GeranosStick?

        @MainActor init(_ controls: GeranosControls) {
            let touch = controls.touch!, all = touch.layout.controls
            entered = controls.entered
            shown = controls.shown
            spots = controls.spots
            on = all.map { touch.isDown($0.button) || $0.button == .more && touch.open || $0.button == .touchpad && touch.padHeld }
            latched = all.map { touch.isLatched($0.button) }
            (left, right) = (touch.left, touch.right)
        }
    }

    private func controls(_ layout: String, _ sent: Sent = Sent()) -> GeranosControls {
        var values = StreamSettings()
        values.set(.geranos, .bool(true))
        values.set(.geranosLayout, .text(layout))
        let controls = GeranosControls(values: values, output: GeranosOutput(send: { sent.states.append($0) }))
        // One point is one millimetre
        controls.layOut(size: CGSize(width: 140, height: 65), insets: EdgeInsets(), mmPerPoint: 1)
        return controls
    }

    private func point(_ controls: GeranosControls, _ button: GeranosButton) -> CGPoint {
        let control = controls.touch!.layout.controls.first { $0.button == button }!
        return CGPoint(x: CGFloat(control.x), y: CGFloat(control.y))
    }

    /// Whether [act] tells a view that reads the controls to draw again.
    private func tells(_ controls: GeranosControls, _ act: () -> Void) -> Bool {
        let told = Told()
        withObservationTracking {
            _ = (controls.frame, controls.places, controls.top, controls.origin, controls.settings, controls.presence)
        } onChange: {
            told.value.withLock { $0 = true }
        }
        act()
        return told.value.withLock { $0 }
    }

    private func time(_ tick: Int) -> Double { 1 + Double(tick) / 120 }

    @Test(arguments: [("gamepad", GeranosButton.y), ("action", .y), ("clean", .rt)]) func aFingerThatRestsOnAButtonIsDrawnOnce(layout: String, button: GeranosButton) {
        let sent = Sent(), controls = controls(layout, sent), at = point(controls, button)
        var drawn = tells(controls) { controls.touch(1, .began, at: at, time: 1000) } ? 1 : 0
        for tick in 1...240 {
            // A thumb never lies quite still
            let near = CGPoint(x: at.x + CGFloat(tick % 3) * 0.05, y: at.y)
            if tick % 4 == 0, tells(controls, { controls.touch(1, .moved, at: near, time: time(tick) * 1000) }) { drawn += 1 }
            if tells(controls, { #expect(controls.step(at: time(tick)), "the finger still has its deadlines") }) { drawn += 1 }
        }
        #expect(drawn == 1, "the press alone")
        #expect(sent.states.count == 1)
        #expect(tells(controls) {
            controls.touch(1, .ended, at: at, time: time(241) * 1000)
            _ = controls.step(at: time(241))
        })
    }

    @Test(arguments: ["clean", "gamepad"]) func aStickIsDrawnForEachMoveAndNotWhileItRests(layout: String) {
        let controls = controls(layout), touch = controls.touch!
        // The left one, and where there is one the right one
        let sticks = [CGPoint(x: CGFloat(touch.layout.stickX), y: CGFloat(touch.layout.stickY))]
            + (touch.layout.look ? [] : [CGPoint(x: CGFloat(touch.layout.rightX), y: CGFloat(touch.layout.rightY))])
        var tick = 0
        func rest() -> Int { (1...240).count { _ in tick += 1; return tells(controls) { _ = controls.step(at: time(tick)) } } }
        for (id, home) in sticks.enumerated() {
            #expect(tells(controls) { controls.touch(id, .began, at: home, time: time(tick) * 1000) })
            #expect(rest() == 0)
            for i in 1...5 {
                #expect(tells(controls) { controls.touch(id, .moved, at: CGPoint(x: home.x + 1 + CGFloat(i), y: home.y), time: time(tick) * 1000) })
            }
            #expect(rest() == 0, "held to the side")
        }
        #expect(tells(controls) { controls.touch(0, .ended, at: sticks[0], time: time(tick) * 1000) })
    }

    @Test func theDrawerIsDrawnWhileItOpensAndClosesAndNotBetween() {
        let controls = controls("clean"), at = point(controls, .more)
        controls.touch(1, .began, at: at, time: 1000)
        #expect(tells(controls) { controls.touch(1, .ended, at: at, time: 1000) } && controls.touch?.open == true)
        var told: [Int] = [], changed: [Int] = [], tick = 0, more = true
        while more, tick < 1000 {
            tick += 1
            let before = Look(controls)
            if tells(controls, { more = controls.step(at: time(tick)) }) { told.append(tick) }
            if Look(controls) != before { changed.append(tick) }
        }
        #expect(!more && controls.touch?.open == false)
        #expect(told == changed)
        let closes = GeranosTouch.drawerMs * 120 / 1000, opening = told.filter { $0 < closes }, closing = told.filter { $0 >= closes }
        #expect(opening.count > 10 && opening == Array(1...opening.count))
        #expect(closing.count > 10 && closing == Array(closing[0]..<closing[0] + closing.count) && closing[0] <= closes + 2, "after its four seconds")
    }

    @Test func theyAreDrawnAtEveryFrameOfTheirWayAndThenNoMore() {
        func way(_ controls: GeranosControls) -> Int {
            var frames = 0
            while frames < 1000 {
                var more = false
                let told = tells(controls) { more = controls.step(at: time(frames)) }
                #expect(told == more)
                if !more { break }
                frames += 1
            }
            return frames
        }
        let controls = controls("gamepad"), before = controls.spots
        #expect(tells(controls) { controls.makeRoom(8, least: 8, glide: true) })
        #expect(way(controls) > 10 && controls.spots != before)
        #expect(tells(controls) { controls.setGamepads(1) })
        #expect(way(controls) > 10 && controls.entered == 0)
        #expect(tells(controls) { controls.set(.geranos, .bool(true)) })
        #expect(way(controls) > 10 && controls.entered == 1)
        #expect(tells(controls) { controls.set(.geranosOpacity, .int(40)) })
    }

    @Test func aTurnOfTheCameraIsSentAndNotDrawn() {
        let sent = Sent(), controls = controls("action", sent)
        var drawn = tells(controls) { controls.touch(1, .began, at: CGPoint(x: 85, y: 20), time: 1000) } ? 1 : 0
        for tick in 1...60 {
            // Ever faster, below the stick's full turn
            if tells(controls, {
                controls.touch(1, .moved, at: CGPoint(x: 85 + CGFloat(tick * tick) * 0.004, y: 20), time: time(tick) * 1000)
                _ = controls.step(at: time(tick))
            }) { drawn += 1 }
        }
        #expect(drawn == 0)
        #expect(sent.states.count > 40)
    }

    /// Fingers on everything at once, as ``GeranosTouch`` has them without any drawing: the same states, each at its own touch or frame.
    @Test(arguments: ["clean", "action", "gamepad"]) func thePCGetsEveryStateAtItsTouchOrFrame(layout: String) {
        let sent = Sent(), controls = controls(layout, sent)
        let alone = GeranosTouch(controls.touch!.layout)
        let stick = CGPoint(x: CGFloat(alone.layout.stickX), y: CGFloat(alone.layout.stickY)), free = CGPoint(x: 85, y: 20)
        typealias Event = (ms: Int, id: Int, phase: GeranosControls.Phase, at: CGPoint)
        var events: [Event] = []
        func hold(_ id: Int, _ from: Int, _ to: Int, _ at: CGPoint, end: GeranosControls.Phase = .ended, _ way: (Int) -> CGSize = { _ in .zero }) {
            func place(_ ms: Int) -> CGPoint { CGPoint(x: at.x + way(ms - from).width, y: at.y + way(ms - from).height) }
            events.append((from, id, .began, at))
            for ms in stride(from: from + 8, to: to, by: 8) { events.append((ms, id, .moved, place(ms))) }
            events.append((to, id, end, place(to)))
        }
        // The thumb goes around, rests, and lets go; meanwhile taps, a latch, the drawer, a swipe and a lost finger
        hold(1, 1003, 3200, stick) { let t = Double(min($0, 900)) / 150; return CGSize(width: 9 * sin(t), height: 9 - 9 * cos(t)) }
        if layout == "clean" { hold(2, 1100, 1160, point(controls, .more)) }
        hold(3, 1300, 1380, point(controls, .lt))
        hold(4, 1500, 1620, point(controls, .rb))
        hold(5, 1700, 2500, point(controls, .y)) { CGSize(width: -0.02 * Double(max($0 - 300, 0)), height: 0) }
        hold(6, 2600, 2900, free) { CGSize(width: 0.1 * Double($0), height: 0.03 * Double($0)) }
        hold(7, 3000, 3040, point(controls, .x), end: .cancelled)
        hold(8, 3300, 3330, point(controls, .b))
        events.sort { $0.ms < $1.ms }

        var expected: [ControllerState] = [], held = ControllerState(), last: Double?, next = 0
        func check(_ name: String) {
            let state = GeranosControls.state(alone, playStation: false)
            if state != held {
                held = state
                expected.append(state)
            }
            #expect(sent.states.count == expected.count && sent.states.last == expected.last, "\(name)")
        }
        for tick in 0..<800 {
            // No display is quite even
            let now = time(tick) + (tick % 7 == 0 ? 0.002 : 0)
            while next < events.count, Double(events[next].ms) <= now * 1000 {
                let event = events[next], before = Look(controls), x = Float(event.at.x), y = Float(event.at.y)
                let told = tells(controls) { controls.touch(event.id, event.phase, at: event.at, time: Double(event.ms)) }
                #expect(told == (Look(controls) != before), "\(event)")
                switch event.phase {
                case .began: alone.down(event.id, x, y, now: event.ms)
                case .moved: alone.move(event.id, x, y, now: event.ms)
                case .ended, .cancelled: alone.up(event.id, now: event.ms, canceled: event.phase == .cancelled)
                }
                check("\(event)")
                next += 1
            }
            let before = Look(controls)
            var more = false
            let told = tells(controls) { more = controls.step(at: now) }
            #expect(told == (Look(controls) != before), "frame \(tick)")
            alone.tick(last.map { min(max(Float(now - $0), 0), 0.05) } ?? 0.008, now: Int(now * 1000))
            last = now
            #expect(more || !alone.busy, "frame \(tick)")
            check("frame \(tick)")
        }
        #expect(sent.states == expected && expected.count > 100 && next == events.count)
    }
}
