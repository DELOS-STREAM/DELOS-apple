import XCTest

/// The Siri Remote's way through DELOS on Apple TV: the installed debug app with the demo harness (`-DelosDemo`), driven by the
/// simulator's remote through the system focus engine, which no package test reaches. Run by `tools/tv-focus.sh`.
@MainActor
final class TvFocusTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "io.github.meitoncz.delos.debug")
    private let navigation = ["Settings", "Profile", "Devices"]

    override func setUp() {
        continueAfterFailure = false
    }

    /// Home (the system's) ends the app cleanly, so the next start offers no report.
    override func tearDown() {
        XCUIRemote.shared.press(.home)
        _ = app.wait(for: .runningBackground, timeout: 5)
        app.terminate()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = [
            "-DelosDemo", "YES", "-DelosMuteMedia", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-gpuFit.deviceBenchmarkSeen", "YES", "-tutorialVersion", "99", "-welcomeIntroVersion", "99", "-hint_done_home", "YES",
        ] + arguments
        app.launch()
    }

    private var focused: String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.label
    }

    /// Waits until the focused element's label starts with [label].
    private func expectFocus(_ label: String, _ step: String, timeout: TimeInterval = 10, line: UInt = #line) {
        let end = Date.now + timeout
        var last = ""
        repeat {
            if app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND label BEGINSWITH %@", label)).firstMatch.exists { return }
            last = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists ? focused : "nothing"
            RunLoop.current.run(until: .now + 0.2)
        } while Date.now < end
        XCTFail("\(step): the focus is on \(last), not on \(label)", line: line)
    }

    /// Waits until a dialog's secret field has the focus: the system's field, or the one of the DELOS keyboard, whose label is its dots.
    private func expectKeyField(_ step: String, line: UInt = #line) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND (elementType == %d OR label BEGINSWITH '•')",
                                                                             XCUIElement.ElementType.secureTextField.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "\(step): the focus is on \(focusedNow), not on the field", line: line)
    }

    private func press(_ button: XCUIRemote.Button) {
        XCUIRemote.shared.press(button)
        // The focus settles before the next press
        RunLoop.current.run(until: .now + 0.7)
    }

    /// Down from each button of the top navigation returns to the game the focus went up from (DELOS-apple#105).
    func testDownFromTheNavigationReachesTheGames() {
        launch("-DelosScreen", "home")
        expectFocus("Celeste", "Home opened")
        press(.right)
        expectFocus("Hades", "Right in the row")
        for (steps, button) in navigation.enumerated() {
            press(.up)
            for _ in 0..<steps { press(.right) }
            expectFocus(button, "Up to the navigation")
            press(.down)
            expectFocus("Hades", "Down from \(button)")
        }
    }

    /// Quick presses past the last game (#97): the focus waits for the row, so the focused cover is always whole on the screen.
    func testQuickPressesRoundTheRowKeepTheFocusedCoverOnScreen() {
        launch("-DelosScreen", "home", "-DelosDemoApps", "5")
        expectFocus("Celeste", "Home opened")
        let width = app.windows.firstMatch.frame.width
        for step in 0..<24 {
            XCUIRemote.shared.press(.right)
            let cover = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard cover.exists else { continue }
            let frame = cover.frame
            XCTAssertTrue(frame.minX >= 0 && frame.maxX <= width, "Press \(step): \(cover.label) at \(frame.minX)…\(frame.maxX) of \(width)")
        }
        // Round to the first game and back over the start; a step back on the way round
        RunLoop.current.run(until: .now + 1.5)
        for _ in 0..<5 where !focusedNow.hasPrefix("Celeste") { press(.right) }
        expectFocus("Celeste", "Round to the first game")
        press(.left)
        XCTAssertFalse(focusedNow.hasPrefix("Celeste"), "Left on the first game did not go round")
        press(.right)
        expectFocus("Celeste", "Right on the last game")
    }

    /// One game ends left of the last navigation button: Down still reaches it.
    func testDownReachesASingleGame() {
        launch("-DelosScreen", "home", "-DelosDemoApps", "1")
        expectFocus("Desktop", "Home opened")
        press(.up)
        press(.right)
        press(.right)
        expectFocus("Devices", "Up to the navigation")
        press(.down)
        expectFocus("Desktop", "Down from Devices")
    }

    /// Home shows before the PC's list has come: the navigation has the focus until the first game takes it.
    func testTheFirstGameTakesTheFocusWhenTheLibraryComesLate() {
        launch("-DelosScreen", "home", "-DelosDemoLibraryDelay", "6")
        expectFocus("Settings", "No library yet", timeout: 5)
        expectFocus("Celeste", "The library came")
        press(.up)
        press(.down)
        expectFocus("Celeste", "Down from the navigation")
    }

    /// The report card of an app that ended uncleanly holds the focus; Dismiss gives it to the game.
    func testDismissingTheReportCardFocusesTheGame() {
        launch("-DelosScreen", "home")
        expectFocus("Celeste", "Home opened")
        app.terminate()
        launch("-DelosScreen", "home")
        expectFocus("Report this problem", "The report card")
        press(.right)
        expectFocus("Dismiss", "Right on the report card")
        press(.select)
        expectFocus("Celeste", "Dismissed")
    }

    /// The other scroll views the focus enters from beside them: the artwork grid, a dialog's field, the avatars.
    func testDirectionsEnterOtherScrollViews() {
        launch("-DelosScreen", "artwork")
        expectFocus("Material", "Artwork opened")
        press(.up)
        expectFocus("Cover", "Up to the tabs")
        press(.down)
        XCTAssertFalse(focused.hasPrefix("Cover"), "Down from the tabs did not reach the grid")
        launch("-DelosScreen", "sgdbkey")
        expectKeyField("The key dialog opened")
        press(.down)
        expectFocus("Save", "Down to Save")
        press(.up)
        expectKeyField("Up to the field")
    }

    private var focusedNow: String {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return element.exists ? element.label : "nothing"
    }

    /// Select on a tab of Settings gives the focus to that tab's first row, wherever the tab stands in the scrolling row, and Up from
    /// there leads back to that tab.
    func testSelectingATabFocusesItsFirstRow() {
        launch("-DelosScreen", "settings:stream", "-DelosLook", "light")
        expectFocus("Aspect ratio", "Settings opened")
        let tabs = ["Stream", "Display", "Audio", "Controls", "Appearance", "Covers", "Devices", "About"]
        var at = 0
        var log = ""
        for tab in ["Display", "Appearance", "Audio", "Covers", "Controls", "Stream", "About", "Appearance", "Devices", "Audio", "About", "Stream", "Appearance", "Display"] {
            press(.up)
            let up = focusedNow
            let target = tabs.firstIndex(of: tab)!
            for _ in 0..<abs(target - at) { press(target > at ? .right : .left) }
            let on = focusedNow
            XCUIRemote.shared.press(.select)
            RunLoop.current.run(until: .now + 1.6)
            let landed = focusedNow
            log += "\(tab): up=\(up) on=\(on) => \(landed)\n"
            
            if tabs.contains(landed) || on != tab || up != tabs[at] { log += "  WRONG\n" }
            at = target
        }
        
        XCTAssertFalse(log.contains("WRONG"), log)
    }

    /// The tabs stand still while the focus walks over those in sight, and choosing one does not move the row either.
    func testTheTabRowStandsStill() {
        launch("-DelosScreen", "settings:stream", "-DelosLook", "light", "-DelosBackground", "still")
        expectFocus("Aspect ratio", "Settings opened")
        func x(_ tab: String) -> Double { app.buttons[tab].firstMatch.frame.midX }
        func press(_ button: XCUIRemote.Button) { XCUIRemote.shared.press(button); RunLoop.current.run(until: .now + 1) }
        let display = x("Display"), controls = x("Controls")
        press(.up)
        press(.right)
        XCTAssertEqual(x("Controls"), controls, accuracy: 1, "Controls moved as Display took the focus")
        press(.right)
        XCTAssertEqual(x("Controls"), controls, accuracy: 1, "Controls moved as Audio took the focus")
        XCTAssertEqual(x("Display"), display, accuracy: 1, "Display moved as it lost the focus")
        XCUIRemote.shared.press(.select)
        expectFocus("Surround sound", "Audio chosen")
        RunLoop.current.run(until: .now + 1)
        XCTAssertEqual(x("Controls"), controls, accuracy: 1, "the row moved as Audio was chosen")
    }

    /// A direction held runs through the row, and the game it stops on is the one shown. The pace is the focus engine's own.
    func testAHeldDirectionRunsThroughTheGames() {
        launch("-DelosScreen", "home")
        expectFocus("Celeste", "Home opened")
        // Some six games, not round the row's end
        XCUIRemote.shared.press(.right, forDuration: 1.3)
        RunLoop.current.run(until: .now + 1.5)
        XCTAssertFalse(["Celeste", "Hades"].contains { focusedNow.hasPrefix($0) }, "The focus stopped on \(focusedNow)")
        let game = String(focusedNow.prefix { $0 != "," })
        // Its cover and its title, a text or a logo
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", game)).count
        XCTAssertGreaterThan(named, 1, "\(game) has the focus and is not shown")
    }

    /// The XBOX side's cloud games: from the box over the tools and the tabs into the covers, row by row, and back.
    func testTheCloudGamesAreReachedRowByRow() {
        launch("-DelosScreen", "xboxcloud")
        expectFocus("Lucerna pod ledem", "The cloud's page opened")
        press(.right)
        expectFocus("Harbour of Paper Kings", "Right in the box")
        press(.up)
        XCTAssertTrue(navigation.contains(focusedNow), "Up from the box reached \(focusedNow)")
        press(.down)
        expectFocus("Harbour of Paper Kings", "Down from the navigation")
        press(.down)
        let tabs = ["All", "New", "Leaving soon", "Popular"]
        XCTAssertTrue(tabs.contains(focusedNow), "Down from the box reached \(focusedNow)")
        for _ in 0..<4 where tabs.contains(focusedNow) { press(.right) }
        expectFocus("Only what I can play", "Right from the tabs")
        press(.down)
        let cover = focusedNow
        XCTAssertTrue(["Blue Meridian", "Papírový drak"].contains { cover.hasPrefix($0) }, "Down to the covers reached \(cover)")
        // Every row in turn; the page follows with the row whole on the screen
        let height = app.windows.firstMatch.frame.height
        var rows: [String] = []
        for _ in 0..<7 {
            press(.down)
            rows.append(focusedNow)
            let frame = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.frame
            XCTAssertTrue(frame.minY >= 0 && frame.maxY <= height, "\(focusedNow) at \(frame.minY)…\(frame.maxY) of \(height)")
        }
        XCTAssertEqual(Set(rows).count, rows.count, "Down stayed or came back: \(rows)")
        for _ in 0..<7 { press(.up) }
        expectFocus(cover, "Up again")
        press(.up)
        XCTAssertTrue(focusedNow.hasPrefix("Only what") || tabs.contains(focusedNow), "Up from the covers reached \(focusedNow)")
        // Menu goes back to the covers, up to the box, then out
        press(.menu)
        expectFocus("Lucerna pod ledem", "Menu from the tools")
    }

    /// A long press opens the menu with the game's page in it: the Siri Remote has no X.
    func testALongPressLeadsToTheCloudGamesPage() {
        launch("-DelosScreen", "xboxcloud")
        expectFocus("Lucerna pod ledem", "The cloud's page opened")
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        RunLoop.current.run(until: .now + 1)
        press(.down)
        expectFocus("Game info", "Down in the menu")
        press(.select)
        expectFocus("Play from the cloud", "The game's page")
        let ways = ["Play from", "Download to"]
        for _ in 0..<5 where ways.contains(where: { focusedNow.hasPrefix($0) }) { press(.down) }
        XCTAssertFalse(ways.contains { focusedNow.hasPrefix($0) }, "Down on the page stayed on \(focusedNow)")
        press(.menu)
        expectFocus("Lucerna pod ledem", "Back from the page")
        press(.select)
        expectFocus("Play from the cloud", "The start card")
        press(.menu)
        expectFocus("Lucerna pod ledem", "Menu closes the card")
    }

    /// From the cloud or on a console: the remote goes through the start card's rows and the buttons of a game's page.
    func testTheWaysToPlayAreReachedOneByOne() {
        launch("-DelosScreen", "xboxcloud", "-DelosXboxPreview", "ready", "-DelosXboxInstalled", "mixed")
        expectFocus("Lucerna pod ledem", "The cloud's page opened")
        press(.select)
        expectFocus("Play from the cloud", "The start card")
        press(.down)
        expectFocus("Play from the console", "Down to the first console")
        press(.down)
        expectFocus("Download to the console", "Down to the second")
        press(.up)
        press(.up)
        expectFocus("Play from the cloud", "Up again")
        press(.menu)
        expectFocus("Lucerna pod ledem", "Menu closes the card")
        XCUIRemote.shared.press(.select, forDuration: 1.2)
        RunLoop.current.run(until: .now + 1)
        press(.down)
        press(.select)
        expectFocus("Play from the cloud", "The game's page")
        press(.down)
        expectFocus("Play from the console", "Down to the first console's button")
        press(.down)
        expectFocus("Download to the console", "Down to the second's")
    }

    /// The filter's title line has the search.
    func testTheFilterLeadsToTheSearch() {
        launch("-DelosScreen", "xboxcloud")
        expectFocus("Lucerna pod ledem", "The cloud's page opened")
        press(.down)
        for _ in 0..<8 where !focusedNow.hasPrefix("Filter") { press(.right) }
        expectFocus("Filter", "Right to the filter")
        press(.select)
        expectFocus("I can play", "The filter")
        press(.up)
        expectFocus("Search", "Up to the title line")
        press(.down)
        XCTAssertTrue(["I can play", "Whole catalogue"].contains { focusedNow.hasPrefix($0) }, "Down again reached \(focusedNow)")
    }

    /// Another shelf: the focus stays on its tab, and Down leads into its covers.
    func testAShelfOfTheCloudGamesOpens() {
        launch("-DelosScreen", "xboxcloud")
        expectFocus("Lucerna pod ledem", "The cloud's page opened")
        press(.down)
        for _ in 0..<4 where !focusedNow.hasPrefix("New") { press(.left) }
        expectFocus("New", "Left to the tab")
        press(.select)
        RunLoop.current.run(until: .now + 1)
        expectFocus("New", "Chosen")
        press(.down)
        expectFocus("Nightglass", "Down into the shelf")
    }

    /// The profile's chip stands in the corner, beside everything else: the remote reaches it on every tab of the start screen, stays on it, and Up leads
    /// back by the settings to the tabs.
    func testTheProfileChipIsNoDeadEndOnAnyTab() {
        for (step, tab) in ["PC", "PlayStation", "XBOX"].enumerated() {
            launch("-DelosScreen", "startscreen")
            RunLoop.current.run(until: .now + 5)
            for _ in 0..<4 { press(.up) }
            expectFocus("PC", "Up to the tabs")
            for _ in 0..<step { press(.right) }
            expectFocus(tab, "Right in the tabs")
            press(.select)
            RunLoop.current.run(until: .now + 1.5)
            for _ in 0..<4 { press(.down) }
            expectFocus("Player", "\(tab): down to the chip")
            press(.up)
            expectFocus("\(tab) settings", "\(tab): up from the chip")
            for _ in 0..<3 { press(.up) }
            expectFocus(tab, "\(tab): up to the tabs")
            tearDown()
        }
    }
}
