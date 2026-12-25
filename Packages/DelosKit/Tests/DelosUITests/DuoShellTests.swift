import CoreGraphics
import DelosCore
import DelosData
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI

/// The shell around the screens on iPhone Duo: the rail, the background, the hint row, the side menu, the hints and the start screen.
@MainActor @Suite struct DuoShellTests {
    private var poses: [Duo] { DuoTests.all.map { Duo($0) } }
    /// Closed, open and partly open: the poses with the rail.
    private var railed: [Duo] { poses.filter { $0.rail != nil } }

    @Test func theBackgroundFillsTheWindowAndStaysWhenTheDeviceOpens() {
        for duo in poses { #expect(duo.backdrop.contains(duo.window), "\(duo.pose)") }
        // One rectangle hanging on the trailing top corner
        #expect(Set(railed.map { "\($0.window.maxX - $0.backdrop.maxX) \($0.backdrop.minY) \($0.backdrop.size)" }).count == 1)
        for duo in poses {
            let reach = duo.reach(duo.window, from: duo.stage(in: duo.main))
            #expect(duo.main.width + reach.leading + reach.trailing == duo.window.width && duo.main.height + reach.top + reach.bottom == duo.window.height)
            // A stream has the whole window already; the bars' zoom changes nothing
            #expect(duo.reach(duo.window, from: duo.stage(in: duo.window)) == EdgeInsets())
            #expect(duo.reach(duo.window, from: duo.stage(in: duo.main).zoomed(by: 1.15)) == reach)
        }
    }

    @Test func theRailsButtonsFitWithRoomForTheScreensOwn() {
        let layout = DuoRailLayout.self, stage = railed[0].stage(in: railed[0].main)
        #expect(layout.first == 302, "the prototype's Back")
        #expect(layout.navButton + 2 * StatusBarLayout.navPadding <= Duo.railWidth)
        let nav = layout.first + layout.back + layout.gap + layout.nav(3)
        // The side menu's button and three of the screen's
        #expect(stage.height - layout.bottom - 4 * layout.button - 3 * layout.gap - nav >= layout.gap)
        // The hint row on the last button's line stays under the content
        for duo in railed { #expect(layout.footer <= duo.stage(in: duo.main).contentArea().bottom) }
    }

    @Test func leftFromTheRailGoesBackToTheContent() {
        #expect(TopNav.railMoves(0, of: 3, entry: "cover") == [.left: "cover"])
        #expect(TopNav.railMoves(2, of: 3, entry: "cover") == [.left: "cover", .down: "cover"])
        #expect(TopNav.railMoves(2, of: 3, entry: nil).isEmpty)
    }

    @Test func aFingerHasNoHintsBesideTheRailAndThePointerNoSecondFilter() {
        let hints = [Hint(button: .pad(.south), label: "Start"), Hint(button: .pad(.north), label: "Filter", tappable: true)]
        #expect(ShellHintBar.beside(hints, kind: .touch).isEmpty)
        #expect(ShellHintBar.beside(hints, kind: .pointer).map(\.label) == ["Start"])
        #expect(ShellHintBar.beside(hints, kind: .controller).count == 2)
    }

    @Test func theSideMenuStandsWholeOnOneHalfBesideTheRail() {
        for duo in poses where duo.pose != .tall {
            let stage = duo.stage(in: duo.menu), style = SideMenuStyle(device: .window, stage: stage), frame = style.frame(stage)
            #expect(style.kind == .box && frame.width >= 600 && frame.maxX <= stage.width - stage.railWidth)
            let box = CGRect(x: frame.minX * duo.unit, y: frame.minY * duo.unit, width: frame.width * duo.unit, height: frame.height * duo.unit)
                .offsetBy(dx: duo.menu.minX, dy: duo.menu.minY)
            #expect(duo.menu.contains(box) && (duo.fold.map { !$0.intersects(box) } ?? true), "\(duo.pose)")
        }
    }

    /// The first-use hint is as wide as the content, never half of it, and stays beside the rail.
    @Test func theHintTakesTheContentsWidth() {
        let stage = railed[0].stage(in: railed[0].main)
        let width = HintLayout.width(.aboveEnd, stageWidth: stage.width, safeLeft: 0, safeRight: stage.railWidth, side: Duo.margin, duo: true)
        #expect(abs(width - (stage.width - stage.railWidth - 2 * Duo.margin)) < 0.01 && width > HintSize.homeMinWidth)
        let box = HintLayout.place(.bottom, stageWidth: stage.width, areaTop: 150, areaBottom: 1000, safeLeft: 0, safeRight: stage.railWidth,
                                   hintWidth: width, hintHeight: 200, anchor: nil, side: Duo.margin)
        #expect(abs(box.left - Duo.margin) < 0.01 && box.right <= stage.width - stage.railWidth)
        #expect(toastTextDuoWidth(stageWidth: stage.width, rail: stage.railWidth) + 92 + 24 + 26 <= width + 0.01)
    }

    /// The start screen's column with short and long texts: inside the area, the gaps at their floor at least.
    @Test func theStartColumnFitsBesideTheRail() {
        for duo in railed {
            let stage = duo.stage(in: duo.column)
            for (heading, status, label, notice) in [(98.0, 0.0, 94.0, 56.0), (98, 28, 128, 84), (135, 56, 128, 112)] {
                let fit = DuoStartFit(stage: stage, heading: heading, status: status, label: label, notice: notice, unfolded: duo.unfolded)
                #expect(fit.gap >= DuoStartFit.leastGap && fit.side >= DuoStartFit.leastOpen)
                #expect(fit.top >= DuoStartFit.start(unfolded: duo.unfolded) && fit.top + fit.height <= stage.height - stage.contentArea().bottom + 0.01, "\(fit)")
            }
        }
    }

    /// Unfolded, the rings of the start screen's outer circles keep to the column and its circles keep the focus air.
    @Test func theStartCirclesStayInTheColumn() {
        for side in stride(from: DuoStartFit.leastOpen, through: DuoStartFit.bigSide, by: 14) {
            for item in [204.0, 215] {
                let gap = DuoStartFit.gap(3, side: side, item: item, unfolded: true), reach = CircleRowLayout.reach(side)
                #expect(2 * item + 2 * gap + side + 2 * reach <= 725.01, "\(side)")
                #expect(item + gap - side >= reach + FocusSpacing.air, "\(side)")
            }
        }
    }

    /// The controller never reaches the start screen's side that is not shown.
    @Test func theHiddenSideOfTheStartScreenIsOutOfReach() {
        for id in ["pair", StartFocus.pcSettings, StartScreen.pcID("a")] {
            #expect(StartFocus.hidden(id, playStation: true) && !StartFocus.hidden(id, playStation: false))
        }
        for id in ["ps-pair", StartFocus.psSettings, "ps-a"] { #expect(StartFocus.hidden(id, playStation: false) && !StartFocus.hidden(id, playStation: true)) }
        #expect(!StartFocus.hidden("profile", playStation: true) && !StartFocus.hidden("profile", playStation: false))
    }
}
