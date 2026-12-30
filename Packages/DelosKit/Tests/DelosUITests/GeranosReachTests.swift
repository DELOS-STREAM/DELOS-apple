import Foundation
import Testing
@testable import DelosUI

/// Every control the thumbs need is measured from the hand, on every screen (`GeranosReachTest` of DELOS for Android): the size that grows with it, L3, R3 and
/// the drawer's button beside the fan, and the place where the stream menu's swipe begins.
@Suite struct GeranosReachTests {
    /// Real windows, mm; iPhones and iPads from Apple's data sheets, the rest as on Android.
    private static let shapes: [(name: String, width: Float, height: Float)] = [
        ("13 inch iPad", 265, 199), ("13 inch iPad, upright", 199, 265), ("13 inch iPad, half", 131, 199), ("11 inch iPad", 232, 160), ("iPad mini", 177, 116),
        ("iPhone 18 Pro Max", 146, 73), ("iPhone 18 Pro", 131, 66), ("iPhone Duo, outer", 113, 78), ("iPhone Duo, open", 158, 111),
        ("20:9 phone", 154, 69), ("small 20:9 phone", 141, 64), ("1:1 cover", 62, 60), ("4:3 handheld", 115, 86), ("16:9 handheld", 155, 87), ("5 inch phone", 110, 62),
    ]
    private static let mains: [GeranosButton] = [.a, .x, .rt]

    private static let cases: [(name: String, layout: GeranosLayout)] = shapes.flatMap { shape in
        GeranosKind.allCases.flatMap { kind in mains.flatMap { main in [Float(0.6), 0.8, 1, 1.3, 2.2].flatMap { size in [false, true].map { touchpad in
            ("\(shape.name) \(kind) \(main) \(size) \(touchpad)",
             GeranosLayout(width: shape.width, height: shape.height, settings: GeranosSettings(kind: kind, main: main, size: size, touchpad: touchpad)))
        } } } }
    }

    private func gap(_ a: GeranosControl, _ b: GeranosControl) -> Float { hypot(a.x - b.x, a.y - b.y) - a.radius - b.radius }

    @Test func phonesKeepTheirSizeAndTheLargeTabletGetsWhatSuitedIt() {
        for (name, w, h) in Self.shapes where ["iPhone 18 Pro Max", "iPhone 18 Pro", "20:9 phone", "4:3 handheld", "5 inch phone"].contains(name) {
            #expect(GeranosLayout(width: w, height: h, settings: GeranosSettings()).scale == 1, "\(name)")
        }
        func pad(_ size: Float) -> Float { GeranosLayout(width: 265, height: 199, settings: GeranosSettings(size: size)).scale }
        #expect(abs(pad(1) - 1.6) < 0.01 && abs(pad(0.8) - 1.28) < 0.01, "the slider around it")
        #expect(abs(GeranosLayout(width: 400, height: 300, settings: GeranosSettings()).scale - 1.6) < 0.01, "no larger on a larger one")
    }

    @Test func theSizeGrowsWithTheShortSideWithoutAJump() {
        for kind in GeranosKind.allCases {
            func scale(_ w: Float, _ h: Float, _ size: Float = 1) -> Float { GeranosLayout(width: w, height: h, settings: GeranosSettings(kind: kind, size: size)).scale }
            var last = scale(500, 70)
            for tenth in 701...2600 {
                let now = scale(500, Float(tenth) / 10)
                #expect(now >= last && now - last < 0.002, "\(kind) \(tenth)")
                last = now
            }
            #expect(abs(scale(500, 160) - 2 * scale(160, 500, 0.5)) < 0.001, "\(kind) upright")
        }
    }

    /// Where every control stood before L3 and R3 moved.
    private func before(_ layout: GeranosLayout) -> [GeranosButton: (Float, Float)] {
        let k = layout.scale, w = layout.width, h = layout.height, middle = w / 2
        var out: [GeranosButton: (Float, Float)] = [.back: (middle - 11 * k, 7 * k), .guide: (middle, 7 * k), .start: (middle + 11 * k, 7 * k)]
        if layout.settings.touchpad { out[.touchpad] = (middle - 22 * k, 7 * k) }
        func right(_ button: GeranosButton, _ x: Float, _ up: Float) { out[button] = (w - x * k, h - up * k) }
        if layout.settings.kind == .gamepad {
            right(.a, 21, 17.6); right(.b, 11.6, 27); right(.x, 30.4, 27); right(.y, 21, 36.4)
            out.merge([.rb: (w - 12 * k, 20 * k), .rt: (w - 12 * k, 8 * k), .lb: (12 * k, 20 * k), .lt: (12 * k, 8 * k)]) { $1 }
            for (button, x, up) in [(GeranosButton.up, Float(47), Float(20)), (.down, 47, 6), (.left, 40, 13), (.right, 54, 13)] { out[button] = (x * k, h - up * k) }
            out.merge([.l3: (middle - 6 * k, h - 6 * k), .r3: (middle + 6 * k, h - 6 * k)]) { $1 }
            return out
        }
        let clean = layout.settings.kind == .clean
        let (inner, outer): ([GeranosButton], [GeranosButton]) = switch layout.settings.main {
        case .a: (clean ? [.x, .y, .b, .rt] : [.x, .y, .b, .rb], clean ? [.lb, .rb, .lt] : [.rt, .lt, .lb])
        case .x: (clean ? [.y, .b, .a, .rt] : [.y, .b, .a, .rb], clean ? [.lb, .rb, .lt] : [.rt, .lt, .lb])
        default: ([.x, .y, .b, .a], clean ? [.lb, .rb, .lt] : [.lt, .rb, .lb])
        }
        func fan(_ button: GeranosButton, _ distance: Float, _ degrees: Float) { right(button, distance * cos(degrees * .pi / 180), distance * sin(degrees * .pi / 180)) }
        fan(layout.settings.main, 21, 45)
        for (i, button) in inner.enumerated() { fan(button, 34, 12 + 22 * Float(i)) }
        for (i, button) in outer.enumerated() { fan(button, 47, 28 + 17 * Float(i)) }
        right(.up, 64, 22.6); right(.down, 64, 7.4); right(.left, 71.6, 15); right(.right, 56.4, 15)
        return out
    }

    @Test func everyOtherControlStandsWhereItStood() {
        for (name, layout) in Self.cases {
            let before = before(layout), moved: Set<GeranosButton> = layout.look ? [.l3, .r3, .more] : []
            #expect(Set(layout.controls.map(\.button)).subtracting(moved) == Set(before.keys), "\(name)")
            for (button, place) in before {
                let now = layout[button]
                #expect(abs(now.x - place.0) < 0.01 && abs(now.y - place.1) < 0.01, "\(name) \(button)")
            }
            if layout.look { #expect(abs(layout.stickX - 17 * layout.scale - 3) < 0.01 && abs(layout.height - layout.stickY - 17 * layout.scale - 3) < 0.01, "\(name)") }
        }
    }

    @Test func l3AndR3StandAboveTheFansTopButtonWithItsAir() {
        for (name, layout) in Self.cases where layout.look && layout.height >= 68 * layout.scale {
            let k = layout.scale, l3 = layout[.l3], r3 = layout[.r3], top = layout.topOfFan, clean = layout.settings.kind == .clean
            #expect(l3.y == r3.y && abs(l3.x - r3.x - (clean ? 22 : 11) * k) < 0.01, "\(name) as far apart as ever, the drawer's button between them")
            if clean {
                let more = layout[.more]
                #expect(abs(top.x - more.x) < 0.01 && more.y == l3.y && abs(gap(more, top) - 3.4 * k) < 0.01, "\(name) the fan's air")
                #expect(!more.extra && l3.extra && r3.extra && more.look, "\(name) shows closed")
            } else {
                #expect(abs((l3.x + r3.x) / 2 - top.x) < 0.01 && l3.y < top.y, "\(name) over it")
                for button in [l3, r3] {
                    #expect(abs(gap(button, top) - 3.4 * k) < 0.01 && button.look, "\(name) the fan's air")
                    #expect(hypot(layout.width - button.x, layout.height - button.y) < 59 * k, "\(name) in the thumb's reach")
                }
            }
        }
    }

    @Test func nothingComesNearerThanInTheFanOrLeavesTheScreen() {
        for (name, layout) in Self.cases {
            for c in layout.controls where [.l3, .r3, .more].contains(c.button) {
                #expect(c.x - c.radius >= 0 && c.x + c.radius <= layout.width && c.y - c.radius >= 0 && c.y + c.radius <= layout.height, "\(name)")
                // At the top edge they stand as they always did
                guard c.y != layout[.start].y else { continue }
                for o in layout.controls where o.button != c.button { #expect(gap(c, o) >= min(1.3, 3.4 * layout.scale) - 0.01, "\(name) \(c.button) \(o.button)") }
            }
        }
    }

    @Test func withoutRoomAboveTheyGoBesideItAndOnlyThenToTheTopEdge() {
        let beside = GeranosLayout(width: 140, height: 61, settings: GeranosSettings(kind: .action)), top = beside.topOfFan, l3 = beside[.l3], r3 = beside[.r3]
        #expect(l3.x < top.x && r3.x < l3.x && l3.y < top.y && l3.y > 10, "on the free side")
        #expect(abs(gap(l3, top) - 3.4) < 0.01)
        #expect(abs(beside.controls.filter { $0.button != .l3 && $0.button != top.button }.map { gap($0, l3) }.min()! - 3.4) < 0.11)
        // With the drawer's button the row of three goes back to the top as a whole
        for (w, h) in [(Float(140), Float(61)), (106, 57)] {
            let edge = GeranosLayout(width: w, height: h, settings: GeranosSettings())
            for (button, right) in [(GeranosButton.more, Float(9)), (.l3, 20), (.r3, 31)] { #expect(edge[button].y == 7 && abs(edge[button].x - w + right) < 0.01) }
        }
    }

    @Test func theGroupOfTheRightHandStaysAsItIsWhateverTheStatisticsTake() {
        for (name, layout) in Self.cases where layout.look && layout[.l3].y != layout[.start].y {
            for share in [Float(0.07), 0.1, 0.14] {
                let least = layout.height * share
                let lowered = GeranosLayout(width: layout.width, height: layout.height, settings: layout.settings, room: GeranosRoom(want: least + 2, least: least))
                for was in layout.controls where ![.back, .guide, .start, .touchpad].contains(was.button) {
                    let now = lowered[was.button]
                    #expect(abs((layout.width - was.x) / layout.scale - (lowered.width - now.x) / lowered.scale) < 0.01, "\(name) \(share) \(was.button)")
                    #expect(abs((layout.height - was.y) / layout.scale - (lowered.height - now.y) / lowered.scale) < 0.01, "\(name) \(share) \(was.button)")
                }
            }
        }
    }

    @Test func aSwipeFromTheDrawersButtonTurnsTheCameraAndATapOpensTheDrawer() {
        let touch = GeranosTouch(GeranosLayout(width: 155, height: 87, settings: GeranosSettings())), more = touch.layout[.more]
        touch.down(1, more.x, more.y, now: 0)
        for step in 1...10 { touch.move(1, more.x - Float(step), more.y, now: step * 8); touch.tick(0.008, now: step * 8) }
        #expect(!touch.open && touch.rightX < 0, "a swipe never presses")
        touch.up(1, now: 90)
        touch.down(1, more.x, more.y, now: 1000); touch.up(1, now: 1050)
        #expect(touch.open && touch.layout[.more] == more, "it stays under the thumb")
        touch.down(1, more.x, more.y, now: 1100); touch.up(1, now: 1150)
        #expect(!touch.open)
    }

    // MARK: The stream menu's swipe

    /// Every shape with every layout, the slider's range, the pins, the statistics on and off and the drawer: the name, the layout and what shows.
    private func played(_ check: (String, GeranosLayout, (GeranosControl) -> Bool) -> Void) {
        for shape in Self.shapes { for kind in GeranosKind.allCases { for main in Self.mains { for percent in stride(from: 80, through: 130, by: 10) {
            for pins in kind == .clean ? [Set<GeranosPin>(), [.lb, .rb], [.dpad], [.lb, .rb, .dpad]] : [[]] { for top in [0, 7, shape.height * 0.15] {
                let layout = GeranosLayout(width: shape.width, height: shape.height, settings: GeranosSettings(kind: kind, main: main, pins: pins, size: Float(percent) / 100),
                                           room: GeranosRoom(want: top, least: top * 0.85))
                for open in kind == .clean ? [false, true] : [false] {
                    let touch = GeranosTouch(layout)
                    if open { touch.down(1, layout[.more].x, layout[.more].y, now: 0); touch.up(1, now: 50) }
                    check("\(shape.name) \(kind) \(main) \(percent) % \(pins) statistics=\(top) drawer=\(open)", layout, touch.shown)
                }
            } }
        } } } }
    }

    @Test func everyScreenAndLayoutHasAPlaceWhereTheMenusSwipeBegins() {
        played { name, layout, shown in
            // The middle of a fingertip needs a spot, not a point: 4 mm square, all of it the menu's
            func spot(_ x: Float, _ y: Float) -> Bool { (0...4).allSatisfy { i in (0...4).allSatisfy { layout.beginsMenuSwipe(x + Float(i), y - Float($0), shown: shown) } } }
            let found = stride(from: layout.stickX, to: layout.width, by: 0.25).contains { x in (0...12).contains { spot(x, layout.height - 0.1 - Float($0)) } }
            #expect(found, "\(name)")
        }
    }

    @Test func aTouchOnAVisibleButtonOrAStickNeverBeginsTheMenusSwipe() {
        played { name, layout, shown in
            func free(_ x: Float, _ y: Float) -> Bool { layout.beginsMenuSwipe(x, y, shown: shown) }
            for control in layout.controls where shown(control) {
                for degrees in stride(from: Float(0), to: 360, by: 30) { for share in [Float(0), 0.5, 1] {
                    let r = control.radius * share, a = degrees * .pi / 180
                    if free(control.x + r * cos(a), control.y + r * sin(a)) { Issue.record("\(name) \(control.button)") }
                } }
            }
            let stick = GeranosLayout.stick * layout.scale
            for step in 0...60 {
                let y = layout.height - Float(step) * 0.5
                let xs = [0, layout.stickX, layout.stickX + stick] + (layout.look ? [] : [-stick, 0, stick].map { layout.rightX + $0 })
                if xs.contains(where: { free($0, y) }) { Issue.record("\(name) a stick") }
            }
        }
    }

    @Test func theMenusSwipeStaysInItsLowStrip() {
        // Like a gamepad it may lie above L3 and R3: there is no camera a finger could want
        played { name, layout, shown in
            guard layout.look else { return }
            for x in stride(from: Float(0.5), to: layout.width, by: 1) where layout.beginsMenuSwipe(x, layout.height - 12.1, shown: shown) { Issue.record("\(name) above the strip") }
        }
    }
}

private extension GeranosLayout {
    subscript(_ button: GeranosButton) -> GeranosControl { controls.first { $0.button == button }! }
    /// The topmost button of the fan's outer half circle.
    var topOfFan: GeranosControl { controls.filter { abs(hypot(width - $0.x, height - $0.y) - 47 * scale) < 0.01 && $0.radius < 4.7 * scale }.min { $0.y < $1.y }! }
}
