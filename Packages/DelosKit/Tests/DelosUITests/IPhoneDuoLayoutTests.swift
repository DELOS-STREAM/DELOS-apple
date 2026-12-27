import CoreGraphics
import DelosData
import DelosMedia
import SwiftUI
import Testing
@testable import DelosUI

/// iPhone Duo: the layout and the stream's automatic resolution follow the window, which is the outer display folded and
/// the inner display unfolded (docs/ARCHITECTURE.md, "iPhone Duo").
@MainActor @Suite struct IPhoneDuoLayoutTests {
    static let outer = CGSize(width: 678, height: 466), inner = CGSize(width: 951, height: 669)

    @Test func theOuterDisplayIsAPhonesWindowAndTheInnerOneAnIPads() {
        #expect(!Stage(size: Self.outer).largeWindow)
        #expect(Stage(size: Self.inner).largeWindow)
        // Every iPhone's and iPad's own window on either side of the line, in landscape and portrait
        for phone in [CGSize(width: 956, height: 440), CGSize(width: 440, height: 956), CGSize(width: 667, height: 375)] {
            #expect(!Stage(size: phone).largeWindow)
        }
        for pad in [CGSize(width: 1133, height: 744), CGSize(width: 1376, height: 1032), CGSize(width: 744, height: 1133)] {
            #expect(Stage(size: pad).largeWindow)
        }
    }

    /// The outer display keeps 84 points clear beside its camera on one side only; the content area left over is too
    /// narrow for the side-by-side layouts (Settings' list and description overflowed the window), so the stage is compact.
    /// An iPhone with its safe area on both sides keeps its layout.
    @Test func theOuterDisplayBesideItsCameraIsACompactStage() {
        let camera = EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0)
        #expect(Stage(size: Self.outer).shape == .tall)
        #expect(Stage(size: Self.outer, safeArea: camera).shape == .compact)
        #expect(Stage(size: Self.outer, safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)).shape == .compact)
        let mini = Stage(size: CGSize(width: 812, height: 375), safeArea: EdgeInsets(top: 0, leading: 50, bottom: 21, trailing: 50))
        // Lower than 960 stage px: compact (owner, 2026-12-18)
        #expect(mini.shape == .compact)
        let proMax = Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62))
        #expect(proMax.shape == .wide)
    }

    /// Automatic resolution is the HD class in the window's own shape, read when the stream starts: a stream started
    /// folded is the outer display's 13:9, one started unfolded the inner display's.
    @Test func automaticResolutionIsTheShapeOfTheDisplayTheStreamStartsOn() {
        let folded = WindowPixels.of(Self.outer, scale: 3), unfolded = WindowPixels.of(Self.inner, scale: 3)
        let settings = StreamSettings()
        #expect(settings.resolution(displayWidth: Int(folded.width), displayHeight: Int(folded.height)) == StreamResolution(width: 1280, height: 880))
        #expect(settings.resolution(displayWidth: Int(unfolded.width), displayHeight: Int(unfolded.height)) == StreamResolution(width: 1280, height: 900))
    }
}

/// Every other iPhone, iPad and Apple TV stay landscape.
@Suite struct OrientationRuleTests {
    @Test func onlyIPhoneDuoTurnsToPortrait() {
        #expect(OrientationRule.turns(phone: true, width: 669, height: 951) == .both)
        #expect(OrientationRule.turns(phone: true, width: 951, height: 669) == .both)
        #expect(OrientationRule.turns(phone: true, width: 466, height: 678) == .both, "the outer display")
        for (width, height) in [(440.0, 956.0), (430, 932), (420, 912), (402, 874), (393, 852), (390, 844), (375, 812), (375, 667)] {
            #expect(OrientationRule.turns(phone: true, width: width, height: height) == .landscape)
            #expect(!DuoWindow.isDuo(phone: true, size: CGSize(width: height, height: width)))
        }
        #expect(OrientationRule.turns(phone: false, width: 1032, height: 1376) == .landscape, "an iPad")
        #expect(OrientationRule.turns(phone: false, width: 507, height: 744) == .landscape, "an iPad's small window")
    }
}

/// iPhone Duo's poses and where each puts the interface.
@Suite struct DuoTests {
    static let upright = CGRect(x: 455.5, y: 0, width: 40, height: 669), across = CGRect(x: 0, y: 455.5, width: 669, height: 40)
    static let closed = DuoWindow(size: CGSize(width: 466, height: 678), safe: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), cameraBottom: 82)
    static func inner(_ size: CGSize, _ fold: CGRect, active: Bool) -> DuoWindow {
        DuoWindow(size: size, safe: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0), fold: DuoFold(rect: fold, active: active))
    }
    static let wide = CGSize(width: 951, height: 669), high = CGSize(width: 669, height: 951)
    static let all = [closed, inner(wide, upright, active: false), inner(wide, upright, active: true),
                      inner(high, across, active: true), inner(high, across, active: false)]

    /// The same window before the device is open.
    static func held(_ window: DuoWindow) -> DuoWindow {
        var window = window
        window.unfolded = false
        return window
    }

    @Test func thePoseComesFromTheWindowAndTheActiveFold() {
        #expect(DuoWindow(size: CGSize(width: 678, height: 466)).pose == .tent)
        #expect(Self.all.map(\.pose) == [.closed, .open, .book, .clamshell, .tall])
    }

    /// Until the device is open the closed display's picture stands on the trailing half: same size, same stage, same distance from the trailing edge.
    @Test func theHeldPictureIsTheClosedOne() {
        let duos = [Self.closed, Self.held(Self.all[1]), Self.held(Self.all[2])].map { Duo($0) }
        #expect(Set(duos.map { $0.stage(in: $0.main).width }) == [466 * 1.75])
        #expect(Set(duos.map { $0.stage(in: $0.main).height }) == [669 * 1.75])
        #expect(duos.allSatisfy { $0.window.maxX == $0.main.maxX && $0.main.minY == 0 && $0.column == $0.main && $0.side == nil && !$0.unfolded })
        #expect(Set(duos.map { $0.stage(in: $0.column).safe.trailing }) == [147])
    }

    /// Unfolded: the screen's column up to the fold, its panel between the fold and the rail, which has not moved.
    @Test func theOpenDeviceUnfoldsThePicture() throws {
        for window in Self.all[1...2] {
            let duo = Duo(window), side = try #require(duo.side), rail = try #require(duo.rail)
            #expect(duo.unfolded && duo.main == duo.window && duo.column.minX == 0 && duo.column.maxX == Self.upright.minX)
            #expect(side.minX + Duo.margin * duo.unit == Self.upright.maxX && side.maxX == rail.minX)
            #expect(rail == Duo(Self.held(window)).rail)
            let column = duo.stage(in: duo.column), panel = duo.stage(in: side)
            #expect(column.safe.trailing == 0 && column.width - 2 * Duo.margin > 725 && panel.safe.trailing == 0 && panel.width - 2 * Duo.margin > 613)
        }
        let seated = Duo(Self.all[3])
        #expect(seated.unfolded && seated.column.maxY == Self.across.minY && seated.side?.minY == Self.across.maxY && seated.side == seated.lower)
        // The hint bar is below the fold
        #expect(seated.stage(in: seated.column).footerless && !seated.stage(in: seated.main).footerless && !Duo(Self.all[4]).stage(in: CGRect(origin: .zero, size: Self.high)).footerless)
    }

    @Test func thePictureGlidesOnlyOverTheOpenDevice() {
        let closed = Duo(Self.closed), held = Duo(Self.held(Self.all[1])), open = Duo(Self.all[1]), book = Duo(Self.all[2]), seated = Duo(Self.all[3]), tall = Duo(Self.all[4])
        #expect(DuoMotion.path(from: closed, to: held) == nil && DuoMotion.path(from: book, to: closed) == nil)
        #expect(DuoMotion.path(from: held, to: open) == DuoMotion.unfold)
        #expect(DuoMotion.path(from: open, to: book) == DuoMotion.turn && DuoMotion.path(from: tall, to: seated) == DuoMotion.turn)
    }

    @Test func nothingLiesInTheFoldAndThePartsDoNotOverlap() {
        for window in Self.all {
            let duo = Duo(window), parts = duo.side == nil ? [duo.column] : [duo.column, duo.side, duo.rail].compactMap { $0 }
            for (i, part) in parts.enumerated() {
                #expect(duo.window.contains(part) && part.width > 0, "\(duo.pose)")
                #expect(parts[(i + 1)...].allSatisfy { $0.intersection(part).width < 0.01 || $0.intersection(part).height < 0.01 }, "\(duo.pose)")
            }
            // A panel's margin may lie in the fold, its content never does
            guard let fold = duo.fold else { continue }
            let margin = duo.rail == nil ? 0 : Duo.margin * duo.unit
            for part in [duo.column, duo.side].compactMap({ $0 }) { #expect(!part.insetBy(dx: margin, dy: 0).intersects(fold), "\(duo.pose)") }
        }
    }

    /// What lies over the interface stands whole beside an active fold, beside the rail where the closed display showed it.
    @Test func theLayersStandWholeBesideTheFold() {
        for window in Self.all {
            let duo = Duo(window), held = Duo(Self.held(window))
            #expect(duo.window.contains(duo.layer) && duo.window.contains(duo.menu))
            if duo.rail != nil { #expect(duo.layer == held.main && duo.stage(in: duo.layer) == held.stage(in: held.main), "\(duo.pose)") }
            guard let fold = duo.fold else { continue }
            #expect(!duo.layer.insetBy(dx: Duo.margin * duo.unit, dy: 0).intersects(fold) && !duo.filmRoom.intersects(fold), "\(duo.pose)")
            for point in [CGPoint(x: 100, y: 100), CGPoint(x: duo.window.maxX - 100, y: duo.window.maxY - 100)] {
                let anchor = CGRect(origin: point, size: CGSize(width: 10, height: 10)), room = duo.menuRoom(anchor: anchor)
                #expect(room.contains(anchor) && !room.insetBy(dx: duo.rail == nil ? 0 : ContextMenuLayout.duoMargin * duo.unit, dy: 0).intersects(fold), "\(duo.pose)")
            }
        }
    }

    /// A context menu on the unfolded device is whole, on one side of an active fold and never over its element.
    @Test func aMenuNeverCoversItsElement() throws {
        for window in Self.all {
            let duo = Duo(window), k = duo.unit
            guard duo.unfolded else { continue }
            // A cover of the library, a circle in the middle and one low at the side
            for element in [CGRect(x: 22, y: duo.column.maxY * 0.55, width: 390, height: 190), CGRect(x: 180, y: 260, width: 110, height: 150),
                            CGRect(x: 300, y: 420, width: 110, height: 110)] {
                for rows in [2, 4, 6] {
                    let room = duo.menuRoom(anchor: element, rows: rows), area = duo.menuArea(room), natural = DuoMenuPlacement.height(rows: rows)
                    let anchor = CGRect(x: (element.minX - room.minX) / k, y: (element.minY - room.minY) / k, width: element.width / k, height: element.height / k)
                    let (place, most) = try #require(DuoMenuPlacement.place(anchor, size: CGSize(width: 560, height: natural), natural: natural, area: area, below: false, underOnly: false))
                    let card = CGRect(x: place.x, y: place.y, width: 560, height: min(natural, most))
                    #expect(!card.intersects(anchor.insetBy(dx: -24, dy: -24)), "\(duo.pose) \(rows)")
                    #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(card), "\(duo.pose) \(rows)")
                }
            }
        }
    }

    /// The first-use hint has the column, and upright the half of its element, never both.
    @Test func theHintStandsOnOneSideOfTheFold() {
        for window in Self.all {
            let duo = Duo(window), high = CGRect(x: 50, y: 100, width: 20, height: 20), deep = CGRect(x: 50, y: duo.window.maxY - 100, width: 20, height: 20)
            for room in [duo.hintRoom(anchor: nil), duo.hintRoom(anchor: high), duo.hintRoom(anchor: deep)] {
                #expect(duo.window.contains(room))
                if let fold = window.fold { #expect(!room.intersects(fold.rect), "\(duo.pose)") }
            }
            if duo.rail == nil { #expect(duo.hintRoom(anchor: high).contains(high) && duo.hintRoom(anchor: deep).contains(deep), "\(duo.pose)") }
        }
    }

    /// Upright the inner display has DELOS's ordinary top bar.
    @Test func theRailIsThereOnlyWhereTheSystemPutsItsBarsVertically() {
        #expect(Self.all.map { Duo($0).rail != nil } == [true, true, true, false, false])
        #expect(Self.all.map { Duo($0).side != nil } == [false, true, true, true, false])
        #expect(Self.all.allSatisfy { Duo(Self.held($0)).side == nil || $0.pose == .clamshell })
    }

    /// Only the layouts without a rail have a side of their own, and what iPhone Duo's stage says takes no room in every other device's: a larger
    /// stage left Home on an iPad 10 points too low.
    @Test func theContentsSideIsIPhoneDuosAlone() {
        #expect(Self.all.map { Duo($0) }.map { $0.stage(in: $0.main).duoSide != nil } == [false, false, false, true, true])
        let tent = Duo(DuoWindow(size: CGSize(width: 678, height: 466)))
        #expect(tent.stage(in: tent.main).duoSide == nil)
        #expect(Stage(size: CGSize(width: 1210, height: 834)).duoSide == nil)
        // The stage without the two flags: they lie in its padding
        #expect(MemoryLayout<Stage>.stride == 104)
    }

    @Test func everyPoseHasTheSameStagePixelAndNoTextUnder11Points() {
        let stages = Self.all.map { Duo($0) }.map { $0.stage(in: $0.main) }
        #expect(Set(stages.map(\.scale)).count == 1)
        #expect(stages.allSatisfy { $0.shape == .compact && $0.tpx(14) == 11 })
    }
}

/// When the closed picture may unfold.
@Suite struct DuoUnfoldTests {
    private let closed = DuoTests.closed, open = DuoTests.all[1], book = DuoTests.all[2], seated = DuoTests.all[3]

    /// Whether the picture is unfolded after each report of the window with the hinge's status.
    private func unfolded(_ steps: [(DuoWindow, Bool?)]) -> [Bool] {
        var unfold = DuoUnfold()
        return steps.map { window, status in
            unfold.hinge(fullyOpen: status)
            return unfold.step(window)
        }
    }

    @Test func theLargerWindowAloneHoldsThePicture() {
        #expect(unfolded([(closed, false), (open, false), (open, true)]) == [false, false, true])
    }

    @Test func aFoldThatRestsPartlyOpenUnfoldsIt() {
        for window in [book, seated] { #expect(unfolded([(closed, false), (open, false), (window, false)]) == [false, false, true]) }
    }

    @Test func itStaysWhileTheDeviceClosesUntilTheOuterDisplay() {
        #expect(unfolded([(open, true), (open, false), (closed, false), (open, false)]) == [true, true, false, false])
    }

    /// A slow hand: the window grows, shrinks and grows again before the device is open.
    @Test func aSlowOpeningNeverUnfoldsBeforeItsEnd() {
        let slow = unfolded([closed, open, closed, open, closed, open].map { ($0, false) })
        #expect(!slow.contains(true))
    }

    /// Launched on the open device, before the hinge has said anything.
    @Test func withoutAHingeStatusTheInnerDisplayIsUnfolded() {
        #expect(unfolded([(open, nil)]) == [true] && unfolded([(closed, nil)]) == [false])
    }

    /// Between two windows an update has no hinge: that is no open device.
    @Test func anUpdateWithoutAHingeKeepsTheLastStatus() {
        #expect(unfolded([(closed, false), (open, nil), (open, true)]) == [false, false, true])
    }

    /// A hinge at rest that iOS calls neither open nor bent does not hold the picture for ever.
    @Test func aRestingHingeUnfoldsIt() {
        var unfold = DuoUnfold()
        unfold.hinge(fullyOpen: false)
        let before = unfold.step(open)
        unfold.rested()
        let after = unfold.step(open)
        #expect(!before && after)
    }

    /// From the tent straight into the seated pose: the upright layout stands still until the hinge rests, then it turns.
    @Test func openingUprightMovesNothing() {
        var held = DuoTests.all[4]
        held.unfolded = false
        let tent = Duo(DuoWindow(size: CGSize(width: 678, height: 466))), upright = Duo(held)
        #expect(!upright.unfolded && upright.main == upright.window)
        #expect(DuoMotion.path(from: tent, to: upright) == nil)
        #expect(DuoMotion.path(from: upright, to: Duo(seated)) == DuoMotion.turn)
    }
}

/// What the root does with each report of the window.
@Suite struct DuoChangeTests {
    private let closed = DuoTests.closed, open = DuoTests.all[1], book = DuoTests.all[2], seated = DuoTests.all[3], tall = DuoTests.all[4]
    private let tent = DuoWindow(size: CGSize(width: 678, height: 466))

    private func plan(_ shown: DuoWindow?, _ now: DuoWindow?, started: Bool = true, shell: Bool = true, holding: Bool = false) -> DuoChange {
        DuoChange.plan(shown: shown.map { Duo($0) }, reported: now, started: started, shellInFront: shell, holding: holding)
    }

    @Test func theFirstReportAndAnotherDeviceAreSetAtOnce() {
        #expect(plan(nil, open, started: false) == .set(Duo(open)) && plan(open, nil) == .set(nil) && plan(nil, nil) == .set(nil))
    }

    @Test func theClosedPictureStandsFirstAndThenUnfolds() {
        let held = DuoTests.held(open)
        // The window grew before the hinge was open: the held picture, without any hold yet
        #expect(plan(closed, held) == .glide(Duo(held)))
        // The hinge is open: it stands, and nothing has to be put first
        #expect(plan(held, open) == .hold(first: nil))
        // The window and the open hinge in one report, from the closed device and from the tent: the held picture comes first
        #expect(plan(closed, open) == .hold(first: Duo(held)) && plan(tent, open) == .hold(first: Duo(held)))
        // A second report inside the hold does not change what is shown
        #expect(plan(held, open, holding: true) == .hold(first: nil))
    }

    @Test func closingOrTurningEndsTheHold() {
        let held = DuoTests.held(open)
        #expect(plan(held, closed, holding: true) == .glide(Duo(closed)))
        #expect(plan(held, tall, holding: true) == .set(Duo(tall)) && plan(held, seated, holding: true) == .set(Duo(seated)))
        #expect(plan(tall, seated) == .glide(Duo(seated)) && plan(open, book) == .glide(Duo(book)))
    }

    @Test func aStreamHasTheWholeWindowAtOnce() {
        #expect(plan(closed, DuoTests.held(open), shell: false) == .glide(Duo(open)))
        #expect(plan(DuoTests.held(open), open, shell: false, holding: true) == .set(Duo(open)))
    }
}

/// The pose's movement ends with the screen it began on.
@MainActor @Suite(.serialized) struct DuoMotionEndTests {
    /// Closed and tent, and a stream on the inner display, have their new layout in the turn's first frame; a report that waits for the next turn of the
    /// run loop came after it.
    @Test func whatTurnsWholeIsLaidOutInTheSameUpdate() {
        let device = DuoDevice(), closed = DuoTests.closed, tent = DuoWindow(size: CGSize(width: 678, height: 466))
        device.report(closed)
        #expect(device.turnsWhole(to: tent))
        device.report(tent)
        #expect(device.window == tent)
        let open = DuoWindow(size: CGSize(width: 951, height: 669)), tall = DuoWindow(size: CGSize(width: 669, height: 951))
        #expect(!device.turnsWhole(to: open), "another display")
        device.report(open)
        #expect(!device.turnsWhole(to: tall))
        device.report(tall)
        #expect(device.window == open, "DELOS's own screens travel after the turn")
        device.stream = true
        #expect(device.turnsWhole(to: tall))
    }

    @Test func aNewScreenEntersAsAlwaysRightAfterTheDeviceOpened() {
        DuoDevice.shared.report(DuoTests.closed)
        DuoDevice.shared.report(DuoTests.all[1])
        defer {
            DuoMotion.current = nil
            DuoDevice.shared.screenChanged()
            DuoDevice.shared.clear()
        }
        DuoMotion.current = DuoMotion.unfold.animation
        #expect(DuoMotion.rebuilds && DuoMotion.current == DuoMotion.unfold.animation)
        DuoDevice.shared.screenChanged()
        #expect(!DuoMotion.rebuilds && DuoMotion.current == nil && !DuoMotion.still)
    }
}
