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

/// The user's choices. [size] scales every control, [floor] is where the right stick starts (the game's dead zone), [carry] how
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
    /// A PlayStation stream: a button for the touchpad's click.
    var touchpad = false
}

/// A round control: its centre and radius in mm from the top left corner.
struct GeranosControl: Equatable, Sendable {
    let button: GeranosButton
    let x: Float
    let y: Float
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

/// Where everything lies on a screen of [width] x [height] mm (`GeranosLayout` of DELOS for Android). Sizes are physical, along
/// the thumb's arc from the lower right corner.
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
    /// The radius of a stick's ring.
    static let stick: Float = 10
    /// The stick's resting place from the lower left corner.
    static let home: Float = 17
    /// How far outside its edge a control still takes a finger.
    static let reach: Float = 1.5

    /// [fold]: an upright fold of iPhone Duo's window, mm; no control stands in it. [corner]: the square with the round thing in the top left
    /// corner and its air, mm (the stream menu's button in the clamshell): the rarely used buttons at the top share its middle, and the gamepad's
    /// left trigger stands beside it.
    init(width: Float, height: Float, settings: GeranosSettings, fold: ClosedRange<Float>? = nil, corner: CGRect? = nil) {
        self.width = width
        self.height = height
        self.settings = settings
        let floating = settings.kind != .gamepad
        // The cross right of the fold and the arc of the triggers have room beside each other up to a 67th of that half
        let half = fold.map { floating ? (width - $0.upperBound) / 67.3 : .infinity } ?? .infinity
        let k = min(half, floating ? min(settings.size, (width - 3) / 103, height / 57) : min(settings.size, width / 138, height / 61))
        // The row of the rarely used buttons: in the middle, or left of the fold with 2 mm to it
        let middle = fold.map { $0.lowerBound - 17 * k } ?? width / 2
        scale = k
        let top = floating ? corner.map { Float($0.midY) } ?? 7 * k : 7 * k
        let clean = settings.kind == .clean
        var list: [GeranosControl] = []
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
            list.append(GeranosControl(button: button, x: x, y: y, radius: Self.rare * k, toggle: toggle, extra: extra))
        }
        rare(.back, middle - 11 * k, top, extra: clean)
        rare(.guide, middle, top, extra: clean)
        rare(.start, middle + 11 * k, top, extra: clean)
        if settings.touchpad { rare(.touchpad, middle - 22 * k, top, extra: clean) }
        if floating {
            let main = settings.main
            arc(main, 21, 45, 6.5)
            let first = Array([GeranosButton.x, .y, .b, .a, clean ? .rt : .rb].filter { $0 != main }.prefix(4))
            for (i, button) in first.enumerated() { arc(button, 34, 12 + 22 * Float(i), 5) }
            let second: [GeranosButton] = clean ? [.lb, .rb, .rt, .lt] : [.rt, .lt, .rb, .lb]
            for (i, button) in second.filter({ $0 != main && !first.contains($0) }).enumerated() {
                arc(button, 47, 28 + 17 * Float(i), 4.6, toggle: button == .lt || button == .lb, extra: clean && (button == .lb || button == .rb))
            }
            dpad(max(width - 64 * k, fold.map { $0.upperBound + 12.6 * k } ?? 0), height - 15 * k, 7.6 * k)
            let aside: Float = clean ? 11 * k : 0
            if clean { rare(.more, width - 9 * k, top, extra: false) }
            rare(.l3, width - 9 * k - aside, top, toggle: true, extra: clean)
            rare(.r3, width - 20 * k - aside, top, extra: clean)
            stickX = Self.home * k + 3
            stickY = height - Self.home * k - 3
            rightX = 0
            rightY = 0
        } else {
            let cx = width - 21 * k, cy = height - 27 * k, step = 9.4 * k
            for (button, dx, dy) in [(GeranosButton.a, Float(0), Float(1)), (.b, 1, 0), (.x, -1, 0), (.y, 0, -1)] {
                list.append(GeranosControl(button: button, x: cx + dx * step, y: cy + dy * step, radius: 5 * k, slide: true))
            }
            // The lower two of the shoulder buttons in one line, clear of the corner's round thing too
            var lower = 20 * k, trigger = 12 * k
            if let corner {
                let reach = Float(corner.width) / 2 + 5 * k, aside = 12 * k - Float(corner.midX)
                lower = max(lower, Float(corner.midY) + max(reach * reach - aside * aside, 0).squareRoot())
                trigger = max(trigger, Float(corner.maxX) + 5 * k)
            }
            for (button, x, y) in [(GeranosButton.rb, width - 12 * k, lower), (.rt, width - 12 * k, 8 * k), (.lb, 12 * k, lower), (.lt, trigger, 8 * k)] {
                list.append(GeranosControl(button: button, x: x, y: y, radius: 5 * k))
            }
            dpad(47 * k, height - 13 * k, 7 * k)
            rare(.l3, (fold?.lowerBound ?? width / 2) - 6 * k, height - 6 * k, extra: false)
            rare(.r3, (fold?.upperBound ?? width / 2) + 6 * k, height - 6 * k, extra: false)
            stickX = 19 * k
            stickY = height - 25 * k
            rightX = width - 49 * k
            rightY = height - 14 * k
        }
        controls = list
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
}
