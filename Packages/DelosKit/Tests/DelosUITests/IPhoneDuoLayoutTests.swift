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

    @Test func thePoseComesFromTheWindowAndTheActiveFold() {
        #expect(DuoWindow(size: CGSize(width: 678, height: 466)).pose == .tent)
        #expect(Self.all.map(\.pose) == [.closed, .open, .book, .clamshell, .tall])
    }

    /// The closed display's picture is the trailing half of the open one: same size, same stage, same distance from the trailing edge.
    @Test func openingMovesNothingOfTheClosedPicture() {
        let duos = Self.all.prefix(3).map { Duo($0) }
        #expect(Set(duos.map { $0.stage(in: $0.main).width }) == [466 * 1.75])
        #expect(Set(duos.map { $0.stage(in: $0.main).height }) == [669 * 1.75])
        #expect(duos.allSatisfy { $0.window.maxX == $0.main.maxX && $0.main.minY == 0 && $0.rail?.width == 84 && $0.rail?.maxX == $0.window.maxX })
        #expect(Set(duos.map { $0.stage(in: $0.main).safe.trailing }) == [147])
        #expect(DuoMotion.animation(from: .closed, to: .open, reduced: false) == nil && DuoMotion.animation(from: .book, to: .closed, reduced: false) == nil)
        #expect(DuoMotion.animation(from: .tall, to: .clamshell, reduced: false) != nil)
    }

    @Test func nothingLiesInTheFoldAndThePartsDoNotOverlap() {
        for window in Self.all {
            let duo = Duo(window), parts = [duo.side, duo.main, duo.lower].compactMap { $0 }
            for (i, part) in parts.enumerated() {
                #expect(duo.window.contains(part) && part.width > 0)
                #expect(parts[(i + 1)...].allSatisfy { !$0.intersects(part) })
            }
            // The content's margin (36 stage pixels) clears what the fold takes of the main area in the book pose
            if let fold = duo.fold, duo.pose == .book { #expect(fold.maxX <= duo.main.minX + Duo.margin * duo.unit && duo.side?.maxX == fold.minX) }
            if let fold = duo.fold, duo.pose == .clamshell { #expect(duo.main.maxY == fold.minY && duo.lower?.minY == fold.maxY) }
        }
    }

    /// Upright the inner display has DELOS's ordinary top bar.
    @Test func theRailIsThereOnlyWhereTheSystemPutsItsBarsVertically() {
        #expect(Self.all.map { Duo($0).rail != nil } == [true, true, true, false, false])
        #expect(Self.all.map { Duo($0).side != nil } == [false, true, true, false, false])
    }

    @Test func everyPoseHasTheSameStagePixelAndNoTextUnder11Points() {
        let stages = Self.all.map { Duo($0) }.map { $0.stage(in: $0.main) }
        #expect(Set(stages.map(\.scale)).count == 1)
        #expect(stages.allSatisfy { $0.shape == .compact && $0.tpx(14) == 11 })
    }
}
