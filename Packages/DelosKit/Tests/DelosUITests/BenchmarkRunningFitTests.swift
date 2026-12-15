import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The benchmark's running page on short stages (Android BenchmarkRunningFitTest; audit P1 #19, prototype variant A): the orbit
/// scales 0.5–1 so the kicker, the step row, the bar and the percentage keep their size inside the content area. Texts are Figtree
/// lines (1.2 em) at the interface size.
@Suite struct BenchmarkRunningFitTests {
    private let scales = [1.0, 1.2, 1.3]

    private func area(_ height: Double, _ s: Double, safeBottom: Double = 0) -> Double {
        ContentArea(stageHeight: height, textScale: s, safeTop: 0, safeBottom: safeBottom, header: .edge, footer: .pageHintBar,
                    reach: FocusSpacing.pillReach()).height
    }

    private func rest(_ s: Double) -> Double { BenchmarkRunning.rest(kicker: 26 * 1.2 * s, stepRow: 32 * 1.2 * s, percent: 22 * 1.2 * s) }

    private func scale(_ height: Double, _ s: Double, safeBottom: Double = 0) -> Double {
        BenchmarkRunning.orbitScale(areaHeight: area(height, s, safeBottom: safeBottom), restHeight: rest(s))
    }

    @Test func theOrbitScalesOnShortStages() {
        let expected: [Double: [Double]] = [721.6: [0.61, 0.54, 0.50], 830.7: [0.82, 0.76, 0.72]]
        for (height, want) in expected {
            for (i, s) in scales.enumerated() { #expect(abs(scale(height, s) - want[i]) < 0.015, "\(height) at \(s)") }
        }
        #expect(abs(scale(956.8, 1.3) - 0.97) < 0.01)
    }

    @Test func standardShapesKeepTodaysOrbit() {
        for s in scales {
            for height in [1080.0, 1200, 1050.7, 1089] { #expect(scale(height, s) == 1) }
        }
        #expect(scale(956.8, 1) == 1)
        #expect(scale(956.8, 1.2) == 1)
    }

    /// Android's heights plus the iPhones in landscape (a stage 914 to 1000 high with the home indicator's 49 px).
    @Test func theColumnStaysInsideTheArea() {
        for (height, bottom) in [(1080.0, 0.0), (1050.7, 0), (956.8, 0), (830.7, 0), (721.6, 0), (1089, 0), (1000, 49), (914, 49), (872, 0)] {
            for s in scales {
                let column = BenchmarkRunning.orbit * scale(height, s, safeBottom: bottom) + rest(s)
                #expect(column <= area(height, s, safeBottom: bottom) + 0.01, "\(height) at \(s): \(column)")
            }
        }
    }
}
