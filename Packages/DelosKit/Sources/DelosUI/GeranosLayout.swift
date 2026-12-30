import Foundation

/// What a control of DELOS Geranos stands for (`GeranosButton` of DELOS for Android); [more] is the drawer's button and never
/// reaches the PC.
enum GeranosButton: CaseIterable, Sendable {
    case a, b, x, y, lb, rb, lt, rt, l3, r3, up, down, left, right, back, guide, start, touchpad, more
}

/// The layouts: [clean] shows the stick, the face buttons and the triggers and keeps the rest in a drawer, [action] shows every
/// button around the camera's area, [gamepad] has the fixed sticks and the cross of a gamepad and no camera area.
enum GeranosKind: String, CaseIterable, Sendable { case clean, action, gamepad }

/// Where the camera's swipes go: the right stick (every game, PlayStation too) or the PC's mouse.
enum GeranosCamera: String, Sendable { case stick, mouse }

/// What can be pinned in ``GeranosKind/clean``, so that it stays out of the drawer.
enum GeranosPin: Sendable {
    case lb, rb, dpad, l3, r3, start

    var buttons: Set<GeranosButton> {
        switch self {
        case .lb: [.lb]
        case .rb: [.rb]
        case .dpad: [.up, .down, .left, .right]
        case .l3: [.l3]
        case .r3: [.r3]
        case .start: [.start]
        }
    }
}

/// The user's choices. [size] scales every control from what suits the window (``GeranosLayout/base(_:)``), [floor] is where the right stick starts (the game's dead zone), [carry] how
/// long a flick turns on, in seconds of full stick.
struct GeranosSettings: Equatable, Sendable {
    var kind = GeranosKind.clean
    var camera = GeranosCamera.stick
    var main = GeranosButton.a
    var pins: Set<GeranosPin> = []
    var sensitivity: Float = 1
    var invert = false
    var size: Float = 1
    var floor: Float = 0.25
    var carry: Float = 0.2
    /// LT, LB and L3 stay down after a tap until the next one: two thumbs cannot hold them and play.
    var toggles = true
    /// A PlayStation stream: a button that is the touchpad, for its click and a finger's swipe.
    var touchpad = false
}

/// A round control: its centre and radius in mm from the top left corner.
struct GeranosControl: Equatable, Sendable {
    let button: GeranosButton
    let x: Float
    var y: Float
    let radius: Float
    /// A swipe that starts on it turns the camera.
    var look = false
    /// A tap keeps it down.
    var toggle = false
    /// In the drawer unless pinned.
    var extra = false
    /// A finger may slide from one of these to another.
    var slide = false
}

/// The upper millimetres of the view that the compact statistics [want], and the [least] they do with; ``none``: they are not there.
struct GeranosRoom: Equatable, Sendable {
    static let none = GeranosRoom(want: 0, least: 0)
    var want: Float
    var least: Float
}

/// Where everything lies on a screen of [width] x [height] mm (`GeranosLayout` of DELOS for Android). Sizes are physical, along
/// the thumb's arc from the lower right corner; ``base(_:)`` is what suits a window of this size.
struct GeranosLayout: Sendable {
    let width: Float
    let height: Float
    let settings: GeranosSettings
    let controls: [GeranosControl]
    /// The left stick's resting place; ``floating`` sticks appear under the thumb.
    let stickX: Float
    let stickY: Float
    let rightX: Float
    let rightY: Float
    /// The size the controls have here: the user's, smaller where the screen has no room for it.
    let scale: Float

    var floating: Bool { settings.kind != .gamepad }
    /// Whether free space turns the camera; without it there is a right stick at (``rightX``, ``rightY``).
    var look: Bool { floating }

    /// The radius of a rarely used button.
    static let rare: Float = 3.75
    /// The radius of a stick at rest, and the thumb's way to its full deflection.
    static let stick: Float = 10
    static let travel: Float = 8
    /// How far from the fixed right stick's centre a finger still takes it.
    static let right: Float = 12
    /// The stick's resting place from the lower left corner.
    static let home: Float = 17
    /// How far outside its edge a control still takes a finger.
    static let reach: Float = 1.5

    /// The short side of a window up to which the size stays: every phone and handheld; from there it grows to [largest] at [large], a 13 inch iPad's.
    private static let hand: Float = 100, large: Float = 199, largest: Float = 1.6

    /// The size that suits a window with this [short] side, mm, as a factor (owner, 2026-12-30: 160 % was right on a 13 inch iPad). A large tablet is
    /// held farther from its corner, so the same control lies farther in and has to be larger.
    static func base(_ short: Float) -> Float { 1 + (largest - 1) * min(max((short - hand) / (large - hand), 0), 1) }

    /// The outer half circle of the fan: its distance from the corner, degrees from one button to the next, and the air to the inner one.
    private static let outer: Float = 47, step: Float = 17, air: Float = 3.4
    /// The rarely used buttons at the top edge: how far down their centres are, and from one to the next.
    private static let row: Float = 7, pitch: Float = 11
    /// What one line of the compact statistics takes on a handheld in the usual size, with its least air, mm.
    private static let stats: Float = 6
    /// The strip of the bottom edge where the stream menu's swipe begins, how far it reaches over L3 and R3 of a gamepad's layout, and how wide the
    /// middle should be.
    private static let strip: Float = 12, stripOver: Float = 6, middle: Float = 10

    /// Where L3 and R3 of the fan stand, with the drawer's button between them: [above] its topmost button, [beside] it on the free side (without the
    /// drawer's button only), or in the row at the top [edge].
    private enum Clicks: CaseIterable { case above, beside, edge }

    /// The middle of the row at the top, the rarely used buttons'.
    let top: Float

    /// The least gap between two controls after one of them made room, mm.
    static let closest: Float = 1.3
    /// What the arithmetic of lengths may lose, mm.
    private static let even: Float = 0.001

    /// [fold]: an upright fold of iPhone Duo's window, mm; no control stands in it. [room]: what stands at the top edge makes way for the compact
    /// statistics, always (``withRoom(_:_:_:)``). Nothing else moves a control (design system, L19).
    init(width: Float, height: Float, settings: GeranosSettings, fold: ClosedRange<Float>? = nil, room: GeranosRoom = .none) {
        self.width = width
        self.height = height
        self.settings = settings
        let floating = settings.kind != .gamepad
        // The cross right of the fold and the arc of the triggers have room beside each other up to a 67th of that half
        let half = fold.map { floating ? (width - $0.upperBound) / 67.3 : .infinity } ?? .infinity
        let size = settings.size * Self.base(min(width, height))
        let k = min(half, floating ? min(size, (width - 3) / 103, height / 57) : min(size, width / 138, height / 61))
        var frame = Frame(width: width, height: height, settings: settings, fold: fold)
        // Chosen once: in every size the statistics lead to the right hand's controls stay one group
        if floating {
            frame.clicks = Clicks.allCases.first { place in
                frame.clicks = place
                return place == .edge || !(place == .beside && settings.kind == .clean) && Self.fits(frame.plan(k))
            } ?? .edge
        }
        var plan = frame.plan(k)
        if room.want > 0 { plan = Self.withRoom(plan, room, frame) }
        scale = plan.k
        controls = plan.controls
        (stickX, stickY, rightX, rightY) = (plan.stickX, plan.stickY, plan.rightX ?? 0, plan.rightY ?? 0)
        top = plan.controls.first { $0.button == .guide }?.y ?? Self.row * plan.k
    }

    /// The controls in one size [k]. [row] and [corners] are what may stand lower: the rarely used buttons, and the shoulders like a gamepad's.
    private struct Plan {
        let k: Float
        var controls: [GeranosControl]
        let row: Set<GeranosButton>, corners: Set<GeranosButton>
        let stickX: Float, stickY: Float
        var rightX: Float?, rightY: Float?
    }

    /// The controls and the sticks at rest as discs, for the gaps.
    private struct Disc {
        let x: Float, y: Float, radius: Float
        func gap(_ other: Disc) -> Float { hypot(x - other.x, y - other.y) - radius - other.radius }
    }

    private struct Frame {
        let width: Float, height: Float
        let settings: GeranosSettings
        let fold: ClosedRange<Float>?
        var clicks = Clicks.edge

        func plan(_ k: Float) -> Plan {
            let floating = settings.kind != .gamepad
            // The row of the rarely used buttons: in the middle, or left of the fold with 2 mm to it
            let middle = fold.map { $0.lowerBound - 17 * k } ?? width / 2
            let top = GeranosLayout.row * k
            let clean = settings.kind == .clean
            var list: [GeranosControl] = [], row: Set<GeranosButton> = [], corners: Set<GeranosButton> = []
            list.reserveCapacity(19)
            func arc(_ button: GeranosButton, _ distance: Float, _ degrees: Float, _ radius: Float, toggle: Bool = false, extra: Bool = false) {
                let a = degrees * .pi / 180
                list.append(GeranosControl(
                    button: button, x: width - distance * k * cos(a), y: height - distance * k * sin(a), radius: radius * k,
                    look: true, toggle: toggle, extra: extra))
            }
            func dpad(_ cx: Float, _ cy: Float, _ step: Float) {
                for (button, dx, dy) in [(GeranosButton.up, Float(0), Float(-1)), (.down, 0, 1), (.left, -1, 0), (.right, 1, 0)] {
                    list.append(GeranosControl(button: button, x: cx + dx * step, y: cy + dy * step, radius: 4 * k, look: floating, extra: clean))
                }
            }
            func rare(_ button: GeranosButton, _ x: Float, _ y: Float, toggle: Bool = false, extra: Bool) {
                if y < height / 2 { row.insert(button) }
                list.append(GeranosControl(button: button, x: x, y: y, radius: GeranosLayout.rare * k, toggle: toggle, extra: extra))
            }
            rare(.back, middle - GeranosLayout.pitch * k, top, extra: clean)
            rare(.guide, middle, top, extra: clean)
            rare(.start, middle + GeranosLayout.pitch * k, top, extra: clean)
            if settings.touchpad { rare(.touchpad, middle - 2 * GeranosLayout.pitch * k, top, extra: clean) }
            if floating {
                let main = settings.main
                arc(main, 21, 45, 6.5)
                let first = Array([GeranosButton.x, .y, .b, .a, clean ? .rt : .rb].filter { $0 != main }.prefix(4))
                for (i, button) in first.enumerated() { arc(button, 34, 12 + 22 * Float(i), 5) }
                let second: [GeranosButton] = clean ? [.lb, .rb, .rt, .lt] : [.rt, .lt, .rb, .lb]
                for (i, button) in second.filter({ $0 != main && !first.contains($0) }).enumerated() {
                    arc(button, GeranosLayout.outer, 28 + GeranosLayout.step * Float(i), 4.6, toggle: button == .lt || button == .lb, extra: clean && (button == .lb || button == .rb))
                }
                dpad(max(width - 64 * k, fold.map { $0.upperBound + 12.6 * k } ?? 0), height - 15 * k, 7.6 * k)
                // Beside the fan's topmost button, the third of the outer half circle, with the same air as between the two half circles
                let far = 4.6 + GeranosLayout.air + GeranosLayout.rare, outer = GeranosLayout.outer, step = GeranosLayout.step, pitch = GeranosLayout.pitch
                let topmost = (28 + 2 * step) * .pi / 180, between = (28 + 1.5 * step) * .pi / 180, half = outer * sin(step / 2 * .pi / 180)
                // Touching the air of the topmost button and of the next one alike
                let nook = outer * cos(step / 2 * .pi / 180) + (far * far - half * half).squareRoot()
                // Two stand on either side of its middle, three with one over it
                let aside: Float = clean ? 0 : pitch / 2
                let (right, up): (Float, Float) = switch clicks {
                case .above: (outer * cos(topmost) + aside - pitch, outer * sin(topmost) + (far * far - aside * aside).squareRoot())
                case .beside: (nook * cos(between), nook * sin(between))
                case .edge: (9, 0)
                }
                func click(_ button: GeranosButton, _ place: Float, toggle: Bool = false, extra: Bool) {
                    let x = width - (right + place * pitch) * k
                    if clicks == .edge { return rare(button, x, top, toggle: toggle, extra: extra) }
                    list.append(GeranosControl(button: button, x: x, y: height - up * k, radius: GeranosLayout.rare * k, look: true, toggle: toggle, extra: extra))
                }
                if clean {
                    // The drawer's button is what shows while it is closed: over the fan it has the middle, at the edge the corner as ever
                    let more: Float = clicks == .edge ? 0 : 1
                    click(.more, more, extra: false)
                    click(.l3, 1 - more, toggle: true, extra: true)
                    click(.r3, 2, extra: true)
                } else {
                    click(.l3, 0, toggle: true, extra: false)
                    click(.r3, 1, extra: false)
                }
                return Plan(k: k, controls: list, row: row, corners: corners, stickX: GeranosLayout.home * k + 3, stickY: height - GeranosLayout.home * k - 3)
            } else {
                let cx = width - 21 * k, cy = height - 27 * k, step = 9.4 * k
                for (button, dx, dy) in [(GeranosButton.a, Float(0), Float(1)), (.b, 1, 0), (.x, -1, 0), (.y, 0, -1)] {
                    list.append(GeranosControl(button: button, x: cx + dx * step, y: cy + dy * step, radius: 5 * k, slide: true))
                }
                for (button, x, y) in [(GeranosButton.rb, width - 12 * k, 20 * k), (.rt, width - 12 * k, 8 * k), (.lb, 12 * k, 20 * k), (.lt, 12 * k, 8 * k)] {
                    corners.insert(button)
                    list.append(GeranosControl(button: button, x: x, y: y, radius: 5 * k))
                }
                dpad(47 * k, height - 13 * k, 7 * k)
                rare(.l3, (fold?.lowerBound ?? width / 2) - 6 * k, height - 6 * k, extra: false)
                rare(.r3, (fold?.upperBound ?? width / 2) + 6 * k, height - 6 * k, extra: false)
                return Plan(k: k, controls: list, row: row, corners: corners, stickX: 19 * k, stickY: height - 25 * k,
                            rightX: width - 49 * k, rightY: height - 14 * k)
            }
        }
    }

    /// Whether L3, R3 and the drawer's button have their place in [plan]: under the top row's air, and clear of the row itself also where the usual compact
    /// statistics push it down.
    private static func fits(_ plan: Plan) -> Bool {
        let edge = max((row - rare) * plan.k, stats), down = edge - (row - rare) * plan.k
        func disc(_ control: GeranosControl, down: Float = 0) -> Disc { Disc(x: control.x, y: control.y + down, radius: control.radius) }
        let upper = plan.controls.filter { plan.row.contains($0.button) }.map { disc($0, down: down) }
        return plan.controls.filter { [.l3, .r3, .more].contains($0.button) }.allSatisfy { click in
            click.y - click.radius >= edge && upper.allSatisfy { $0.gap(disc(click)) >= closest }
        }
    }

    /// [plain] with the top edge free for the statistics (owner, 2026-12-29), each step only as far as it takes: what stands there goes straight down; the
    /// shoulders close up, so that RB is as far from RT as from Y; the statistics' air shrinks to the least; everything gets smaller.
    private static func withRoom(_ plain: Plan, _ room: GeranosRoom, _ frame: Frame) -> Plan {
        if let plan = lowered(plain, room.want, closer: false) ?? lowered(plain, room.want) { return plan }
        if lowered(plain, room.least) != nil { return lowered(plain, most(room.least, room.want) { lowered(plain, $0) != nil }) ?? plain }
        return lowered(frame.plan(most(0, plain.k) { lowered(frame.plan($0), room.least) != nil }), room.least) ?? plain
    }

    /// The largest value between [good] and [bad] that still [fits].
    private static func most(_ good: Float, _ bad: Float, _ fits: (Float) -> Bool) -> Float {
        var low = good, high = bad
        for _ in 0..<16 {
            let middle = (low + high) / 2
            if fits(middle) { low = middle } else { high = middle }
        }
        return low
    }

    /// [plan] with nothing above [edge] mm; nil when something else is in the way, or a control that moved would stand too close to another: closer
    /// than the closest two of the layout or, once the shoulders may close up ([closer]), than ``closest``.
    private static func lowered(_ plan: Plan, _ edge: Float, closer: Bool = true) -> Plan? {
        let before = discs(plan)
        let closest = closer ? Self.closest : before.indices.reduce(Float.infinity) { least, i in before[..<i].reduce(least) { min($0, before[i].gap($1)) } }
        let down = plan.controls.reduce(Float(0)) { plan.row.contains($1.button) ? max($0, edge - $1.y + $1.radius) : $0 }
        let trigger = plan.controls.filter { plan.corners.contains($0.button) }.min { $0.y < $1.y }
        var triggerY: Float = 0, step: Float = 0
        if let trigger {
            guard let face = plan.controls.first(where: { $0.button == .y }), let shoulder = plan.controls.first(where: { $0.button == .rb }) else { return nil }
            triggerY = max(trigger.y, edge + trigger.radius)
            // As far below the trigger as always, or, where Y is near, in the middle between the two
            let far = face.y - triggerY, beside = face.x - shoulder.x
            guard far > 0 else { return nil }
            step = shoulder.y - trigger.y
            if closer { step = min(step, (far * far + beside * beside) / (2 * far)) }
        }
        var moved = plan
        moved.controls = plan.controls.map { control in
            var control = control
            if plan.row.contains(control.button) { control.y += down }
            if plan.corners.contains(control.button), let trigger { control.y = control.y > trigger.y ? triggerY + step : triggerY }
            return control
        }
        let after = discs(moved)
        guard after.allSatisfy({ $0.y - $0.radius >= edge - even }) else { return nil }
        for i in after.indices {
            for j in 0..<i where (after[i].y != before[i].y || after[j].y != before[j].y) && after[i].gap(after[j]) < min(closest, before[i].gap(before[j])) - even { return nil }
        }
        return moved
    }

    private static func discs(_ plan: Plan) -> [Disc] {
        var discs = plan.controls.map { Disc(x: $0.x, y: $0.y, radius: $0.radius) }
        discs.append(Disc(x: plan.stickX, y: plan.stickY, radius: stick * plan.k))
        if let x = plan.rightX, let y = plan.rightY { discs.append(Disc(x: x, y: y, radius: stick * plan.k)) }
        return discs
    }

    /// The control under a finger: the nearest centre within reach, of those [shown].
    func at(_ x: Float, _ y: Float, shown: (GeranosControl) -> Bool) -> GeranosControl? {
        var best: GeranosControl?
        var distance = Float.greatestFiniteMagnitude
        for control in controls {
            let d = hypot(x - control.x, y - control.y)
            if d <= control.radius + Self.reach, d < distance, shown(control) {
                best = control
                distance = d
            }
        }
        return best
    }

    /// Whether a finger at ([x], [y]) is the stream menu's: in a low strip of the free middle and never on a button that is [shown]. The middle is right of the
    /// stick with its reach and left of the right hand's leftmost button; like a gamepad between the D-pad and the right stick. There is one on every
    /// screen: a player with nothing but touch needs it.
    func beginsMenuSwipe(_ x: Float, _ y: Float, shown: (GeranosControl) -> Bool) -> Bool {
        guard at(x, y, shown: shown) == nil else { return false }
        let from: Float, to: Float
        var strip = Self.strip
        if floating {
            from = stickX + Self.stick * scale + Self.travel
            let hand = controls.filter { $0.look && shown($0) }
            let beside = (hand.map { $0.x - $0.radius }.min() ?? width) - Self.reach
            // Too narrow beside the D-pad: around it, up to the lowest button of the fan
            let fan = hand.filter { !GeranosPin.dpad.buttons.contains($0.button) }.max { $0.y < $1.y }
            to = beside - from >= Self.middle ? beside : fan.map { $0.x - $0.radius - Self.reach } ?? beside
        } else {
            func control(_ button: GeranosButton) -> GeranosControl { controls.first { $0.button == button }! }
            let cross = control(.right), l3 = control(.l3), r3 = control(.r3)
            from = cross.x + cross.radius + Self.reach
            to = rightX - Self.right * scale
            // Too narrow beside L3 and R3: above them, where a finger does nothing else
            if max(l3.x - l3.radius - Self.reach - from, to - r3.x - r3.radius - Self.reach) < Self.middle {
                strip = max(strip, height - l3.y + l3.radius + Self.reach + Self.stripOver)
            }
        }
        return x >= from && x <= to && y >= height - strip
    }
}
