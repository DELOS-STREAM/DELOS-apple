import SwiftUI
import Testing
@testable import DelosUI

/// The overview viewer's dock on compact stages (Android DockFitTest; audit P1 #10, prototype variant B): today's frames where
/// Forward keeps its focus gap to the sound and the name its 120 px, else the count and the name in a caption beside Close with the
/// volume folded into Mute; on every shape and interface size the dock sits on the content area above the hint bar and Close's ring
/// stays out of the 64 px gap. The count ("3 / 12 ·") is about 89 px wide.
@Suite struct OverviewDockFitTests {
    private typealias F = OverviewDockFit

    /// Android's panels, and an iPhone in landscape and an iPad with their physical size.
    private let standard = [TestPanels.odin, TestPanels.twentyNine, TestPanel(name: "Retroid 5", widthPx: 1920, heightPx: 1080, dpi: 400), TestPanels.fourThree]
    private let compact = TestPanels.small + [TestPanel(name: "split", widthPx: 960, heightPx: 1080, dpi: 369)]

    private func iPad(_ size: Double = 1) -> Stage {
        Stage(size: CGSize(width: 1194, height: 834), sizing: StageSizing(mmPerPoint: PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2), size: size))
    }

    private func iPhone(_ size: Double = 1) -> Stage {
        Stage(size: CGSize(width: 852, height: 393), sizing: StageSizing(mmPerPoint: PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3), size: size))
    }

    private func fit(_ stage: Stage, items: Int = 12) -> OverviewDockFit {
        F.fit(stageWidth: stage.width,
              bottom: F.bottom(stageHeight: stage.height, safeTop: 0, safeBottom: 0),
              closeTop: F.closeTop(stageHeight: stage.height, safeTop: 0, safeBottom: 0, closeSize: 76),
              forwardToSound: F.forwardToSound(stage.width),
              nameRoom: F.titleColumn(stage.width, items: items) - (89 + 10) - 10)
    }

    /// Every stage the dock is checked on, at every interface size.
    private var all: [(String, Stage)] {
        TestPanels.sizes.flatMap { size in
            (standard + compact).map { ("\($0) at \(size)", $0.stage(size)) } + [("iPad 11 at \(size)", iPad(size)), ("iPhone 16 at \(size)", iPhone(size))]
        }
    }

    @Test func standardShapesKeepTodaysDock() {
        for (name, stage) in standard.map({ ("\($0)", $0.stage()) }) + [("iPad 11", iPad())] {
            let f = fit(stage)
            #expect(f.layout == .today, "\(name)")
            #expect(!f.muteOnly, "\(name)")
        }
    }

    @Test func compactShapesTakeTheCaptionAndMuteOnly() {
        // The iPhone in landscape at the Odin's physical size is a compact stage too, but its 1790 px give today's frames their room
        // (the dock is chosen by the width alone, as on Android); the other compact shapes are narrower
        let phone = fit(iPhone())
        #expect(iPhone().compact && phone.layout == .today && !phone.muteOnly)
        for (name, stage) in compact.map({ ("\($0)", $0.stage()) }) {
            for items in [3, 12] {
                let f = fit(stage, items: items)
                #expect(f.layout == .caption, "\(name)")
                #expect(f.muteOnly, "\(name)")
            }
        }
    }

    @Test func forwardToMuteIsMeasuredFromTheStageWidth() {
        #expect(abs(F.forwardToSound(1920) - 416) < 0.01)
        #expect(abs(F.forwardToSound(2400) - 656) < 0.01)
        #expect(abs(F.forwardToSound(1452) - 182) < 0.01)
        #expect(abs(F.forwardGap - 27.36) < 0.01)
        #expect(F.forwardToSound(1098.6) < F.forwardGap)
    }

    @Test func theDockSitsOnTheContentAreaAboveTheHintBar() {
        for (name, stage) in all {
            // Play's ring ends the rule's gap above the hint glyphs
            let f = fit(stage)
            #expect(abs(ScreenInsets.footerContent(.hintBar, safeBottom: 0) + ScreenInsets.gapBottom - (f.bottom - F.ringReach(124))) < 0.01, "\(name)")
        }
    }

    @Test func closesRingStaysOutOfTheTopGap() {
        for (name, stage) in all {
            let f = fit(stage)
            #expect(f.closeTop - F.ringReach(76) >= ScreenInsets.gapTop - 0.01, "\(name)")
            #expect(abs(f.closeTop - 71.04) < 0.01, "\(name)")
        }
    }

    /// Android OverviewDockTest: with the volume folded into Mute, the row has no slider, Right reaches Mute and nothing goes past it.
    @Test func withTheVolumeFoldedIntoMuteTheRowHasNoSlider() {
        #expect(!OverviewDockFocus.rows(playable: true, muteOnly: true).joined().contains(.volume))
        #expect(OverviewDockFocus.next.moved(.right, playable: true, muteOnly: true) == .mute)
        #expect(OverviewDockFocus.mute.moved(.right, playable: true, muteOnly: true) == nil)
        #expect(OverviewDockFocus.mute.moved(.up, playable: true, muteOnly: true) == .timeline)
        #expect(OverviewDockFocus.volume.surviving(playable: true, muteOnly: true) == .mute)
    }
}
