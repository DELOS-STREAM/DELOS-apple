import Foundation

/// Finger distance as owed turn, in seconds of full stick (`OwedTurn` of DELOS for Android): a swipe adds to the balance and the
/// right stick pays it down, so the camera turns by how far the finger went, not by how fast.
struct OwedTurn {
    private let settings: GeranosSettings
    private(set) var x: Float = 0
    private(set) var y: Float = 0
    private var down = false
    private var movedAt = GeranosTouch.longAgo
    private var travelled: Float = 0
    private var travelledAt = GeranosTouch.longAgo
    /// The stick after ``tick(_:now:)``.
    private(set) var stickX: Float = 0
    private(set) var stickY: Float = 0

    /// 60 mm of swipe are one second of full stick.
    static let gain: Float = 1 / 60
    static let vertical: Float = 0.5
    static let pay: Float = 0.05
    static let capStill: Float = 0.06
    static let capLifted: Float = 0.10
    static let stillMs = 40
    static let stillMm: Float = 0.3

    init(_ settings: GeranosSettings) { self.settings = settings }

    var idle: Bool { stickX == 0 && stickY == 0 && x == 0 && y == 0 }

    mutating func start(_ now: Int) {
        down = true
        movedAt = now
    }

    mutating func move(_ dx: Float, _ dy: Float, now: Int) {
        let ox = dx * Self.gain * settings.sensitivity
        let oy = dy * Self.gain * settings.sensitivity * Self.vertical * (settings.invert ? -1 : 1)
        // A reversal starts at once: what is still owed the other way is forgotten
        if ox * x < 0 { x = 0 }
        if oy * y < 0 { y = 0 }
        x += ox
        y += oy
        travelled = (now - travelledAt < Self.stillMs ? travelled : 0) + hypot(dx, dy)
        travelledAt = now
        if travelled > Self.stillMm { movedAt = now }
    }

    mutating func end() { down = false }

    mutating func clear() {
        x = 0
        y = 0
        stickX = 0
        stickY = 0
        down = false
    }

    /// Sets the stick for the next [seconds] and takes what it turns off the balance.
    mutating func tick(_ seconds: Float, now: Int) {
        let cap = !down ? Self.capLifted : now - movedAt > Self.stillMs ? Self.capStill : settings.carry
        let owed = hypot(x, y)
        if owed > cap {
            x *= cap / owed
            y *= cap / owed
        }
        var dx = x / Self.pay
        var dy = y / Self.pay
        let wanted = hypot(dx, dy)
        if wanted < 0.004 {
            x = 0
            y = 0
            stickX = 0
            stickY = 0
            return
        }
        if wanted > 1 {
            dx /= wanted
            dy /= wanted
            x -= Self.sign(dx) * min(abs(x), abs(dx) * seconds)
            y -= Self.sign(dy) * min(abs(y), abs(dy) * seconds)
        } else {
            let part = min(1, seconds / Self.pay)
            x -= x * part
            y -= y * part
        }
        let m = min(1, wanted)
        let out = settings.floor + (1 - settings.floor) * m
        stickX = dx / m * out
        stickY = dy / m * out
    }

    private static func sign(_ value: Float) -> Float { value > 0 ? 1 : value < 0 ? -1 : 0 }
}

/// An on-screen stick, lengths in mm (`GeranosStick`): [floating] ones appear under the thumb and follow it lazily, fixed ones
/// stay at their home.
struct GeranosStick: Equatable {
    private var homeX: Float
    private var homeY: Float
    private let floating: Bool
    private(set) var baseX: Float
    private(set) var baseY: Float
    private(set) var held = false
    private(set) var x: Float = 0
    private(set) var y: Float = 0

    /// The way to full deflection.
    static let travel = GeranosLayout.travel
    private static let dead: Float = 1
    /// The deflection on leaving the dead zone, about where a game's own ends.
    private static let start: Float = 0.22
    /// The base follows a finger that is farther than this.
    private static let slack: Float = travel * 1.25

    init(_ homeX: Float, _ homeY: Float, floating: Bool) {
        self.homeX = homeX
        self.homeY = homeY
        self.floating = floating
        baseX = homeX
        baseY = homeY
    }

    /// It rests elsewhere from now on; a held one stays where the thumb has it.
    mutating func moveHome(_ x: Float, _ y: Float) {
        homeX = x
        homeY = y
        if !held { (baseX, baseY) = (x, y) }
    }

    mutating func start(_ px: Float, _ py: Float) {
        if floating {
            baseX = px
            baseY = py
        }
        held = true
        update(px, py)
    }

    mutating func move(_ px: Float, _ py: Float) {
        if floating {
            let dx = px - baseX, dy = py - baseY
            let d = hypot(dx, dy)
            if d > Self.slack {
                baseX += dx * (1 - Self.slack / d)
                baseY += dy * (1 - Self.slack / d)
            }
        }
        update(px, py)
    }

    mutating func end() {
        held = false
        baseX = homeX
        baseY = homeY
        x = 0
        y = 0
    }

    private mutating func update(_ px: Float, _ py: Float) {
        let dx = px - baseX, dy = py - baseY
        let d = hypot(dx, dy)
        guard d >= Self.dead else {
            x = 0
            y = 0
            return
        }
        let out = Self.start + (1 - Self.start) * min(max((d - Self.dead) / (Self.travel - Self.dead), 0), 1)
        x = dx / d * out
        y = dy / d * out
    }
}

/// The touch core of DELOS Geranos (`GeranosTouch` of DELOS for Android, docs/gui/GERANOS.md there): one owner of every finger,
/// without any drawing. Lengths in mm, times in ms. A finger on a button near the camera's area first shows what it wants: a tap
/// or a hold presses, a swipe only turns the camera.
final class GeranosTouch {
    private enum Role { case none, stick, right, look, button, pad }

    private final class Finger {
        var x: Float
        var y: Float
        let at: Int
        let startX: Float
        let startY: Float
        var role = Role.none
        var control: GeranosControl?
        /// On a guarded button and still undecided, for [patience] ms at most.
        var waiting = false
        var patience = 0
        var wasLatched = false
        var looking = false
        var heldX: Float = 0
        var heldY: Float = 0
        var edge = false
        /// Where it rested as the layout moved under it, until it moves by itself.
        var rest: (x: Float, y: Float)?

        init(_ x: Float, _ y: Float, at: Int) {
            self.x = x
            self.y = y
            self.at = at
            startX = x
            startY = y
        }
    }

    private struct Press {
        let at: Int
        var count = 1
        var upAt = GeranosTouch.never
    }

    static let longAgo = Int.min / 2
    private static let never = Int.max
    /// How long a finger on a button may stay undecided; longer right after a camera swipe, when thumbs land anywhere.
    static let patienceMs = 110
    static let patienceTurningMs = 180
    static let regripMs = 450
    /// Farther than this is a swipe at once; after the wait already farther than [holdMm].
    private static let tapMm: Float = 3.5
    private static let holdMm: Float = 2
    /// A finger on the touchpad that lifts sooner has tapped it; one that still rests then holds the click.
    static let padTapMs = 250
    static let drawerMs = 4000
    static let minPressMs = 60
    private static let toggleMs = 300
    private static let buttonHoldMs = 80
    private static let buttonSlop: Float = 2.5
    private static let slop: Float = 0.8
    /// A finger this close to the screen's edge may only be holding the phone.
    private static let grip: Float = 3

    private(set) var layout: GeranosLayout
    private let onPress: (GeranosButton) -> Void
    private var settings: GeranosSettings { layout.settings }
    private var fingers: [Int: Finger] = [:]
    private var pressed: [GeranosButton: Press] = [:]
    private var latched: Set<GeranosButton> = []
    private var owed: OwedTurn
    private var usedAt = 0
    private var lookedAt = longAgo
    private(set) var left: GeranosStick
    private(set) var right: GeranosStick?
    /// The drawer of ``GeranosKind/clean`` is open.
    private(set) var open = false
    /// The camera's way for the mouse since the last ``takeMouse(_:_:)``, in mm.
    private(set) var mouseX: Float = 0
    private(set) var mouseY: Float = 0

    /// A finger lies on the console's touchpad (``GeranosButton/touchpad``) at ([padX], [padY]), 0 to 1 over it; it stays there until its click has ended.
    private(set) var padHeld = false
    private(set) var padX: Float = 0
    private(set) var padY: Float = 0
    /// The button as the finger landed on it: a layout that moves meanwhile does not move the finger over the pad.
    private var pad: GeranosControl?

    init(_ layout: GeranosLayout, onPress: @escaping (GeranosButton) -> Void = { _ in }) {
        self.layout = layout
        self.onPress = onPress
        owed = OwedTurn(layout.settings)
        left = GeranosStick(layout.stickX, layout.stickY, floating: layout.floating)
        right = layout.look ? nil : GeranosStick(layout.rightX, layout.rightY, floating: false)
    }

    var rightX: Float { right?.x ?? owed.stickX }
    var rightY: Float { right?.y ?? owed.stickY }

    /// Something still changes without a new touch: a finger, a press that ends, turn that is owed, an open drawer.
    var busy: Bool { !fingers.isEmpty || !pressed.isEmpty || !owed.idle || open }

    func isDown(_ button: GeranosButton) -> Bool { pressed[button] != nil || latched.contains(button) }
    func isLatched(_ button: GeranosButton) -> Bool { latched.contains(button) }

    /// An extra button shows in the open drawer, pinned, or while it is down.
    func shown(_ control: GeranosControl) -> Bool {
        !control.extra || open || settings.pins.contains { $0.buttons.contains(control.button) } || isDown(control.button)
            || (padHeld && control.button == .touchpad)
    }

    /// Takes what was sent as mouse movement off; a fraction of a count stays for the next time.
    func takeMouse(_ dx: Float, _ dy: Float) {
        mouseX -= dx
        mouseY -= dy
    }

    /// The same controls stand elsewhere from now on. Every finger keeps what it holds.
    func move(to next: GeranosLayout) {
        for finger in fingers.values {
            if let held = finger.control?.button { finger.control = next.controls.first { $0.button == held } }
            finger.rest = (finger.x, finger.y)
        }
        left.moveHome(next.stickX, next.stickY)
        right?.moveHome(next.rightX, next.rightY)
        layout = next
    }

    /// Lets everything go (the stream menu, a lost window).
    func reset() {
        fingers.removeAll()
        pressed.removeAll()
        latched.removeAll()
        owed.clear()
        left.end()
        right?.end()
        mouseX = 0
        mouseY = 0
        open = false
        padHeld = false
        lookedAt = Self.longAgo
    }

    func owns(_ id: Int) -> Bool { fingers[id] != nil }

    func down(_ id: Int, _ x: Float, _ y: Float, now: Int) {
        let finger = Finger(x, y, at: now)
        fingers[id] = finger
        let control = layout.at(x, y, shown: shown)
        if control != nil { usedAt = now }
        if let control {
            if control.button == .more, !control.look { return turnDrawer() }
            if control.button == .touchpad {
                // One finger at a time
                guard !used(.pad) else { return }
                finger.role = .pad
                finger.control = control
                finger.waiting = true
                pad = control
                padHeld = true
                return onPad(x, y)
            }
            finger.role = .button
            finger.control = control
            finger.waiting = guarded(control)
            finger.patience = now - lookedAt < Self.regripMs ? Self.patienceTurningMs : Self.patienceMs
            if !finger.waiting { commit(finger, now) }
        } else if right != nil, !used(.right), hypot(x - layout.rightX, y - layout.rightY) < GeranosLayout.right * layout.scale {
            finger.role = .right
            right?.start(x, y)
        } else if !used(.stick), inStickZone(x, y) {
            finger.role = .stick
            left.start(x, y)
        } else if layout.look {
            finger.role = .look
            finger.edge = min(x, y, layout.width - x, layout.height - y) < Self.grip
        }
    }

    func move(_ id: Int, _ x: Float, _ y: Float, now: Int) {
        guard let finger = fingers[id] else { return }
        let dx = x - finger.x, dy = y - finger.y
        finger.x = x
        finger.y = y
        if finger.role == .stick { return left.move(x, y) }
        if finger.role == .right {
            right?.move(x, y)
            return
        }
        if finger.role == .pad {
            onPad(x, y)
            // A swipe never clicks
            if hypot(x - finger.startX, y - finger.startY) > Self.holdMm { finger.waiting = false }
            return
        }
        if finger.waiting, !settle(finger, now) { return }
        let control = finger.control
        if finger.role == .button, let control, control.slide {
            // Under a resting finger may lie another button since the layout moved: only its own way takes it there
            if let rest = finger.rest, hypot(x - rest.x, y - rest.y) <= Self.holdMm { return }
            finger.rest = nil
            if let next = layout.at(x, y, shown: shown), next.button != control.button, next.slide {
                release(control, now)
                finger.control = next
                press(next, now)
            }
            return
        }
        guard finger.role == .look || (finger.role == .button && control?.look == true && layout.look) else { return }
        if finger.looking { return look(finger, dx, dy, now) }
        let fromX = x - finger.startX, fromY = y - finger.startY
        let d = hypot(fromX, fromY)
        let slop = finger.role == .look && !finger.edge ? Self.slop : Self.buttonSlop
        guard d > slop else { return }
        finger.looking = true
        owed.start(now)
        look(finger, fromX * (1 - slop / d), fromY * (1 - slop / d), now)
    }

    func up(_ id: Int, now: Int, canceled: Bool = false) {
        guard let finger = fingers.removeValue(forKey: id) else { return }
        if finger.looking { lookedAt = now }
        switch finger.role {
        case .stick: left.end()
        case .right: right?.end()
        case .pad:
            if let control = finger.control {
                if finger.waiting, !canceled { press(control, now) }
                release(control, now)
            }
            endPad()
        case .button:
            if finger.waiting, canceled { break }
            if finger.waiting { commit(finger, now) }
            guard let control = finger.control else { break }
            release(control, now)
            if control.toggle, layout.look, settings.toggles, !canceled, !finger.wasLatched, !finger.looking, now - finger.at < Self.toggleMs {
                latched.insert(control.button)
            }
        case .none, .look: break
        }
        if finger.looking, !fingers.values.contains(where: \.looking) { owed.end() }
    }

    /// Moves the time on by [seconds]: waiting fingers, ending presses, the drawer and the camera's stick.
    func tick(_ seconds: Float, now: Int) {
        if open, now - usedAt > Self.drawerMs, !used(.button), !used(.pad) { open = false }
        for (id, finger) in fingers {
            if finger.role == .pad {
                // A finger that rests holds the click, as pressing the pad down does
                if finger.waiting, now - finger.at >= Self.padTapMs, let control = finger.control {
                    finger.waiting = false
                    press(control, now)
                }
                continue
            }
            if finger.waiting, settle(finger, now) { move(id, finger.x, finger.y, now: now) }
            if finger.looking, finger.heldX != 0 || finger.heldY != 0, now - finger.at >= Self.buttonHoldMs { look(finger, 0, 0, now) }
        }
        for (button, press) in pressed where press.upAt <= now { pressed[button] = nil }
        endPad()
        if layout.look, settings.camera == .stick { owed.tick(seconds, now: now) }
    }

    /// RT as the main button fires at once; everywhere else a mispress costs more than the short wait.
    private func guarded(_ control: GeranosControl) -> Bool {
        control.look && layout.look && !(control.button == .rt && settings.main == .rt)
    }

    private func commit(_ finger: Finger, _ now: Int) {
        guard let control = finger.control else { return }
        finger.waiting = false
        if control.button == .more { return turnDrawer() }
        finger.wasLatched = latched.remove(control.button) != nil
        press(control, now)
    }

    private func turnDrawer() {
        open.toggle()
        onPress(.more)
    }

    /// Settles a waiting finger: true once it has become a camera swipe.
    private func settle(_ finger: Finger, _ now: Int) -> Bool {
        let d = hypot(finger.x - finger.startX, finger.y - finger.startY)
        let late = now - finger.at >= finger.patience
        if d > Self.tapMm || (late && d > Self.holdMm) {
            finger.waiting = false
            finger.role = .look
            return true
        }
        if late { commit(finger, now) }
        return false
    }

    private func look(_ finger: Finger, _ dx: Float, _ dy: Float, _ now: Int) {
        // From a button the turn waits a moment, so a sloppy tap turns nothing
        if finger.role == .button, now - finger.at < Self.buttonHoldMs {
            finger.heldX += dx
            finger.heldY += dy
            return
        }
        let x = dx + finger.heldX, y = dy + finger.heldY
        finger.heldX = 0
        finger.heldY = 0
        if settings.camera == .stick {
            owed.move(x, y, now: now)
        } else {
            mouseX += x * settings.sensitivity
            mouseY += y * settings.sensitivity * (settings.invert ? -1 : 1)
        }
    }

    private func press(_ control: GeranosControl, _ now: Int) {
        if let held = pressed[control.button], held.upAt == Self.never {
            pressed[control.button]?.count += 1
        } else {
            pressed[control.button] = Press(at: now)
        }
        onPress(control.button)
    }

    /// A press lasts at least [minPressMs], so no game misses it between two of its frames.
    private func release(_ control: GeranosControl, _ now: Int) {
        guard var held = pressed[control.button] else { return }
        held.count -= 1
        if held.count <= 0 { held.upAt = max(now, held.at + Self.minPressMs) }
        pressed[control.button] = held
    }

    private func onPad(_ x: Float, _ y: Float) {
        guard let pad else { return }
        padX = min(max((x - pad.x) / pad.radius / 2 + 0.5, 0), 1)
        padY = min(max((y - pad.y) / pad.radius / 2 + 0.5, 0), 1)
    }

    /// The finger leaves the pad once it has lifted and its click is over: a game may ask where the click was.
    private func endPad() { if !used(.pad), pressed[.touchpad] == nil { padHeld = false } }

    private func used(_ role: Role) -> Bool { fingers.values.contains { $0.role == role } }

    private func inStickZone(_ x: Float, _ y: Float) -> Bool {
        layout.floating ? x < min(layout.width * 0.4, 75) && y > layout.height * 0.3
            : hypot(x - layout.stickX, y - layout.stickY) < 14 * layout.scale
    }
}
