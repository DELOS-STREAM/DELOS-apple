import SwiftUI
import Testing
@testable import DelosUI

/// The pages, the popovers and the text keyboard on iPhone Duo in its poses.
@MainActor @Suite struct ScreensDuoTests {
    private static let poses = DuoTests.all.map { Duo($0) }

    private static func keyboard(_ duo: Duo) -> (place: DuoKeyboard, body: Double, units: Double, rows: [[KeyDef]]) {
        let host = TextEntry(), rows = host.state.rows
        let units = TextKeyboardMetrics.units(rows), place = DuoKeyboard(duo)
        let metrics = TextKeyboardMetrics(width: place.area.width / duo.unit, height: place.area.height / duo.unit, compact: true, units: units,
                                          rows: max(rows.count, 1), hintBar: 106, maxKey: DuoKeyboard.maxKey)
        return (place, place.split.map { TextKeyboardMetrics.splitBody(metrics.bodyWidth, $0, units: units) } ?? metrics.bodyWidth, units, rows)
    }

    @Test func theKeyboardIsWhereTheHandsAre() throws {
        for duo in Self.poses {
            let place = DuoKeyboard(duo)
            #expect(duo.window.contains(place.area) && duo.window.contains(place.field), "\(duo.pose)")
            #expect((place.split != nil) == (duo.pose == .book))
            // As drawn, with the keyboard's margin at both sides
            if let fold = duo.fold { #expect(!place.field.insetBy(dx: KeyboardMetrics.side * duo.unit, dy: 0).intersects(fold), "\(duo.pose)") }
            if duo.pose == .clamshell { #expect(place.area.minY >= duo.column.maxY) }
        }
    }

    /// Opening the closed device moves no key until the picture unfolds; then the keyboard has the whole display.
    @Test func theOpenKeyboardStandsWhereTheClosedOneDid() throws {
        let closed = DuoKeyboard(Duo(DuoTests.closed)), window = DuoTests.all[1], held = DuoKeyboard(Duo(DuoTests.held(window))), open = DuoKeyboard(Duo(window))
        #expect(closed.area.size == held.area.size && held.area.maxX == window.size.width && open.area == CGRect(origin: .zero, size: window.size))
    }

    @Test func noKeyOfTheBookReachesTheFold() throws {
        let duo = try #require(Self.poses.first { $0.pose == .book })
        let (place, body, units, _) = Self.keyboard(duo)
        let split = try #require(place.split)
        for row in [Array(repeating: 1.0, count: 12), [1.5] + Array(repeating: 1, count: 9) + [1.5], [1.5, 1, 5, 1, 1, 1.5]] {
            let free = body - TextKeyboardMetrics.keyGap * Double(row.count - 1), total = row.reduce(0, +)
            var x = 0.0
            let spans = row.map { weight in defer { x += free * weight / total + TextKeyboardMetrics.keyGap }; return KeySpan(start: x, end: x + free * weight / total) }
            let places = TextKeyboardMetrics.places(spans, body: body, split: split, units: units)
            #expect(Set(places.map(\.col)).count == row.count && Set(places.map(\.id)).count == places.count)
            for place in places {
                #expect(place.end <= split.left + 0.01 || place.start >= split.right - 0.01, "\(place)")
                #expect(place.start >= 0 && place.end <= split.total + 0.01)
            }
        }
    }

    @Test func thePINPadStaysWholeInTheBook() throws {
        let duo = try #require(Self.poses.first { $0.pose == .book }), pad = DuoKeyboard(duo, digits: true)
        #expect(pad.split == nil && pad.area == duo.layer)
    }

    @Test func withoutASplitEveryKeyStaysAtItsSpan() {
        let spans = [KeySpan(start: 0, end: 80), KeySpan(start: 86, end: 500), KeySpan(start: 506, end: 600)]
        #expect(TextKeyboardMetrics.places(spans, body: 600, split: nil, units: 6).map(\.start) == [0, 86, 506])
    }

    @Test func theDeviceTableStandsBesideTheRail() {
        for duo in Self.poses {
            let stage = duo.stage(in: duo.column), card = DeviceDetailsTable.Columns(stage, duo).card
            #expect(card <= stage.width - stage.safe.leading - stage.safe.trailing - 2 * Duo.margin + 0.01, "\(duo.pose)")
        }
    }

    @Test(arguments: [105.0, 160, 215], [180.0, 240, 330]) func theCodeOfTheKeyPageKeepsAReadableSize(head: Double, steps: Double) throws {
        let duo = try #require(Self.poses.first { $0.pose == .closed }), stage = duo.stage(in: duo.main)
        let plan = PhoneKeyLayout.duoPlan(area: stage.contentArea().height, head: head, steps: steps, status: 80)
        #expect(plan.qr >= PhoneKeyLayout.duoMinQR && plan.qr <= PhoneKeyLayout.qr)
    }

    /// A page without the shell's bars has the rail's room, in the poses with a rail only.
    @Test func aPageWithoutBarsHasTheWholeWidth() {
        for duo in Self.poses {
            let stage = duo.stage(in: duo.column), whole = stage.withoutRail
            #expect(abs(whole.width - stage.width) < 0.01 && whole.scale == stage.scale)
            if duo.rail == nil { #expect(whole == stage) } else { #expect(whole.duo == nil && whole.safe.trailing == 0 && whole.safe.top == DuoSettings.cameraRoom) }
        }
    }

    /// Folding the device while a PIN is typed keeps the fields, so the keyboard stays.
    @Test func theFieldsKeepTheirArrangementWhileTyping() {
        #expect(DialogLayout.paired(low: true, fields: 2, held: nil) && !DialogLayout.paired(low: true, fields: 1, held: nil))
        #expect(!DialogLayout.paired(low: false, fields: 2, held: nil))
        #expect(!DialogLayout.paired(low: true, fields: 2, held: false) && DialogLayout.paired(low: false, fields: 2, held: true))
    }

    /// A row popover keeps the side it was opened on while its row moves with the unfolding picture.
    @Test func aRowPopoverKeepsItsSide() {
        let place = { (y: Double, hung: CaretSide?) in
            RowPopoverLayout.duo(row: CGRect(x: 36, y: y, width: 600, height: 200), height: 400, left: 30, right: 640, top: 160, bottom: 1010, hung: hung) }
        let under = place(200, nil), over = place(780, nil)
        #expect(under.vertical == .top && over.vertical == .bottom)
        #expect(place(420, .top).vertical == .top && place(420, .bottom).vertical == .bottom)
        // Without room there it looks for another
        #expect(place(780, .top).vertical == .bottom)
    }

    /// Unfolded, five circles stand in a row over the fold with the focus air between a focused one's ring and the next.
    @Test func theCirclesKeepTheirAir() {
        for window in DuoTests.all {
            let duo = Duo(window), stage = duo.stage(in: duo.column), sides = CenterColumnLayout.sides(stage)
            guard duo.unfolded else { continue }
            for count in 2...5 {
                let (item, gap) = duo.circles(count), side = (duo.lowCircles ?? 1) * CircleRowLayout.bigCircle, width = max(item ?? CircleRowLayout.itemWidth, side)
                #expect(width + gap - side >= CircleRowLayout.reach(side) + FocusSpacing.air, "\(duo.pose) \(count)")
                let fit = Int((stage.width - sides.left - sides.right + gap) / (width + gap))
                #expect(duo.pose != .clamshell || fit >= count, "\(duo.pose) \(count)")
            }
        }
    }
}
