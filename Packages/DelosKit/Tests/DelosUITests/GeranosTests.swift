import CoreGraphics
import DelosCore
import DelosData
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI

/// The touch core of DELOS Geranos (`GeranosTouchTest` of DELOS for Android), in a game that turns 200 degrees a second at full stick with
/// a dead zone of 0.25.
@Suite struct GeranosTouchTests {
    private let action = GeranosSettings(kind: .action)

    private func with(_ change: (inout GeranosSettings) -> Void) -> GeranosSettings {
        var settings = action
        change(&settings)
        return settings
    }

    private func touch(_ settings: GeranosSettings? = nil) -> GeranosTouch {
        GeranosTouch(GeranosLayout(width: 140, height: 65, settings: settings ?? action))
    }

    private func at(_ touch: GeranosTouch, _ button: GeranosButton) -> GeranosControl { touch.layout.controls.first { $0.button == button }! }

    private func down(_ touch: GeranosTouch, _ button: GeranosButton, _ now: Int, id: Int = 1) {
        let control = at(touch, button)
        touch.down(id, control.x, control.y, now: now)
    }

    private func tap(_ touch: GeranosTouch, _ button: GeranosButton, _ now: Int, ms: Int = 60) {
        down(touch, button, now)
        touch.up(1, now: now + ms)
    }

    private func held(_ touch: GeranosTouch) -> Set<GeranosButton> { Set(GeranosButton.allCases.filter(touch.isDown)) }

    private func degrees(_ x: Float, _ y: Float, _ seconds: Float) -> Float {
        let m = hypot(x, y)
        return m <= 0.25 ? 0 : x / m * (m - 0.25) / 0.75 * 200 * seconds
    }

    /// The turn of a swipe of [mm] made in [ms] over free space.
    private func swipe(_ mm: Float, _ ms: Int, _ settings: GeranosSettings? = nil, step: Int = 8) -> Float {
        let touch = touch(settings)
        let moves = max(1, ms / step)
        var now = 0
        var turned: Float = 0
        touch.down(1, 85, 20, now: now)
        for i in 1...(moves + 480 / step) {
            now += step
            if i <= moves { touch.move(1, 85 + (mm + 0.8) * Float(i) / Float(moves), 20, now: now) }
            if i == moves { touch.up(1, now: now) }
            touch.tick(Float(step) / 1000, now: now)
            turned += degrees(touch.rightX, touch.rightY, Float(step) / 1000)
        }
        return turned
    }

    /// A finger that lands on [button], goes [mm] to the left in [ms] and lifts: what was pressed, the turn, when the button went down.
    private func trace(_ button: GeranosButton, _ mm: Float, _ ms: Int, _ settings: GeranosSettings? = nil)
        -> (seen: Set<GeranosButton>, turn: Float, first: Int?) {
        let touch = touch(settings)
        let start = at(touch, button)
        var seen: Set<GeranosButton> = []
        var turn: Float = 0
        var first: Int?
        touch.down(1, start.x, start.y, now: 0)
        for now in stride(from: 5, through: ms + 300, by: 5) {
            if now <= ms { touch.move(1, start.x - mm * Float(now) / Float(ms), start.y, now: now) }
            if now == ms { touch.up(1, now: now) }
            touch.tick(0.005, now: now)
            turn += touch.rightX
            seen.formUnion(held(touch))
            if first == nil, touch.isDown(button) { first = now }
        }
        return (seen, turn, first)
    }

    @Test func aSwipeTurnsByItsDistanceNotItsSpeed() {
        let slow = swipe(30, 900)
        #expect(abs(slow - 100) < 6)
        #expect(abs(slow - swipe(30, 500)) < 8)
        #expect(abs(slow - swipe(30, 900, step: 16)) < 8, "a 60 Hz screen turns as far")
        #expect(abs(slow / 2 - swipe(30, 900, with { $0.sensitivity = 0.5 })) < 6)
    }

    @Test func aFlickStopsSoonAfterTheFingerLifts() { #expect((15...45).contains(swipe(60, 60))) }

    @Test func aReversalForgetsWhatIsOwed() {
        var owed = OwedTurn(action)
        owed.start(0)
        owed.move(20, 0, now: 0)
        owed.move(-1, 0, now: 8)
        #expect(owed.x < 0)
    }

    @Test func aSwipeThatStartsOnAButtonOnlyTurnsTheCamera() {
        for button in [GeranosButton.a, .x, .y, .b, .rb, .lb, .lt, .rt, .up, .left] {
            for (mm, ms) in [(Float(25), 100), (25, 300), (15, 500)] {
                let trace = trace(button, mm, ms)
                #expect(trace.seen.isEmpty, "\(button) \(mm) \(ms)")
                #expect(trace.turn < -1, "\(button) \(trace.turn)")
            }
        }
    }

    @Test func aTapPressesAlsoASloppyOneAndTurnsNothing() {
        for mm in [Float(0), 1.5, 3] {
            let trace = trace(.y, mm, 70)
            #expect(trace.seen == [.y] && trace.turn == 0)
        }
    }

    @Test func aHeldButtonGoesDownAfterTheWaitAndRtAsTheMainOneAtOnce() {
        #expect(trace(.y, 0, 400).first == GeranosTouch.patienceMs)
        #expect(trace(.a, 0, 400).first == GeranosTouch.patienceMs)
        #expect(trace(.rt, 0, 400, with { $0.main = .rt }).first == 5)
    }

    @Test func aHeldButtonStaysDownWhileItsFingerTurnsTheCamera() {
        let touch = touch()
        let b = at(touch, .b)
        down(touch, .b, 0)
        touch.tick(0.008, now: 120)
        for i in 1...19 { touch.move(1, b.x - Float(i), b.y, now: 120 + i * 8) }
        touch.tick(0.008, now: 275)
        #expect(touch.isDown(.b) && touch.rightX < -0.25)
    }

    @Test func aThumbSetDownAgainWhileTurningGetsMoreTime() {
        let touch = touch()
        touch.down(1, 85, 20, now: 0)
        touch.move(1, 95, 20, now: 50)
        touch.up(1, now: 60)
        down(touch, .y, 200)
        touch.tick(0.008, now: 200 + GeranosTouch.patienceMs)
        #expect(!touch.isDown(.y))
        touch.tick(0.008, now: 200 + GeranosTouch.patienceTurningMs)
        #expect(touch.isDown(.y))
    }

    @Test func aPressLastsLongEnoughForEveryGame() {
        let touch = touch()
        tap(touch, .y, 0, ms: 20)
        touch.tick(0.008, now: 20 + GeranosTouch.minPressMs - 1)
        #expect(touch.isDown(.y))
        touch.tick(0.008, now: 20 + GeranosTouch.minPressMs)
        #expect(!touch.isDown(.y) && !touch.busy)
    }

    @Test func aTappedTriggerStaysUntilTheNextTapAndASwipeLeavesItAlone() {
        let touch = touch()
        let lt = at(touch, .lt)
        tap(touch, .lt, 0, ms: 80)
        touch.tick(0.008, now: 400)
        #expect(touch.isLatched(.lt))
        down(touch, .lt, 500)
        for i in 1...19 { touch.move(1, lt.x - Float(i), lt.y, now: 500 + i * 8) }
        touch.up(1, now: 660)
        touch.tick(0.008, now: 900)
        #expect(touch.isDown(.lt))
        tap(touch, .lt, 1000, ms: 80)
        touch.tick(0.008, now: 1300)
        #expect(!touch.isDown(.lt))
        down(touch, .lt, 2000)
        touch.tick(0.008, now: 2200)
        touch.up(1, now: 2500)
        touch.tick(0.008, now: 2700)
        #expect(!touch.isDown(.lt), "a hold does not stay")
        let plain = self.touch(with { $0.toggles = false })
        tap(plain, .lt, 0, ms: 80)
        plain.tick(0.008, now: 400)
        #expect(!plain.isDown(.lt))
    }

    @Test func theCleanLayoutShowsSevenControlsAndTheDrawer() {
        for main in [GeranosButton.a, .x, .rt] {
            let touch = touch(GeranosSettings(main: main))
            #expect(Set(touch.layout.controls.filter(touch.shown).map(\.button)) == [.a, .b, .x, .y, .lt, .rt, .more])
        }
        let touch = touch(GeranosSettings())
        tap(touch, .rb, 0)
        touch.tick(0.008, now: 61)
        #expect(held(touch).isEmpty, "a hidden button is free space")
        tap(touch, .more, 100)
        touch.tick(0.008, now: 161)
        #expect(touch.open && held(touch).isEmpty)
        tap(touch, .rb, 200)
        touch.tick(0.008, now: 261)
        #expect(touch.isDown(.rb))
        touch.tick(0.008, now: 200 + GeranosTouch.drawerMs + 1)
        #expect(!touch.open)
    }

    @Test func aPinnedButtonStaysOutAndSoDoesALatchedOne() {
        let touch = touch(GeranosSettings(pins: [.rb, .dpad]))
        #expect(touch.shown(at(touch, .rb)) && touch.shown(at(touch, .up)) && !touch.shown(at(touch, .lb)))
        tap(touch, .more, 0)
        tap(touch, .lb, 100, ms: 80)
        touch.tick(0.008, now: 9000)
        #expect(!touch.open && touch.shown(at(touch, .lb)))
    }

    @Test func theFloatingStickFollowsPastItsSlackAndRestsInItsDeadZone() {
        var stick = GeranosStick(20, 40, floating: true)
        stick.start(30, 40)
        stick.move(30.8, 40)
        #expect(stick.x == 0)
        stick.move(39, 40)
        #expect(stick.baseX == 30 && abs(stick.x - 1) < 0.001)
        stick.move(50, 40)
        #expect(abs(stick.baseX - 40) < 0.001)
        stick.end()
        #expect(stick.x == 0)
    }

    @Test func everyFingerKeepsItsOwnJob() {
        let touch = touch()
        touch.down(1, 20, 45, now: 0)
        touch.move(1, 20, 35, now: 8)
        down(touch, .y, 8, id: 2)
        touch.down(3, 85, 15, now: 8)
        touch.move(3, 95, 15, now: 16)
        touch.tick(0.008, now: 20)
        #expect(touch.left.y < -0.9 && touch.rightX > 0.25)
        touch.tick(0.008, now: 8 + GeranosTouch.patienceMs)
        #expect(touch.isDown(.y))
        touch.reset()
        #expect(held(touch).isEmpty && !touch.busy && touch.left.y == 0)
    }

    @Test func aHeldControlKeepsItsFingerWhereverItGoes() {
        let settings = GeranosSettings(kind: .gamepad), touch = GeranosTouch(GeranosLayout(width: 140, height: 75, settings: settings)), lt = at(touch, .lt)
        touch.down(1, lt.x, lt.y, now: 0)
        touch.down(2, touch.layout.stickX + 5, touch.layout.stickY, now: 0)
        let next = GeranosLayout(width: 140, height: 75, settings: settings, room: GeranosRoom(want: 6, least: 6))
        touch.move(to: next)
        #expect(at(touch, .lt).y > lt.y)
        touch.tick(0.1, now: 500)
        touch.move(1, lt.x + 0.5, lt.y, now: 510)
        #expect(touch.isDown(.lt) && touch.left.x > 0)
        touch.up(1, now: 600)
        touch.tick(0.1, now: 700)
        #expect(!touch.isDown(.lt))
        // The next finger finds it at its new place
        down(touch, .lt, 800, id: 3)
        #expect(touch.isDown(.lt))
    }

    /// A PlayStation's touchpad on its button.
    private func pad() -> (GeranosTouch, GeranosControl) {
        let touch = touch(with { $0.touchpad = true })
        return (touch, at(touch, .touchpad))
    }

    @Test func aTapOnTheTouchpadClicksWhereItWas() {
        let (touch, pad) = pad()
        touch.down(1, pad.x + pad.radius / 2, pad.y, now: 0)
        #expect(touch.padHeld && abs(touch.padX - 0.75) < 0.01 && touch.padY == 0.5 && !touch.isDown(.touchpad), "the finger first")
        touch.up(1, now: 100)
        #expect(touch.isDown(.touchpad) && touch.padHeld, "the click while the finger is still there")
        touch.tick(0.008, now: 100 + GeranosTouch.minPressMs)
        #expect(!touch.isDown(.touchpad) && !touch.padHeld)
    }

    @Test func aFingerThatRestsHoldsTheClickAndASwipeNeverClicks() {
        let (touch, pad) = pad()
        touch.down(1, pad.x, pad.y, now: 0)
        touch.tick(0.008, now: GeranosTouch.padTapMs - 1)
        #expect(!touch.isDown(.touchpad))
        touch.tick(0.008, now: GeranosTouch.padTapMs)
        #expect(touch.isDown(.touchpad))
        touch.move(1, pad.x - 20, pad.y, now: 300)
        #expect(touch.isDown(.touchpad) && touch.padX == 0, "held while it moves, never past the pad's edge")
        touch.up(1, now: 400)
        touch.tick(0.008, now: 500)
        #expect(!touch.isDown(.touchpad) && !touch.padHeld)
        touch.down(1, pad.x, pad.y, now: 1000)
        touch.move(1, pad.x + 2.5, pad.y, now: 1050)
        touch.move(1, pad.x, pad.y, now: 1090)
        touch.tick(0.008, now: 1400)
        #expect(!touch.isDown(.touchpad))
        touch.up(1, now: 1410)
        #expect(!touch.isDown(.touchpad) && !touch.padHeld)
    }

    @Test func thePadHasOneFingerAndALostOneClicksNothing() {
        let (touch, pad) = pad()
        touch.down(1, pad.x, pad.y, now: 0)
        touch.down(2, pad.x + 3, pad.y, now: 10)
        #expect(touch.padX == 0.5)
        touch.up(2, now: 20)
        #expect(touch.padHeld && !touch.isDown(.touchpad))
        // A layout that moves meanwhile does not move the finger over the pad
        var settings = action
        settings.touchpad = true
        touch.move(to: GeranosLayout(width: 140, height: 75, settings: settings, room: GeranosRoom(want: 8, least: 8)))
        touch.move(1, pad.x, pad.y, now: 30)
        #expect(touch.padX == 0.5 && touch.padY == 0.5)
        touch.up(1, now: 40, canceled: true)
        #expect(!touch.isDown(.touchpad) && !touch.padHeld)
    }

    @Test func aRestingThumbKeepsItsButtonWhenTheLayoutShrinksUnderIt() {
        var settings = GeranosSettings(kind: .gamepad)
        let touch = touch(settings), a = at(touch, .a)
        down(touch, .a, 0)
        touch.tick(0.008, now: 1)
        settings.size = 0.8
        let small = GeranosLayout(width: 140, height: 65, settings: settings)
        #expect(small.at(a.x, a.y, shown: touch.shown)?.button == .x, "the thumb now rests on another button")
        touch.move(to: small)
        touch.move(1, a.x + 0.3, a.y - 0.3, now: 100)
        touch.tick(0.008, now: 200)
        #expect(held(touch) == [.a])
        // Once it moves by itself it slides as ever
        let y = at(touch, .y)
        touch.move(1, y.x, y.y, now: 300)
        touch.tick(0.008, now: 400)
        #expect(held(touch) == [.y])
        touch.up(1, now: 500)
        touch.tick(0.008, now: 600)
        #expect(held(touch).isEmpty)
    }

    @Test func aCancelledFingerPressesNothing() {
        let touch = touch()
        down(touch, .y, 0)
        touch.up(1, now: 50, canceled: true)
        touch.tick(0.008, now: 60)
        #expect(held(touch).isEmpty)
    }

    @Test func theMouseGetsTheWayOfTheFingerAndTheStickNothing() {
        let touch = touch(with { $0.camera = .mouse; $0.sensitivity = 2; $0.invert = true })
        touch.down(1, 85, 20, now: 0)
        touch.move(1, 95.8, 20, now: 8)
        touch.move(1, 95.8, 25, now: 16)
        touch.tick(0.008, now: 16)
        #expect(abs(touch.mouseX - 20) < 0.01 && abs(touch.mouseY + 10) < 0.01 && touch.rightX == 0)
    }

    @Test func onTheGamepadLayoutAFingerSlidesBetweenFaceButtonsAndTheRightStickIsReal() {
        let touch = touch(GeranosSettings(kind: .gamepad))
        down(touch, .x, 0)
        touch.tick(0.008, now: 1)
        #expect(touch.isDown(.x), "no wait without a camera area")
        let a = at(touch, .a)
        touch.move(1, a.x, a.y, now: 200)
        touch.tick(0.008, now: 200)
        #expect(held(touch) == [.a])
        touch.down(2, touch.layout.rightX, touch.layout.rightY, now: 200)
        touch.move(2, touch.layout.rightX + 8, touch.layout.rightY, now: 210)
        #expect(abs(touch.rightX - 1) < 0.001)
    }

    @Test func nothingOverlapsOrLeavesTheScreenOnAnyShape() {
        for (w, h) in [(Float(100), Float(50)), (118, 60), (132, 61), (140, 65), (155, 87), (197, 148), (262, 197)] {
            for kind in GeranosKind.allCases { for main in [GeranosButton.a, .x, .rt] { for size in [Float(0.8), 1, 1.3, 1.6, 1.9, 2.2] {
                let name = "\(kind) \(main) \(w)x\(h) \(size)"
                let layout = GeranosLayout(width: w, height: h, settings: GeranosSettings(kind: kind, main: main, size: size, touchpad: true))
                let controls = layout.controls
                let expected = Set(GeranosButton.allCases).subtracting(kind == .clean ? [] : [.more])
                #expect(Set(controls.map(\.button)) == expected && controls.count == expected.count, "\(name)")
                for c in controls {
                    #expect(hypot(c.x - layout.stickX, c.y - layout.stickY) >= c.radius + 10 * layout.scale - 0.2, "\(name) \(c.button) over the stick")
                    if !layout.look {
                        #expect(hypot(c.x - layout.rightX, c.y - layout.rightY) >= c.radius + 10 * layout.scale - 0.2, "\(name) \(c.button) over the right stick")
                    }
                    #expect(c.x - c.radius >= 0 && c.x + c.radius <= w && c.y - c.radius >= 0 && c.y + c.radius <= h, "\(name) \(c.button)")
                    for o in controls where o.button != c.button {
                        #expect(hypot(c.x - o.x, c.y - o.y) >= c.radius + o.radius - 0.2, "\(name) \(c.button) \(o.button)")
                    }
                }
            } } }
        }
    }
}

/// What the settings of DELOS Geranos read as, and which rows show with it (`GeranosPrefsTest` of DELOS for Android).
@Suite struct GeranosPrefsTests {
    private func settings(_ values: [SettingKey: StoredSetting]) -> StreamSettings {
        var settings = StreamSettings()
        for (key, value) in values { settings.set(key, value) }
        return settings
    }

    @Test func nothingStoredIsTheDefault() { #expect(GeranosPrefs.read(StreamSettings()) == GeranosSettings()) }

    @Test func everyChoiceIsRead() {
        let read = GeranosPrefs.read(settings([
            .geranosLayout: .text("gamepad"), .geranosMain: .text("rt"), .geranosCamera: .text("mouse"), .geranosPins: .text("both"),
            .geranosSensitivity: .int(250), .geranosSize: .int(80), .geranosDeadZone: .int(40), .geranosInvert: .bool(true), .geranosToggles: .bool(false),
        ]))
        #expect(read == GeranosSettings(
            kind: .gamepad, camera: .mouse, main: .rt, pins: [.lb, .rb, .dpad], sensitivity: 2.5, invert: true, size: 0.8, floor: 0.4, toggles: false))
    }

    @Test func offOnlyItsSwitchShows() {
        let phone = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [], touchscreen: true, haptics: true)
        let own = Set(GeranosPrefs.keys.map(\.rawValue) + [GeranosPrefs.feelRow, GeranosPrefs.strengthRow, StreamSettingsForm.oscPreview])
        func rows(_ values: [SettingKey: StoredSetting]) -> [String] {
            StreamSettingsForm(settings: settings(values), device: phone).rows(.controls).groupedBySection().map(\.id).filter(own.contains)
        }
        #expect(rows([:]) == ["checkbox_geranos"])
        // The usual ones, then the advanced
        let advanced = [SettingKey.geranosDeadZone.rawValue, GeranosPrefs.feelRow, GeranosPrefs.strengthRow]
        #expect(rows([.geranos: .bool(true)]) == GeranosPrefs.keys.map(\.rawValue).filter { !advanced.contains($0) } + [StreamSettingsForm.oscPreview] + advanced)
        #expect(!rows([.geranos: .bool(true), .geranosRumble: .bool(false)]).contains(GeranosPrefs.feelRow))
    }

    /// Rumble feel and Device rumble strength are the vibration section's own settings in a second place.
    @Test func theVibrationRowsChangeTheSameSettings() throws {
        let phone = StreamDevice(pixelWidth: 2796, pixelHeight: 1290, maxFramesPerSecond: 120, decodable: [], touchscreen: true, haptics: true)
        var form = StreamSettingsForm(settings: settings([.geranos: .bool(true)]), device: phone)
        func row(_ id: String) -> SettingRow? { form.rows(.controls).first { $0.id == id } }
        form.pick(GeranosPrefs.feelRow, option: 1)
        form.slide(GeranosPrefs.strengthRow, to: 150)
        form.step(GeranosPrefs.strengthRow, by: 1)
        #expect(form.settings.rumble.profile == RumblePreset.allCases[1] && form.settings.rumble.deviceStrength == 151)
        #expect(row(GeranosPrefs.strengthRow)?.value == row(StreamSettingsForm.rumbleStrength)?.value && row(GeranosPrefs.feelRow)?.value == row(StreamSettingsForm.rumbleFeel)?.value)
        #expect(row(GeranosPrefs.strengthRow)?.enabled == true, "also where a gamepad's rumble does not play here")
        form.settings.rumble.enabled = false
        #expect(row(GeranosPrefs.strengthRow)?.enabled == false && row(SettingKey.geranosRumble.rawValue)?.enabled == false)
        let pad = StreamSettingsForm(settings: form.settings, device: StreamDevice(pixelWidth: 2752, pixelHeight: 2064, maxFramesPerSecond: 120, decodable: [], touchscreen: true))
        #expect(!pad.rows(.controls).contains { GeranosPrefs.vibrates($0.id) }, "an iPad has no motor")
    }

    @Test func aRowShowsOnlyWhereItDoesSomething() {
        let on = StoredSetting.bool(true)
        #expect(!GeranosPrefs.shows("list_geranos_pins", settings([.geranos: on, .geranosLayout: .text("action")])))
        #expect(!GeranosPrefs.shows("list_geranos_camera", settings([.geranos: on, .geranosLayout: .text("gamepad")])))
        #expect(!GeranosPrefs.shows("seekbar_geranos_dead_zone", settings([.geranos: on, .geranosCamera: .text("mouse")])))
        #expect(GeranosPrefs.shows("seekbar_geranos_scale", settings([.geranos: on, .geranosLayout: .text("gamepad")])))
    }
}

/// The overlay between the touches and the PC: what is sent, and what lets everything go.
@MainActor
@Suite struct GeranosControlsTests {
    private final class Sent {
        var states: [ControllerState] = []
        var mouse: [(Int16, Int16)] = []
        var ticks = 0
    }

    private func controls(_ sent: Sent, _ change: [SettingKey: StoredSetting] = [:], playStation: Bool = false, console: Bool = false) -> GeranosControls {
        var values = StreamSettings()
        values.set(.geranos, .bool(true))
        for (key, value) in change { values.set(key, value) }
        let controls = GeranosControls(values: values, playStation: playStation, console: console, output: GeranosOutput(
            send: { sent.states.append($0) }, mouse: { sent.mouse.append(($0, $1)) }, tick: { sent.ticks += 1 }))
        // One point is one millimetre
        controls.layOut(size: CGSize(width: 150, height: 65), insets: EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 0), mmPerPoint: 1)
        return controls
    }

    private func point(_ controls: GeranosControls, _ button: GeranosButton) -> CGPoint {
        let control = controls.touch!.layout.controls.first { $0.button == button }!
        return CGPoint(x: CGFloat(control.x) + 10, y: CGFloat(control.y))
    }

    @Test func aTapPressesTheButtonBesideTheCutoutAndLetsItGo() {
        let sent = Sent(), controls = controls(sent)
        #expect(controls.touch(1, .began, at: point(controls, .y), time: 1000))
        controls.touch(1, .ended, at: point(controls, .y), time: 1050)
        #expect(sent.states.map(\.buttons) == [.y] && sent.ticks == 1)
        _ = controls.step(at: 1.2)
        #expect(sent.states.last == ControllerState())
    }

    /// Switched off or with a controller they stay laid out, but nothing keeps clear of controls nobody sees.
    @Test func onlyShownControlsTakeRoom() {
        let controls = controls(Sent())
        #expect(!controls.places.isEmpty && controls.shownPlaces == controls.places)
        controls.set(.geranos, .bool(false))
        #expect(!controls.places.isEmpty && controls.shownPlaces.isEmpty)
        controls.set(.geranos, .bool(true))
        #expect(controls.shownPlaces == controls.places)
        let off = GeranosControls(values: StreamSettings())
        off.layOut(size: CGSize(width: 150, height: 65), insets: EdgeInsets(), mmPerPoint: 1)
        #expect(!off.places.isEmpty && off.shownPlaces.isEmpty)
        let padded = self.controls(Sent())
        padded.setGamepads(1)
        #expect(padded.shownPlaces.isEmpty)
    }

    @Test func onlyTheSideOfTheCutoutIsLeftFree() {
        let safe = EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        func cutout(_ left: Bool, _ right: Bool, _ frame: CGRect) -> EdgeInsets {
            GeranosCanvas.cutout(safe, islandLeft: left, islandRight: right, frame: frame, window: 932)
        }
        let whole = CGRect(x: 0, y: 0, width: 932, height: 430), beside = CGRect(x: 59, y: 0, width: 814, height: 430)
        #expect(cutout(true, false, whole) == EdgeInsets(top: 0, leading: 59, bottom: 0, trailing: 0))
        #expect(cutout(false, true, whole) == EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 59))
        #expect(cutout(true, false, beside) == EdgeInsets(), "the picture already keeps beside it")
        #expect(cutout(false, false, whole) == EdgeInsets())
    }

    @Test func theMenuLetsEverythingGoAndTheFingerIsForgotten() {
        let sent = Sent(), controls = controls(sent)
        controls.touch(1, .began, at: CGPoint(x: 40, y: 45), time: 1000)
        controls.touch(1, .moved, at: CGPoint(x: 40, y: 35), time: 1010)
        #expect((sent.states.last?.leftStickY ?? 0) > 30000, "up is positive")
        controls.release()
        #expect(sent.states.last == ControllerState())
        #expect(!controls.touch(1, .moved, at: CGPoint(x: 40, y: 30), time: 1020))
    }

    /// A finger that begins the menu's swipe moves nothing, whatever comes of it; every other one is the controls'.
    @Test func aFingerInTheFreeMiddleIsTheMenusAndEveryOtherOneIsTheirs() {
        let sent = Sent(), controls = controls(sent)
        #expect(controls.beginsMenuSwipe(1, at: CGPoint(x: 70, y: 62)) == true)
        #expect(controls.touch(1, .began, at: CGPoint(x: 70, y: 62), time: 0) && controls.touch(1, .moved, at: CGPoint(x: 90, y: 62), time: 20))
        controls.touch(1, .ended, at: CGPoint(x: 90, y: 62), time: 40)
        #expect(sent.states.isEmpty && !controls.touch!.busy)
        #expect(controls.beginsMenuSwipe(1, at: CGPoint(x: 30, y: 62)) == false, "the stick's")
        controls.touch(1, .began, at: CGPoint(x: 30, y: 62), time: 100)
        controls.touch(1, .moved, at: CGPoint(x: 30, y: 40), time: 120)
        #expect((sent.states.last?.leftStickY ?? 0) > 0)
        controls.setGamepads(1)
        #expect(controls.beginsMenuSwipe(1, at: CGPoint(x: 70, y: 62)) == nil, "hidden: the picture's own rule")
    }

    @Test func theUpperRowMakesRoomAtOnceAndNothingHeldIsLetGo() {
        let sent = Sent(), controls = controls(sent, [.geranosLayout: .text("gamepad")]), before = controls.places, drawn = controls.spots
        controls.touch(1, .began, at: point(controls, .lt), time: 1000)
        #expect(sent.states.last?.leftTrigger == 0xFF)
        controls.makeRoom(8, least: 8, glide: true)
        #expect(controls.places.map(\.minY).min()! >= 7.99 && controls.spots == drawn, "the new places at once, drawn on the way")
        for i in 1...40 { _ = controls.step(at: 1 + Double(i) / 60) }
        #expect(controls.spots != drawn && sent.states.allSatisfy { $0.leftTrigger == 0xFF }, "held across the change")
        controls.touch(1, .ended, at: point(controls, .lt), time: 2000)
        _ = controls.step(at: 2.2)
        #expect(sent.states.last == ControllerState())
        controls.makeRoom(0, least: 0, glide: false)
        #expect(controls.places == before && controls.spots == drawn, "back where they were")
    }

    @Test func aGamepadHidesThemUntilTheMenuBringsThemUp() {
        let sent = Sent(), controls = controls(sent)
        controls.setGamepads(1)
        #expect(!controls.visible && !controls.touch(1, .began, at: point(controls, .a), time: 0))
        controls.set(.geranos, .bool(true))
        #expect(controls.visible)
        controls.set(.geranos, .bool(false))
        #expect(!controls.visible)
    }

    /// Debug info opens the preview whatever the profile's switch says (`OscPreviewControls`).
    @Test func thePreviewShowsThemAlsoWhereTheyAreOff() {
        #expect(!StreamSettings().bool(.geranos))
        #expect(GeranosControls(values: OnScreenControlsPreview.shown(StreamSettings())).visible)
    }

    @Test func aConsoleGetsTheStickAndCreate() {
        let sent = Sent(), controls = controls(sent, [.geranosCamera: .text("mouse"), .geranosLayout: .text("action")], playStation: true)
        #expect(controls.settings.camera == .stick && controls.settings.touchpad)
        controls.touch(1, .began, at: point(controls, .back), time: 0)
        #expect(sent.states.last?.buttons == .misc)
    }

    /// An XBOX has no mouse either, and no touchpad: the camera turns whatever the profile or an older version says.
    @Test func anotherConsoleGetsTheStickAlone() {
        let sent = Sent(), controls = controls(sent, [.geranosCamera: .text("mouse"), .geranosLayout: .text("action")], console: true)
        #expect(controls.settings.camera == .stick && !controls.settings.touchpad)
        controls.set(.geranosSize, .int(110))
        #expect(controls.settings.camera == .stick)
        controls.touch(1, .began, at: point(controls, .back), time: 0)
        #expect(sent.states.last?.buttons == .back)
    }

    @Test func theTouchpadsFingerIsThereBeforeItsClickAndLeavesAfterIt() {
        var order: [String] = []
        let sent = Sent(), controls = controls(sent, [.geranosLayout: .text("action")], playStation: true)
        controls.output.touchpad = { type, _, _ in order.append("\(type)") }
        controls.output.send = { order.append($0.buttons == .touchpad ? "click" : "free") }
        let at = point(controls, .touchpad)
        controls.touch(1, .began, at: at, time: 1000)
        controls.touch(1, .moved, at: CGPoint(x: at.x + 1, y: at.y), time: 1020)
        controls.touch(1, .ended, at: CGPoint(x: at.x + 1, y: at.y), time: 1050)
        _ = controls.step(at: 1.2)
        #expect(order == ["down", "move", "click", "free", "up"])
    }

    @Test func theMouseCameraSendsWholeCountsAndKeepsTheRest() {
        let sent = Sent(), controls = controls(sent, [.geranosCamera: .text("mouse"), .geranosLayout: .text("action")])
        controls.touch(1, .began, at: CGPoint(x: 95, y: 20), time: 0)
        for i in 1...20 { controls.touch(1, .moved, at: CGPoint(x: 95 + Double(i) * 0.55, y: 20), time: Double(i) * 8) }
        // 11 mm less the 0.8 mm before it turns, 12 counts a mm
        #expect((121...123).contains(sent.mouse.map { Int($0.0) }.reduce(0, +)) && sent.states.isEmpty)
    }
}
