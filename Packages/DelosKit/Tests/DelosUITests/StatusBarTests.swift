import DelosData
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

@Suite struct StatusClockTests {
    /// 2026-11-16 15:07:00 UTC.
    let date = Date(timeIntervalSince1970: 1_795_360_020)
    let utc = TimeZone(identifier: "UTC")!

    @Test func twelveAndTwentyFourHoursInTheLanguage() {
        let us = Locale(identifier: "en_US")
        #expect(StatusClock.text(date, format: .h12, locale: us, timeZone: utc) == "3:07 PM")
        #expect(StatusClock.text(date, format: .h24, locale: us, timeZone: utc) == "15:07")
        let czech = Locale(identifier: "cs_CZ")
        #expect(StatusClock.text(date, format: .h24, locale: czech, timeZone: utc) == "15:07")
        #expect(StatusClock.text(date, format: .h12, locale: czech, timeZone: utc).hasPrefix("3:07"))
    }

    @Test func systemFollowsTheLocalesHourCycle() {
        #expect(!StatusClock.uses24Hours(.system, locale: Locale(identifier: "en_US")))
        #expect(StatusClock.uses24Hours(.system, locale: Locale(identifier: "de_DE")))
        // The device's 24-Hour Time switch reaches the locale as its hour cycle
        #expect(StatusClock.uses24Hours(.system, locale: Locale(identifier: "en_US@hours=h23")))
        #expect(!StatusClock.uses24Hours(.system, locale: Locale(identifier: "de_DE@hours=h12")))
        #expect(!StatusClock.uses24Hours(.h12, locale: Locale(identifier: "de_DE")))
        #expect(StatusClock.uses24Hours(.h24, locale: Locale(identifier: "en_US")))
    }

    @Test func theNarrowNoBreakSpaceBeforeAMOrPMBecomesASpace() {
        for id in ["en_US", "en_GB", "ja_JP", "ko_KR", "zh_CN", "pl_PL", "fr_FR", "es_ES", "it_IT", "pt_BR"] {
            let text = StatusClock.text(date, format: .h12, locale: Locale(identifier: id), timeZone: utc)
            #expect(!text.contains("\u{202F}"), "\(id): \(text)")
            #expect(!StatusClock.pattern(.h12, locale: Locale(identifier: id)).contains("\u{202F}"))
        }
    }
}

@Suite struct DeviceStatusTests {
    @Test func theBatteryIsGreenAboveTwentyPercentOrWhileCharging() {
        #expect(BatteryStatus(level: 0.21, charging: false).low == false)
        #expect(BatteryStatus(level: 0.2, charging: false).low)
        #expect(BatteryStatus(level: 0.05, charging: false).low)
        #expect(BatteryStatus(level: 0.05, charging: true).low == false)
    }

    @Test func theChargeFillsAtLeastASliverAndThePercentIsRounded() {
        #expect(BatteryStatus(level: 0, charging: false).fill == 0.04)
        #expect(BatteryStatus(level: 0.5, charging: false).fill == 0.5)
        #expect(BatteryStatus(level: 0.875, charging: false).percent == "88%")
        #expect(BatteryStatus(level: 1, charging: false).percent == "100%")
        #expect(BatteryStatus(level: 0.004, charging: false).percent == "0%")
    }

    @Test func anUnknownBatteryIsNotShown() {
        #expect(BatteryStatus(level: -1, state: .unknown) == nil)
        #expect(BatteryStatus(level: 0.5, state: .unknown) == nil)
        #expect(BatteryStatus(level: -1, state: .unplugged) == nil)
        #expect(BatteryStatus(level: 0.5, state: .unplugged) == BatteryStatus(level: 0.5, charging: false))
        #expect(BatteryStatus(level: 0.5, state: .charging)?.charging == true)
        #expect(BatteryStatus(level: 1, state: .full)?.charging == true)
    }

    @Test func wifiShowsOnlyForASatisfiedWifiPath() {
        #expect(WifiStatus(satisfied: true, usesWifi: true) == .connected)
        #expect(WifiStatus(satisfied: false, usesWifi: true) == .none)
        #expect(WifiStatus(satisfied: true, usesWifi: false) == .none)
        #expect(WifiStatus.connected.icon == Symbols.wifi)
        #expect(WifiStatus.none.icon == Symbols.wifiOff)
    }
}

/// The cases of `StatusBarFitTest` in DELOS for Android.
@Suite struct StatusBarFitTests {
    let c = StatusBarLayout.self

    @Test func theNavigationPillsWidth() {
        #expect(c.navWidth(buttons: 0, button: 56, gap: 14) == 0)
        #expect(c.navWidth(buttons: 3, button: 56, gap: 14) == 3 * 56 + 2 * 14 + 16)
        #expect(c.navWidth(buttons: 2, button: 64, gap: 6) == 2 * 64 + 6 + 16)
    }

    @Test func placeBetweenCentresWhenItFitsElseUsesTheFreeSpace() {
        #expect(c.placeBetween(start: 0, end: 100, width: 20, centre: 50) == 40)
        #expect(c.placeBetween(start: 50, end: 100, width: 20, centre: 50) == 65)
        #expect(c.placeBetween(start: 0, end: 10, width: 20, centre: 5) == nil)
    }

    @Test func aWideBarKeepsTheNavigationCentred() {
        let fit = c.fit(width: 1488, sideLeft: 72, sideRight: 72) { _ in StatusBarWidths(left: 200, nav: 200, right: 260) }
        #expect(fit.step == .full && fit.centred && fit.fits)
        #expect(fit.navX == 744 - 100)
    }

    @Test func aLopsidedBarMovesTheNavigationIntoTheFreeSpace() {
        let fit = c.fit(width: 1200, sideLeft: 72, sideRight: 72) { _ in StatusBarWidths(left: 500, nav: 200, right: 200) }
        #expect(fit.step == .full && !fit.centred && fit.fits)
        let start = 72.0 + 500 + 24, end = 1200.0 - 72 - 200 - 24
        #expect(fit.navX == start + (end - start - 200) / 2)
    }

    @Test func aNarrowBarTightensThenDropsThePercentage() {
        let widths: (StatusBarStep) -> StatusBarWidths = { step in
            switch step {
            case .full: StatusBarWidths(left: 300, nav: 220, right: 330)
            case .tight: StatusBarWidths(left: 300, nav: 200, right: 300)
            case .noPercent: StatusBarWidths(left: 300, nav: 200, right: 240)
            }
        }
        // The navigation needs 822, 792 and 732 stage pixels beside it
        let tight = c.fit(width: 1000, sideLeft: 72, sideRight: 72, widths: widths)
        #expect(tight.step == .tight && tight.fits)
        let bare = c.fit(width: 950, sideLeft: 72, sideRight: 72, widths: widths)
        #expect(bare.step == .noPercent && bare.fits)
        let none = c.fit(width: 800, sideLeft: 72, sideRight: 72, widths: widths)
        #expect(none.step == .noPercent && !none.fits && !none.centred)
        #expect(none.navX == 72 + 300 + (800 - 144 - 300 - 240 - 200) / 2)
    }

    @Test func aMissingClusterNeedsNoGap() {
        let fit = c.fit(width: 600, sideLeft: 72, sideRight: 72) { _ in StatusBarWidths(left: 0, nav: 200, right: 0) }
        #expect(fit.centred && fit.navX == 200)
    }
}

/// The interface scale scales the whole stage, text and sizes alike; the bars are zoomed as a whole by ``BarZoom`` (Android's `tpx`
/// and `ZoomedBar`).
@Suite struct InterfaceScaleTests {
    @Test func textAndSizesFollowTheStage() {
        let stage = Stage(size: CGSize(width: 932, height: 430), sizing: StageSizing(size: 1.2))
        #expect(abs(stage.scale - Stage.minPointsPerPixel * 1.2) < 1e-12)
        #expect(stage.tpx(100) == stage.px(100))
        #expect(abs(stage.px(100) - 51.6) < 1e-9)
    }

    @Test func aZoomedBarHasFewerLargerStagePixels() {
        let stage = Stage(size: CGSize(width: 932, height: 430), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))
        let zoom = BarZoom.defaultFactor
        let bar = stage.zoomed(by: zoom)
        #expect(abs(bar.scale - stage.scale * zoom) < 1e-12)
        #expect(abs(bar.width - stage.width / zoom) < 1e-9 && abs(bar.height - stage.height / zoom) < 1e-9)
        #expect(abs(bar.safe.leading - stage.safe.leading / zoom) < 1e-9)
        #expect(bar.shape == stage.shape)
        // The same points across: the bar's stage covers the window
        #expect(abs(bar.px(bar.width) - stage.px(stage.width)) < 1e-9)
        // Text in the bar is the zoom larger than text outside it
        #expect(abs(bar.tpx(30) - stage.tpx(30) * zoom) < 1e-9)
    }

    @Test func aZoomOfOneIsTheStage() {
        let stage = Stage(size: CGSize(width: 1376, height: 1032))
        #expect(stage.zoomed(by: 1) == stage)
    }
}

/// The start screen's `PC | PlayStation` switch on the status bar's line (Android `StatusBarWindowButtonsTest`): bar pixels as
/// Android's `StatusBarFitTest` measured them: the logo 40, the wordmark 175, 18 between them; Wi-Fi 30, the battery 48, "100%" 58.3
/// and the widest clock 104, ``StatusBarLayout/statusGap`` between them.
@Suite struct StartSwitchHeaderTests {
    private let zoom = BarZoom.defaultFactor

    private func statusWidth(_ step: StatusBarStep) -> Double {
        let gap = step.tight ? StatusBarLayout.statusGapTight : StatusBarLayout.statusGap
        let batteryGap: Double = step.tight ? StatusBarLayout.batteryGapTight : StatusBarLayout.batteryGap
        let battery: Double = 48 + (step.percent ? batteryGap + 58.3 : 0)
        return 30 + gap + battery + gap + 104
    }

    @Test func theStartSwitchStaysInTheHeaderOfACompactStage() {
        // Owner, 2026-12-18: the switch stays on the header's line on a compact stage too (phones, Thor's lower screen, 4:3), never
        // under the bar and never scrolling. Without the wordmark under the narrow stage: the whole row where it fits, else the tab
        // that is not selected shows its icon alone (TabRow's collapse: 5 + 18 + glyph + 18 + 5). Labels as Figtree SemiBold 25:
        // "PC" 33, "PlayStation" 138; "L1" in Bold 21: 22. The PC pill is not on this bar
        let gap = StatusBarLayout.minGap * zoom
        let full = PsSwitchWidth.row(pc: 33, playStation: 138, shoulder: 22)
        let collapsed: Double = full - 138 - 14 - 2 * (25 - 18)
        let right: Double = (StatusBarLayout.side + statusWidth(.full)) * zoom
        for stage: Double in [1080, 1099, 1191, 1280, 1488, 1803] {
            let wordmark: Double = stage >= StatusBarLayout.narrowStage ? 18 + 175 : 0
            let left: Double = (StatusBarLayout.side + 40 + wordmark) * zoom
            let room: Double = stage - right - left - 2 * gap
            let fits = full <= room || collapsed <= room
            #expect(fits, "\(stage): room \(room), full \(full), collapsed \(collapsed)")
        }
        // The Odin's header holds the whole row
        let odinLeft: Double = (StatusBarLayout.side + 40 + 18 + 175) * zoom
        let odin: Double = 1920 - right - odinLeft - 2 * gap
        #expect(full <= odin, "odin room \(odin), full \(full)")
    }

    @Test func aSwitchBetweenTheClustersGoesInTheMiddleOfTheRoomWhenItCannotBeCentred() {
        // Centred on the stage while that keeps it between the clusters; else in the middle of the room (100 - 10 + (600 - 380) / 2),
        // never scrolling there
        let centred = TabRowLayout.place(stageWidth: 1200, rowWidth: 400, outset: 10, left: 200, right: 1000, between: true)
        #expect(centred == .init(x: 400, width: 400, scrolls: false))
        let middle = TabRowLayout.place(stageWidth: 1200, rowWidth: 400, outset: 10, left: 100, right: 700, between: true)
        #expect(middle == .init(x: 200, width: 400, scrolls: false))
    }
}
