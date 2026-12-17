import Testing
@testable import DelosUI

/// Plurals that show two numbers ("10 of 41 covers"): the total, passed first, picks the form, and the shown count and
/// any text keep their places.
@Suite struct CountOfPluralsTests {
    @Test func totalPicksTheFormAndBothNumbersShow() {
        #expect(LPlural("artwork_count_of_cover", 41, 10) == "10 of 41 covers")
        #expect(LPlural("artwork_count_of_cover", 1, 1) == "1 of 1 cover")
        #expect(LPlural("filters_result_active", 1, 0) == "0 of 1 app")
        #expect(LPlural("shell_home_apps_filtered", 12, 3, "Gaming PC") == "3 of 12 apps on Gaming PC")
    }
}
