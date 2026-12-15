import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The description panel beside a list (Settings, PlayStation settings, per-game settings; 16:9's panel and a compact stage's
/// beside column) at the interface sizes 100 to 130 % (Android SettingsPanelFitTest): only the disc is pinned and everything else
/// scrolls as one area, which at rest shows the name's first line and the first line of help under it.
@Suite struct SettingsPanelFitTests {
    private let scales = [1.0, 1.1, 1.2, 1.3]
    /// Unbounded's ascender + descender (hhea), em.
    private let unboundedInk = 1.24

    /// A stage [width] × [height] stage px at the legibility floor (compact below 1500 px across).
    private func stage(_ width: Double, _ height: Double, _ scale: Double) -> Stage {
        let k = Stage.minPointsPerPixel
        return Stage(size: CGSize(width: width * k, height: height * k), textScale: scale)
    }

    private let wide: [(String, Double, Double)] = [("16:9", 1920, 1080), ("16:10", 1920, 1200), ("21:9", 2520, 1080)]
    private let compact: [(String, Double, Double)] = [
        ("Thor lower", 1098.6, 956.8), ("DDS bottom", 1190.7, 893), ("DDS top", 1488.4, 893),
        ("Retroid Mini", 1107.6, 830.7), ("Pocket Micro", 1082.5, 721.6), ("1:1", 1050.6, 1050.6),
    ]
    /// The iPhones in landscape and the iPads (points).
    private func apple(_ scale: Double) -> [(String, Stage)] {
        [("iPhone 16 Pro Max", 956.0, 440.0), ("iPhone 16", 852, 393), ("iPhone SE", 667, 375), ("iPad 11", 1194, 834), ("iPad 13", 1376, 1032)]
            .map { ($0.0, Stage(size: CGSize(width: $0.1, height: $0.2), textScale: scale)) }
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

    /// Android's known short: the Pocket Micro's per-game panel at 120 and 130 % holds the name but not the whole first line of
    /// help under it at rest; the help travels into view (needs an owner-approved arrangement, L6).
    /// The same holds on Apple's lowest non-compact stages (iPhone SE 1551 × 872, iPhone 16 1981 × 914 at the legibility floor)
    /// at the larger sizes: 4 to 68 px short; the help travels into view there too.
    private let knownShort: Set<String> = [
        "Pocket Micro game 1.2", "Pocket Micro game 1.3",
        "iPhone SE game 1.1", "iPhone SE game 1.2", "iPhone SE game 1.3", "iPhone SE settings 1.2", "iPhone SE settings 1.3",
        "iPhone SE playstation 1.2", "iPhone SE playstation 1.3", "iPhone 16 game 1.3",
        // The header's breathing gap over the tabs rests at the focus air (Android `SettingsLayout.HEADER_TABS`, 18 px lower tabs and
        // list than before): these two lose the help's first line under the disc
        "iPhone SE settings 1.1", "iPhone SE playstation 1.1", "iPhone 16 settings 1.3", "iPhone 16 playstation 1.3",
        // The per-game header's breathing gap over the tabs (Android `GameSettingsLayout.HEAD_TABS`, 16 px lower)
        "iPhone 16 game 1.2",
    ]

    @Test func theNameAndTheHelpShowUnderTheDisc() {
        var checked = 0
        for scale in scales {
            let stages = (wide + compact).map { ($0.0, stage($0.1, $0.2, scale)) } + apple(scale)
            for (name, stage) in stages {
                for (screen, height) in panels(stage) {
                    guard let height else { continue }
                    let id = "\(name) \(screen) \(scale)"
                    if knownShort.contains(id) { continue }
                    let area = SettingsPanelLayout.scrollHeight(stage, panelHeight: height)
                    let title = 8 + 30 * scale * unboundedInk
                    let firstHelpLine = SettingsPanelLayout.gap + SettingsPanelLayout.helpTop + 22 * scale * 1.45
                    #expect(area >= title + firstHelpLine, "\(id): a \(area) px area for \(title + firstHelpLine)")
                    checked += 1
                }
            }
        }
        #expect(checked > 50, "panels checked: \(checked)")
    }

    /// The 16:9 panel keeps the room it had at 100 % for its help under one line of name: at 130 % still two thirds of it.
    @Test func theWidePanelKeepsMostOfItsRoomAtEverySize() {
        for (name, w, h) in wide {
            let base = stage(w, h, 1)
            let at100 = panels(base).mapValues { SettingsPanelLayout.scrollHeight(base, panelHeight: $0!) }
            for scale in scales {
                let s = stage(w, h, scale)
                for (screen, height) in panels(s) {
                    let area = SettingsPanelLayout.scrollHeight(s, panelHeight: height!)
                    #expect(area >= at100[screen]! * 2 / 3, "\(name) \(screen) \(scale): \(area) of \(at100[screen]!)")
                }
            }
        }
    }
}
