import CoreGraphics
import SwiftUI
import DelosInput
import Testing
@testable import DelosUI

@Suite struct FocusGeometryTests {
    let current = CGRect(x: 100, y: 100, width: 100, height: 100)

    @Test func movesToTheItemInTheDirection() {
        let next = FocusGeometry.next(from: current, direction: .right, candidates: [
            "left": CGRect(x: -100, y: 100, width: 100, height: 100),
            "right": CGRect(x: 300, y: 100, width: 100, height: 100),
        ])
        #expect(next == "right")
    }

    @Test func prefersAnItemStraightAheadOverACloserOneOffToTheSide() {
        let next = FocusGeometry.next(from: current, direction: .right, candidates: [
            "ahead": CGRect(x: 500, y: 100, width: 100, height: 100),
            "diagonal": CGRect(x: 260, y: 300, width: 100, height: 100),
        ])
        #expect(next == "ahead")
    }

    @Test func staysWhenNothingLiesInTheDirection() {
        let next = FocusGeometry.next(from: current, direction: .up, candidates: [
            "right": CGRect(x: 300, y: 100, width: 100, height: 100),
        ])
        #expect(next == nil)
    }
}

@MainActor
@Suite struct FocusModelTests {
    @Test func commandsMoveTheFocusAndActivateTheFocusedItem() async {
        let model = FocusModel(initial: AnyHashable("a"))
        var activated: [String] = []
        model.register("a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) { activated.append("a") }
        model.register("b", frame: CGRect(x: 50, y: 0, width: 10, height: 10)) { activated.append("b") }
        #expect(model.handle(.left) == false)
        #expect(model.handle(.right))
        #expect(model.focused == AnyHashable("b"))
        #expect(model.handle(.accept))
        #expect(activated == ["b"])
        // The focused item goes away while another stays: the focus moves on once the layout has settled
        model.unregister("b")
        await Task.yield()
        #expect(model.focused == AnyHashable("a"))
    }

    @Test func anOldDrawingLeavingAfterItsRebuiltOneKeepsTheItemInReach() async {
        // A rebuilt list (Settings' rows after their store changed) draws each row anew before the old drawing goes: the
        // old one's leaving must not take the new one out of the controller's reach
        let model = FocusModel(initial: AnyHashable("top"))
        let old = FocusOwner(), new = FocusOwner()
        model.register("top", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) {}
        model.register("row", frame: CGRect(x: 0, y: 40, width: 10, height: 10), owner: ObjectIdentifier(old)) {}
        model.register("row", frame: CGRect(x: 0, y: 50, width: 10, height: 10), owner: ObjectIdentifier(new)) {}
        model.unregister("row", owner: ObjectIdentifier(old))
        #expect(model.registeredFrames[AnyHashable("row")] == CGRect(x: 0, y: 50, width: 10, height: 10))
        #expect(model.handle(.down))
        #expect(model.focused == AnyHashable("row"))
        // Its last drawing gone, the row is gone
        model.unregister("row", owner: ObjectIdentifier(new))
        #expect(model.registeredFrames[AnyHashable("row")] == nil)
    }

    /// Two drawings of one item, one in a scrolling row and one on a panel that fades out: once it is gone the row's place counts again.
    @Test func aDrawingInARowCountsAgainWhenTheOtherOneLeaves() {
        let model = FocusModel(initial: AnyHashable("top")), row = RowAnchor(), inRow = FocusOwner(), onPanel = FocusOwner()
        row.measured = CGPoint(x: 100, y: 0)
        model.register("top", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) {}
        model.register("tile", frame: CGRect(x: 5, y: 40, width: 10, height: 10), moves: [.left: "top"], owner: ObjectIdentifier(inRow), row: row) {}
        model.register("tile", frame: CGRect(x: 700, y: 9, width: 10, height: 10), owner: ObjectIdentifier(onPanel)) {}
        model.unregister("tile", owner: ObjectIdentifier(onPanel))
        #expect(model.frameNow("tile") == CGRect(x: 105, y: 40, width: 10, height: 10))
        model.focus("tile")
        #expect(model.handle(.left) && model.focused == AnyHashable("top"))
    }

    @Test func aScreenThatLeavesKeepsItsFocusForTheWayBack() async {
        let model = FocusModel(initial: AnyHashable("b"))
        model.register("a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) {}
        model.register("b", frame: CGRect(x: 50, y: 0, width: 10, height: 10)) {}
        // Every item of the screen unregisters as it goes, the focused one first
        model.unregister("b")
        model.unregister("a")
        await Task.yield()
        #expect(model.focused == AnyHashable("b"))
        // When the screen is back its items register again, and the focus is where it was
        model.register("a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)) {}
        model.register("b", frame: CGRect(x: 50, y: 0, width: 10, height: 10)) {}
        #expect(model.focused == AnyHashable("b"))
    }

    @Test func aCoveredScreenKeepsItsFocusWhileSomeOfItsItemsAreStillThere() async {
        // The library's top navigation goes with the screen change before its covers: the focus on Settings' button must not
        // fall to the cover nearest to it, the return lands on the game that was left
        let navigator = Navigator(root: .start, focus: "start")
        navigator.push(.home(hostID: "pc"), focus: "nav-settings")
        let home = navigator.focus
        home.register("nav-settings", frame: CGRect(x: 600, y: 10, width: 50, height: 50)) {}
        home.register("app-6", frame: CGRect(x: 600, y: 600, width: 200, height: 300)) {}
        navigator.push(.settings, focus: "first-row")
        #expect(home.parked && !navigator.focus.parked)
        home.unregister("nav-settings")
        await Task.yield()
        #expect(home.focused == AnyHashable("nav-settings"))
        _ = navigator.back()
        #expect(!home.parked)
    }

    @Test func theNearestItemTakesTheFocusWhenTheStartedGameIsGoneAfterTheStream() {
        // The game's cover left the row during the stream (Android FocusTrackerReturnTest): the cover nearest to where it was
        // takes the focus once the library is back, so the controller is not left without one
        let navigator = Navigator(root: .home(hostID: "pc"), focus: "app-2")
        let home = navigator.focus
        home.register("app-1", frame: CGRect(x: 0, y: 600, width: 200, height: 300)) {}
        home.register("app-2", frame: CGRect(x: 300, y: 600, width: 200, height: 300)) {}
        navigator.push(.stream(hostID: "pc", appID: 2))
        home.unregister("app-2")
        home.unregister("app-1")
        _ = navigator.back()
        home.register("nav-settings", frame: CGRect(x: 600, y: 10, width: 50, height: 50)) {}
        home.register("app-1", frame: CGRect(x: 0, y: 600, width: 200, height: 300)) {}
        home.returnFocus()
        #expect(home.focused == AnyHashable("app-1"))
    }

    @Test func theStartedGameKeepsTheFocusWhenItIsStillThere() {
        let navigator = Navigator(root: .home(hostID: "pc"), focus: "app-2")
        let home = navigator.focus
        home.register("app-1", frame: CGRect(x: 0, y: 600, width: 200, height: 300)) {}
        home.register("app-2", frame: CGRect(x: 300, y: 600, width: 200, height: 300)) {}
        navigator.push(.stream(hostID: "pc", appID: 2))
        home.unregister("app-2")
        _ = navigator.back()
        home.register("app-2", frame: CGRect(x: 300, y: 600, width: 200, height: 300)) {}
        home.returnFocus()
        #expect(home.focused == AnyHashable("app-2"))
    }
}

/// Cases from StagePlannerTest in DELOS for Android, plus the owner's Apple devices.
@Suite struct StageTests {
    @Test func theOdinKeepsTheFullStage() {
        // AYN Odin 2 Portal: 1920 × 1080 px at 2.306 px per dp
        let stage = Stage(size: CGSize(width: 1920 / 2.306, height: 1080 / 2.306))
        #expect(stage.width == 1920 && stage.height == 1080)
        #expect(abs(stage.scale - 0.4336) < 0.0001)
        #expect(stage.shape == .standard)
    }

    @Test func aSmallWindowKeepsTheLegibilityFloorAndGetsFewerPixels() {
        let stage = Stage(size: CGSize(width: 800, height: 450))
        #expect(stage.scale == Stage.minPointsPerPixel)
        #expect(abs(stage.width - 800 / 0.43) < 0.01 && abs(stage.height - 450 / 0.43) < 0.01)
        #expect(stage.shape == .standard)
    }

    @Test func iPhone14ProMaxInLandscapeIsAWideStageAtTheFloor() {
        let stage = Stage(size: CGSize(width: 932, height: 430))
        #expect(stage.scale == Stage.minPointsPerPixel)
        #expect(abs(stage.height - 430 / 0.43) < 0.01)
        #expect(stage.shape == .wide)
        #expect(abs(stage.px(1000) - 430) < 1e-9)
    }

    @Test func iPadPro13InLandscapeIsATallStage() {
        let stage = Stage(size: CGSize(width: 1376, height: 1032))
        #expect(stage.width == 1920)
        #expect(stage.height > 1080)
        #expect(stage.shape == .tall)
    }

    @Test func shapesFollowTheAspect() {
        #expect(Stage(size: CGSize(width: 1024, height: 768)).height == 1440)
        #expect(Stage(size: CGSize(width: 1024, height: 768)).shape == .tall)
        #expect(Stage(size: CGSize(width: 1000, height: 625)).shape == .tall)
        #expect(Stage(size: CGSize(width: 1000, height: 1000)).shape == .compact)
        #expect(Stage(size: CGSize(width: 1000, height: 800)).shape == .compact)
        #expect(Stage(size: CGSize(width: 1100, height: 470)).shape == .wide)
        #expect(Stage.classify(width: 1920, height: 1056) == .standard)
        #expect(Stage.classify(width: 1976, height: 1080) == .standard)
        #expect(Stage.classify(width: 2100, height: 1080) == .wide)
    }

    @Test func theSafeAreaIsInStagePixels() {
        let stage = Stage(size: CGSize(width: 932, height: 430), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))
        #expect(abs(stage.safe.leading - 59 / 0.43) < 1e-9)
        #expect(abs(stage.safe.bottom - 21 / 0.43) < 1e-9)
    }
}

@Suite struct TVStageTests {
    @Test func theTVTitleSafeAreaRaisesTheSystemOnesAndNothingElse() {
        let system = EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80)
        let safe = Stage.safeArea(system: system, minimum: Stage.tvTitleSafeArea)
        #expect(safe.top == 60 && safe.bottom == 60 && safe.leading == 90 && safe.trailing == 90)
        #expect(Stage.safeArea(system: EdgeInsets(top: 0, leading: 59, bottom: 0, trailing: 0), minimum: EdgeInsets()).leading == 59)
        // A 1080p and a 4K Apple TV both give the app 1920 × 1080 points
        let stage = TestPanels.appleTV()
        #expect(stage.scale == StageSizing.tvFitShare && abs(stage.safe.leading * stage.scale - 90) < 1e-9)
    }

    /// The legibility floor does not take the TV's share back: at every interface scale the stage is as large as the share makes it.
    @Test(arguments: [0.8, 1, 1.2])
    func theTVsShareHoldsAtEveryInterfaceScale(size: Double) {
        let stage = TestPanels.appleTV(size)
        #expect(abs(stage.scale - StageSizing.tvFitShare * size) < 1e-9 && stage.scale > Stage.minPointsPerPixel)
        #expect(!stage.compact && stage.shape == .standard)
        // Android's TV stage, 2400 × 1350, inside the title-safe area
        if size == 1 {
            #expect(stage.height - stage.safe.top - stage.safe.bottom >= 1350 && stage.width - stage.safe.leading - stage.safe.trailing >= 2400)
        }
    }

    @Test func captionsAreRaisedToTheTVMinimumAndLargerTextIsKept() {
        let tv = TestPanels.appleTV()
        #expect(abs(tv.tpx(16) - tv.px(24)) < 1e-9 && tv.tpx(26) == tv.px(26) && abs(tv.textStagePx(16) - 24) < 1e-9)
        #expect(Stage(size: CGSize(width: 1920, height: 1080), minimumText: 0).tpx(16) == 16)
    }

    /// Text is never under 11 points on a device in the hands or a Mac, and what was large enough keeps its size (`StagePlannerTest.kt ·
    /// theSmallestTextIsElevenPointsOnThePanel`).
    @Test func theSmallestTextIsElevenPoints() {
        for panel in TestPanels.iPhones + [TestPanels.iPadPro13, TestPanels.iPadAir11, TestPanels.iPadMini] {
            let stage = panel.stage()
            #expect(stage.tpx(14) == 11 && stage.tpx(28) == stage.px(28), "\(panel)")
        }
        // The outer display of iPhone Duo: 678 × 466 points
        let duo = Stage(size: CGSize(width: 678, height: 466), minimumText: nil)
        #expect(duo.tpx(14) == 11)
    }

    @Test func theSmallestTextNeverOutgrowsTheRowsItBelongsTo() {
        for panel in TestPanels.iPhones {
            for size in TestPanels.sizes { #expect(panel.stage(size).textStagePx(0) <= Stage.maxSmallestText + 1e-9, "\(panel) at \(size)") }
        }
        #expect(TestPanels.micro.stage(0.8).textStagePx(14) <= Stage.maxSmallestText)
    }

    @Test func aCableShowsTheEthernetIconAndWiFiComesFirst() {
        #expect(WifiStatus(satisfied: true, usesWifi: false, wired: true).icon == Symbols.ethernet)
        #expect(WifiStatus(satisfied: true, usesWifi: true, wired: true) == .connected)
        #expect(WifiStatus(satisfied: true, usesWifi: false).icon == Symbols.wifiOff)
        #expect(WifiStatus(satisfied: false, usesWifi: false, wired: true) == .none)
    }

    @Test func theTVCommandsAreTheOnesTheSystemHasNoEventFor() {
        #expect(MenuInput.tvCommands == [.menu, .options, .toastAction, .previousTab, .nextTab, .previousSubTab, .nextSubTab])
    }
}
