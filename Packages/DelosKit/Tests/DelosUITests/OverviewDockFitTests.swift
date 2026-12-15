import Testing
@testable import DelosUI

/// The overview viewer's dock on compact stages (Android DockFitTest; audit P1 #10, prototype variant B): today's frames where
/// Forward keeps its focus gap to the sound and the name its 120 px, else the count and the name in a caption beside Close with the
/// volume folded into Mute; on every shape the dock sits on the content area above the hint bar and Close's ring stays out of the
/// 64 px gap. The count ("3 / 12 ·") is about 89 px wide at 100 %, growing with the interface size.
@Suite struct OverviewDockFitTests {
    private typealias F = OverviewDockFit
    private struct Shape { let width: Double; let height: Double }

    /// Android's shapes, and the iPhones in landscape, the iPads and Apple TV (stage px).
    private let standard: [String: Shape] = [
        "16:9": Shape(width: 1920, height: 1080), "20:9": Shape(width: 2400, height: 1080), "Retroid 5": Shape(width: 1786, height: 1004),
        "4:3": Shape(width: 1452, height: 1089), "iPhone 16": Shape(width: 1981, height: 914), "iPad 11": Shape(width: 1920, height: 1341),
    ]
    private let compact: [String: Shape] = [
        "1:1": Shape(width: 1050.7, height: 1050.7), "Thor": Shape(width: 1098.6, height: 956.8), "Micro": Shape(width: 1082.4, height: 721.6),
        "Retroid Mini": Shape(width: 1107.6, height: 830.7), "split": Shape(width: 967.4, height: 1089),
    ]
    private let scales = [1.0, 1.2, 1.3]

    private func fit(_ shape: Shape, _ s: Double, items: Int = 12) -> OverviewDockFit {
        F.fit(stageWidth: shape.width,
              bottom: F.bottom(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0),
              closeTop: F.closeTop(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, closeSize: 76),
              forwardToSound: F.forwardToSound(shape.width),
              nameRoom: F.titleColumn(shape.width, items: items) - (89 * s + 10) - 10)
    }

    @Test func standardShapesKeepTodaysDock() {
        for (name, shape) in standard {
            for s in scales {
                let f = fit(shape, s)
                #expect(f.layout == .today, "\(name) \(s)")
                #expect(!f.muteOnly, "\(name) \(s)")
            }
        }
    }

    @Test func compactShapesTakeTheCaptionAndMuteOnlyAtEverySize() {
        for (name, shape) in compact {
            for s in scales {
                for items in [3, 12] {
                    let f = fit(shape, s, items: items)
                    #expect(f.layout == .caption, "\(name) \(s)")
                    #expect(f.muteOnly, "\(name) \(s)")
                }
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
        for shape in Array(standard.values) + Array(compact.values) {
            for s in scales {
                // Play's ring ends the rule's gap above the hint glyphs
                let f = fit(shape, s)
                #expect(abs(ScreenInsets.footerContent(.hintBar, textScale: s, safeBottom: 0) + ScreenInsets.gapBottom - (f.bottom - F.ringReach(124))) < 0.01)
            }
        }
    }

    @Test func closesRingStaysOutOfTheTopGap() {
        for shape in Array(standard.values) + Array(compact.values) {
            for s in scales {
                let f = fit(shape, s)
                #expect(f.closeTop - F.ringReach(76) >= ScreenInsets.gapTop - 0.01)
                #expect(abs(f.closeTop - 71.04) < 0.01)
            }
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
