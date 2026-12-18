import Testing
@testable import DelosUI

/// The side menu widens for its header's texts instead of shrinking them, up to its share of the stage (Android
/// `SideMenuWidthTest`).
@Suite struct SideMenuWidthTests {
    @Test func shortTextsKeepTheUsualWidth() {
        #expect(SideMenuStyle.width(need: 400, stageWidth: 1920) == 680)
    }

    @Test func longTextsWidenTheMenuToFitThem() {
        #expect(SideMenuStyle.width(need: 700, stageWidth: 1920) == 780)
    }

    @Test func theMenuNeverTakesMoreThanItsShareOfTheStage() {
        #expect(abs(SideMenuStyle.width(need: 2000, stageWidth: 1920) - 1920 * 0.6) < 0.01)
    }

    @Test func aNarrowStageStillGetsTheUsualWidth() {
        #expect(SideMenuStyle.width(need: 900, stageWidth: 1000) == 680)
    }
}
