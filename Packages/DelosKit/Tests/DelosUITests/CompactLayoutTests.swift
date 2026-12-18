import CoreGraphics
import Testing
@testable import DelosUI

@Suite struct CompactLayoutTests {
    private func stage(_ width: Double, _ height: Double) -> Stage { Stage(size: CGSize(width: width, height: height)) }

    @Test func theCompactScaleIsOneOffACompactStage() {
        #expect(stage(1920, 1080).compactScale == 1)
        #expect(stage(1000, 3000).compact)
    }

    @Test func theCompactScaleFollowsTheHeightAndStopsAtItsFloor() {
        // 390 x 844 points: 907 x 1963 stage pixels, taller than the design, so 1
        let phone = stage(390, 844)
        #expect(phone.compact && phone.compactScale == 1)
        // A short compact stage: 957 high is 0.886...
        let squat = stage(1200 * 0.43, 957 * 0.43)
        #expect(squat.compact && abs(squat.compactScale - 957 / 1080) < 0.01)
        // A window lower than the smallest stage keeps 720 stage px (Stage.minStageHeight): its scale is 720 / 1080
        let tiny = stage(1000 * 0.43, 400 * 0.43)
        #expect(tiny.height == Stage.minStageHeight)
        #expect(abs(tiny.compactScale - Stage.minStageHeight / Stage.designHeight) < 1e-9)
    }

    @Test func aCenteredColumnsGapShrinksOnlyToItsFloor() {
        #expect(CenterColumnLayout.gap(40, min: FocusSpacing.pillLineGap, stage(1920, 1080)) == 40)
        // On the smallest stage (scale 2/3) 40 px would be 26.7: Change name and Create keep the pills' gap
        let tiny = stage(1000 * 0.43, 400 * 0.43)
        #expect(CenterColumnLayout.gap(40, min: FocusSpacing.pillLineGap, tiny) == FocusSpacing.pillLineGap)
        #expect(abs(CenterColumnLayout.gap(54, min: 0, tiny) - 54 * tiny.compactScale) < 1e-9)
    }

    @Test func theAvatarGridTakesAsManyColumnsAsFit() {
        #expect(AvatarGridLayout.columns(stage(1920, 1080)) == 8)
        // 688 points are 1600 stage pixels (the floor): a narrow tall window is compact and takes four
        let narrow = stage(688, 1200)
        #expect(narrow.width == 1600 && AvatarGridLayout.columns(narrow) == 4)
        // A phone in portrait is compact: four at most, two at least
        let phone = AvatarGridLayout.columns(stage(390, 844))
        #expect((2...4).contains(phone))
    }

    @Test func aFocusedCircleKeepsItsRingClearOfTheLabelAndTheNextRow() {
        // 144 px circle (Android CircleRowFitTest): growth 11.52, the gliding 5 px band 5 px out; the label rests the reach and 16
        // under it and the focused one slides 8 further, to the focus air; the next row keeps the reach and the air
        #expect(abs(CircleRowLayout.reach(144) - (144 * 0.08 + 10)) < 0.001)
        #expect(CircleRowLayout.labelGap(144) == CircleRowLayout.reach(144) + 16)
        #expect(CircleRowLayout.labelGap(144) + CircleRowLayout.labelSlide - CircleRowLayout.reach(144) == FocusSpacing.air)
        #expect(CreateProfileFit.rowGap(144) >= CircleRowLayout.reach(144) + FocusSpacing.air)
    }

    @Test func theHelpDockIsAQuarterOfTheStageWhereThereIsRoom() {
        #expect(HelpDockLayout.height(stageHeight: 1000) == 250)
        #expect(HelpDockLayout.height(stageHeight: 400) == HelpDockLayout.minHeight)
        #expect(HelpDockLayout.height(stageHeight: 2000) == HelpDockLayout.maxHeight)
        // Room for three whole rows above it
        #expect(HelpDockLayout.height(stageHeight: 1100, rowsTop: 260, bottom: 96, rowHeight: 80) == 270)
        // Too short for both: never under the minimum
        #expect(HelpDockLayout.height(stageHeight: 850, rowsTop: 260, bottom: 96, rowHeight: 80) == 212.5)
        // A short stage lets the dock give way
        #expect(HelpDockLayout.height(stageHeight: 722, rowsTop: 260, bottom: 96, rowHeight: 80) == HelpDockLayout.shortMinHeight)
    }

    @Test func settingsKeepsItsMarginsAndBottom() {
        #expect(SettingsLayout.margin(stage(1920, 1080)) == 150)
        #expect(SettingsLayout.margin(stage(390, 844)) == 48)
        // The content area's bottom (FamilyLayoutTest): 56 above the hint glyphs, which BarZoom zooms
        #expect(abs(SettingsLayout.bottom(stage(1920, 1080)) - ((Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor
            + ScreenInsets.gapBottom)) < 0.0001)
    }

    @Test func theNavigationWrapsAtItsEnds() {
        let ids = ["a", "b", "c"]
        #expect(TopNav.wrap(0, of: ids).mapValues { $0 as? String } == [.left: "c"])
        #expect(TopNav.wrap(1, of: ids).isEmpty)
        #expect(TopNav.wrap(2, of: ids).mapValues { $0 as? String } == [.right: "a"])
        #expect(TopNav.wrap(0, of: ["a"]).isEmpty)
    }
}

@Suite struct AboutRowsTests {
    @Test func aboutLeadsWithTheVersionWhatDelosIsBasedOnAndReplayingTheWelcomeThenTheDiagnosticLog() {
        let rows = AboutSetting.rows(.about, diagnosticLogs: false, debug: false)
        #expect(rows.map(\.id) == [AboutSetting.versionID, AboutSetting.basedID, AboutSetting.deviceID, AboutSetting.welcomeID,
                                   AboutSetting.diagLogsID])
        #expect(rows[1].value == .info("Artemis · Moonlight"))
        #expect(rows[4].value == .toggle(false) && rows[4].section == "Diagnostics")
        #expect(AboutSetting.rows(.stream).isEmpty)
        #expect(AboutSetting.firstID == SettingsScreen.firstRow(.about))
    }

    @Test func aboutFollowsAndroidsSectionsWithTheLanguageInDelosAndDebugInfoInDiagnostics() {
        // SettingsLayout.kt: Delos (version, based on, device details, language, welcome), then Diagnostics (logs, debug info)
        let rows = (AboutSetting.rows(.about, debug: false) + AppLanguageSetting.rows(.about, supported: true) + DebugInfoSetting.rows(.about)).groupedBySection()
        #expect(rows.map(\.id) == [AboutSetting.versionID, AboutSetting.basedID, AboutSetting.deviceID, AppLanguageSetting.id, AboutSetting.welcomeID,
                                   AboutSetting.diagLogsID, DebugInfoSetting.id])
        #expect(rows[3].section == rows[0].section && rows[6].section == rows[5].section && rows[5].section != rows[0].section)
        #expect(rows.last?.value == .action(label: nil) && rows.last?.icon == Symbols.debug)
        #expect(DebugInfoSetting.rows(.stream).isEmpty)
    }

    @Test func coversSaysWhereToChooseArtwork() {
        let rows = CoversForm(enabled: false, automatic: true, pcName: nil).rows(.covers)
        #expect(rows.last?.id == CoversForm.choose)
        guard case .info = rows.last?.value else { Issue.record("not an info row"); return }
    }
}
