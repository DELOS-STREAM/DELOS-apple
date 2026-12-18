import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The benchmark's running page on short stages (Android BenchmarkRunningFitTest; audit P1 #19, prototype variant A): the orbit
/// scales 0.5–1 so the kicker, the step row, the bar and the percentage keep their size inside the content area. Texts are Figtree
/// lines (1.2 em) in stage px.
@Suite struct BenchmarkRunningFitTests {
    private func area(_ height: Double, safeBottom: Double = 0) -> Double {
        ContentArea(stageHeight: height, safeTop: 0, safeBottom: safeBottom, header: .edge, footer: .pageHintBar,
                    reach: FocusSpacing.pillReach()).height
    }

    private let rest = BenchmarkRunning.rest(kicker: 26 * 1.2, stepRow: 32 * 1.2, percent: 22 * 1.2)

    private func scale(_ height: Double, safeBottom: Double = 0) -> Double {
        BenchmarkRunning.orbitScale(areaHeight: area(height, safeBottom: safeBottom), restHeight: rest)
    }

    @Test func theOrbitScalesOnShortStages() {
        // The zoomed bars leave the Pocket Micro's orbit at .58
        #expect(abs(scale(TestPanels.micro.stage().height) - 0.58) < 0.015)
        #expect(abs(scale(TestPanels.retroidMini.stage().height) - 0.79) < 0.015)
    }

    @Test func standardShapesKeepTodaysOrbit() {
        for panel in TestPanels.standard + [TestPanels.square, TestPanels.thor] { #expect(scale(panel.stage().height) == 1, "\(panel)") }
    }

    @Test func theColumnStaysInsideTheAreaOnEveryShapeAtEveryInterfaceSize() {
        for panel in TestPanels.all {
            for size in TestPanels.sizes {
                let height = panel.stage(size).height
                let scale = scale(height)
                #expect(scale >= 0.5, "\(panel) at \(size): scale \(scale)")
                let column = BenchmarkRunning.orbit * scale + rest
                #expect(column <= area(height) + 0.01, "\(panel) at \(size) (\(height) high): \(column)")
            }
        }
        // The iPhones in landscape: a stage 872 to 1000 high, with the home indicator's 49 px
        for (height, bottom) in [(1000.0, 49.0), (914, 49), (872, 0)] {
            let column = BenchmarkRunning.orbit * scale(height, safeBottom: bottom) + rest
            #expect(column <= area(height, safeBottom: bottom) + 0.01, "\(height): \(column)")
        }
    }
}
