import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The description panel beside a list (Settings, PlayStation settings, per-game settings; 16:9's panel and a compact stage's
/// beside column) on every shape at every interface size (Android SettingsPanelFitTest): only the disc is pinned and everything else
/// scrolls as one area, which at rest shows the name's first line and the first line of help under it.
@Suite struct SettingsPanelFitTests {
    /// Unbounded's ascender + descender (hhea), em.
    private let unboundedInk = 1.24

    @Test func discGivesTheHelpItsOverflowBeforeItScrollsNeverUnderItsFloor() {
        // The Retroid Pocket Mini's beside panel (compactScale .75): the full disc while the help fits
        #expect(SettingsPanelLayout.disc(full: 90, overflow: -12) == 90)
        #expect(SettingsPanelLayout.disc(full: 90, overflow: 0) == 90)
        // Smaller by exactly what overflows, so nothing scrolls
        #expect(SettingsPanelLayout.disc(full: 90, overflow: 20) == 70)
        // Never under 56: what is left scrolls
        #expect(SettingsPanelLayout.disc(full: 90, overflow: 47) == SettingsPanelLayout.discMin)
        #expect(SettingsPanelLayout.disc(full: 120, overflow: 400) == SettingsPanelLayout.discMin)
        // A disc already under the floor keeps its size instead of growing
        #expect(SettingsPanelLayout.disc(full: 50, overflow: 30) == 50)
    }

    /// With reduced motion the help pages instead of travelling (Android HelpPagingTest): a controller reaches every line.
    @Test func reducedMotionPagesReachTheEndThenTheTop() {
        var value = 0.0, positions: [Double] = []
        for _ in 0..<5 { positions.append(value); value = HelpPaging.next(value, end: 500, page: 200) }
        #expect(positions == [0, 200, 400, 500, 0])
        // A page never stands still
        #expect(HelpPaging.next(0, end: 10, page: 0) == 1)
        // A page rests as long as the animated help travels over it: 20 stage px a second, 200 points at 2 points a px is 5 s
        #expect(HelpPaging.rest(page: 200, scale: 2) == 5)
        #expect(HelpPaging.rest(page: 1, scale: 2) == 0.3)
    }

    private let wide = [TestPanels.odin, TestPanels.sixteenTen, TestPanel(name: "21:9", widthPx: 2520, heightPx: 1080, dpi: 369)]
    private let compact = TestPanels.small + [TestPanel(name: "DDS bottom", widthPx: 960, heightPx: 720, dpi: 300),
                                              TestPanel(name: "DDS top", widthPx: 1200, heightPx: 720, dpi: 300)]

    /// The iPhones in landscape and the iPads (points), with their physical size.
    private func apple(_ size: Double) -> [(String, Stage)] {
        let phone = PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 3), se = PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: 2)
        let pad = PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2)
        return [("iPhone 16 Pro Max", 956.0, 440.0, phone), ("iPhone 16", 852, 393, phone), ("iPhone SE", 667, 375, se), ("iPad 11", 1194, 834, pad),
                ("iPad 13", 1376, 1032, pad)]
            .map { ($0.0, Stage(size: CGSize(width: $0.1, height: $0.2), sizing: StageSizing(mmPerPoint: $0.3, size: size))) }
    }

    /// Each screen's panel height where it stands beside its list (nil: the compact dock instead), as the screens place it.
    private func panels(_ stage: Stage) -> [String: Double?] {
        let bottom = SettingsLayout.bottom(stage)
        let listTop = SettingsLayout.listTop(stage)
        let gameTop = GameSettingsLayout.listTop(stage)
        func beside(_ rowsTop: Double) -> Bool { !stage.compact || SettingsFit.variant(stage, rowsTop: rowsTop) == .beside }
        let settings = stage.height - listTop - bottom
        let game = stage.height - (stage.compact ? gameTop : GameSettingsLayout.panelTop(stage)) - bottom
        return [
            "settings": beside(listTop + 14 + SettingsLayout.sectionHeading) ? settings : nil,
            "playstation": beside(listTop + 14) ? settings : nil,
            "game": beside(gameTop + GameSettingsLayout.compactListInnerTop) ? game : nil,
        ]
    }

    @Test func theNameAndTheHelpShowUnderTheDisc() {
        var checked = 0
        for size in TestPanels.sizes {
            let stages = (wide + compact).map { ("\($0)", $0.stage(size)) } + apple(size)
            for (name, stage) in stages {
                for (screen, height) in panels(stage) {
                    guard let height else { continue }
                    let id = "\(name) \(screen) \(size) (\(stage.width)x\(stage.height) \(stage.shape))"
                    let area = SettingsPanelLayout.scrollHeight(stage, panelHeight: height)
                    let title = 8 + 30 * unboundedInk
                    // The panel's help is 24 px at a line height of 1.45
                    let firstHelpLine = SettingsPanelLayout.gap + SettingsPanelLayout.helpTop + 24 * 1.45
                    #expect(area >= title + firstHelpLine, "\(id): a \(area) px area for \(title + firstHelpLine)")
                    checked += 1
                }
            }
        }
        #expect(checked > 50, "panels checked: \(checked)")
    }

    /// The wide panel keeps most of the approved room for its help under one line of name: at least two thirds of the 16:9 panel's at
    /// the Automatic size, on every wide shape at every size that keeps the stage wide (Android: the baseline is the approved 16:9
    /// panel; a larger interface is a smaller stage).
    @Test func theWidePanelKeepsMostOfItsRoomAtEverySize() {
        let odin = TestPanels.odin.stage()
        let at100 = panels(odin).mapValues { SettingsPanelLayout.scrollHeight(odin, panelHeight: $0!) }
        for panel in wide {
            for size in TestPanels.sizes {
                let s = panel.stage(size)
                if s.compact { continue }
                for (screen, height) in panels(s) {
                    let area = SettingsPanelLayout.scrollHeight(s, panelHeight: height!)
                    #expect(area >= at100[screen]! * 2 / 3, "\(panel) \(screen) \(size): \(area) of \(at100[screen]!)")
                }
            }
        }
    }
}
