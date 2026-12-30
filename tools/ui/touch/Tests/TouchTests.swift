import XCTest

/// Real fingers on DELOS for iPhone and iPad: the installed debug app with the demo harness (`-DelosDemo`), tapped and dragged by the system, which neither
/// a package test nor the harness's own commands do. Run by `tools/touch.sh`.
@MainActor
final class TouchTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "io.github.meitoncz.delos.debug")
    private let firstCover = "Lucerna pod ledem", secondCover = "Harbour of Paper Kings"
    /// The window of a pose of iPhone Duo (`-DelosDuoPose`) at the simulator's top left, from the script; else the whole screen.
    private var window: CGRect {
        let size = (ProcessInfo.processInfo.environment["DELOS_WINDOW"] ?? "").split(separator: "x").compactMap { Double($0) }
        return size.count == 2 ? CGRect(x: 0, y: 0, width: size[0], height: size[1]) : app.frame
    }

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() { app.terminate() }

    private func launch(_ screen: String, _ arguments: [String] = []) {
        let pose = (ProcessInfo.processInfo.environment["DELOS_ARGUMENTS"] ?? "").split(separator: " ").map(String.init)
        app.launchArguments = [
            "-DelosDemo", "YES", "-DelosMuteMedia", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-gpuFit.deviceBenchmarkSeen", "YES",
            "-tutorialVersion", "99", "-welcomeIntroVersion", "99", "-hint_done_home", "YES", "-DelosDemoInput", "touch", "-DelosScreen", screen,
        ] + arguments + pose
        app.launch()
    }

    private func library(_ arguments: String...) {
        launch("xboxcloud", arguments)
        XCTAssertTrue(button(firstCover).waitForExistence(timeout: 20), "the library is there")
        rest(2)
    }

    private func rest(_ seconds: Double) { RunLoop.current.run(until: .now + seconds) }
    private func button(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
    /// The first card of the row of games played last; the hint bar begins with the same words.
    private var card: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(firstCover), ")).firstMatch }
    private func any(_ start: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    /// The middle of what the window shows of [element].
    private func middle(_ element: XCUIElement) -> CGPoint {
        let seen = element.frame.intersection(window)
        return CGPoint(x: seen.midX, y: seen.midY)
    }
    private func at(_ point: CGPoint) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)) }

    private func drag(_ from: CGPoint, x: Double = 0, y: Double = 0, hold: Double = 0.2) {
        at(from).press(forDuration: 0.02, thenDragTo: at(CGPoint(x: from.x + x, y: from.y + y)), withVelocity: 900, thenHoldForDuration: hold)
    }

    /// How far up [element] has gone since it was at [before]; one that is no longer made has gone far.
    private func risen(_ element: XCUIElement, since before: CGRect) -> Double { element.exists ? before.minY - element.frame.minY : .infinity }

    /// A finger anywhere on the page scrolls it: a cover, a gap between covers, the player, a heading, a card of the row, the tabs.
    func testTheLibraryScrollsFromEverywhere() {
        library()
        let up = -window.height * 0.3
        var starts: [(String, () -> CGPoint)] = [
            ("a cover", { self.middle(self.button(self.firstCover)) }),
            ("a gap", { CGPoint(x: (self.button(self.firstCover).frame.maxX + self.button(self.secondCover).frame.minX) / 2, y: self.middle(self.button(self.firstCover)).y) }),
            ("the tabs", { self.middle(self.button("New")) }),
        ]
        // On a bent iPhone Duo the player and the row stand on the other half, which scrolls by itself; in the tent there is no player
        if any("Klára").exists, any("Klára").frame.maxY < button(firstCover).frame.minY { starts.append(("the player", { self.middle(self.any("Klára")) })) }
        if any("Continue playing").frame.maxY < button(firstCover).frame.minY {
            starts += [("the heading", { self.middle(self.any("Continue playing")) }), ("the row", { self.middle(self.card) })]
        }
        for (name, start) in starts {
            let cover = button(firstCover), before = cover.frame
            drag(start(), y: up)
            rest(1.2)
            XCTAssertGreaterThan(risen(cover, since: before), -up * 0.6, "a finger on \(name) scrolls the page")
            library()
        }
    }

    /// The page goes on after a flick, and stands under a finger that rested.
    func testAFlickRunsOut() {
        library()
        let cover = button(firstCover), before = cover.frame, up = -window.height * 0.2
        drag(middle(cover), y: up, hold: 0)
        rest(2)
        XCTAssertGreaterThan(risen(cover, since: before), -up * 1.3, "the page runs on")
    }

    /// Sideways the row moves its cards, and only them; over the covers the same drag turns the tab.
    func testSidewaysTheRowScrollsAndTheCoversTurnTheTab() throws {
        library()
        let card = card, across = -window.width * 0.4, start = window.width * 0.6
        try XCTSkipIf(any("Continue playing").frame.minY > button(firstCover).frame.minY || any("Continue playing").frame.minX > window.width / 3, "the cards stand under each other")
        let before = card.frame
        drag(CGPoint(x: start, y: middle(card).y), x: across)
        rest(1.2)
        XCTAssertTrue(!card.exists || card.frame.minX < before.minX - 60, "the row scrolls")
        XCTAssertTrue(button("All").isSelected, "the tab stays")
        drag(CGPoint(x: start, y: middle(button(firstCover)).y), x: across)
        rest(1.2)
        XCTAssertTrue(button("New").isSelected, "the covers turn the tab")
    }

    /// Two fingers change the number of covers a row, where there is more than one.
    func testAPinchZoomsTheCovers() throws {
        library()
        let pose = ProcessInfo.processInfo.environment["DELOS_ARGUMENTS"] ?? ""
        try XCTSkipIf(app.frame.height < 500 || pose.hasSuffix(" closed") || pose.hasSuffix(" book"), "one number of covers here")
        let page = app.scrollViews.firstMatch
        // In a low window a cover keeps its size and only the gaps change: from one cover to the next tells both
        func step() -> Double { button(secondCover).frame.midX - button(firstCover).frame.midX }
        page.pinch(withScale: 0.5, velocity: -2)
        rest(1.5)
        let smaller = step()
        page.pinch(withScale: 2, velocity: 2)
        rest(1.5)
        XCTAssertGreaterThan(step(), smaller + 8, "the covers stand further apart")
    }

    /// The filter's chips scroll from a chip and from the room between them, where they do not all fit.
    func testTheFilterScrollsFromItsGapsToo() throws {
        for gap in [false, true] {
            library()
            at(middle(button("Filter"))).tap()
            let last = any("A to Z"), chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leaving soon, '")).firstMatch
            XCTAssertTrue(chip.waitForExistence(timeout: 5))
            rest(1)
            try XCTSkipIf(window.contains(CGPoint(x: last.frame.midX, y: last.frame.maxY + 60)), "all of it fits")
            let before = chip.frame
            drag(gap ? CGPoint(x: before.maxX + 6, y: before.midY) : middle(chip), y: -before.midY * 0.6)
            rest(1)
            XCTAssertGreaterThan(risen(chip, since: before), 20, gap ? "a finger beside a chip" : "a finger on a chip")
        }
    }

    /// The first tap brings a cover the focus, the second its card; a long press opens its menu.
    func testATapOpensACoverAndALongPressItsMenu() {
        library()
        at(middle(button(secondCover))).tap()
        rest(1)
        at(middle(button(secondCover))).tap()
        XCTAssertTrue(any("Play from the cloud").waitForExistence(timeout: 5), "the card is there")
        library()
        at(middle(button(secondCover))).press(forDuration: 1)
        XCTAssertTrue(any("XBOX settings").waitForExistence(timeout: 5), "the menu is there")
    }

    /// The buttons that begin with [start], without what lies outside the window.
    private func buttons(_ start: String) -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).allElementsBoundByIndex.filter { $0.frame.intersects(window) }
    }

    /// The start card has a row for each way to play: a tap acts at once, and a finger on a row scrolls them where they do not all fit.
    func testARowOfTheStartCardTakesOneTapAndScrolls() {
        library("-DelosXboxInstalled", "mixed")
        at(middle(button(secondCover))).tap()
        rest(1)
        at(middle(button(secondCover))).tap()
        XCTAssertTrue(any("Play from the console").waitForExistence(timeout: 5), "the card has its rows")
        rest(1)
        // The rows begin at the way that was used last: up to their end first, then down
        let row = any("Play from the console"), before = row.frame
        drag(middle(row), y: -window.height * 0.25)
        rest(1)
        let low = row.frame
        drag(middle(row), y: window.height * 0.25)
        rest(1)
        XCTAssertTrue(row.exists, "a drag presses nothing")
        if window.height < 500 {
            // Low and narrow (the tent) has no room for all of them; on an iPhone they have to fit
            if window.width < 700 {
                XCTAssertGreaterThan(row.frame.minY - low.minY, 10, "the rows scroll from \(before)")
            } else {
                let rows = buttons("Play from the c") + buttons("Download to the console")
                XCTAssertEqual(rows.count, 4)
                XCTAssertTrue(rows.allSatisfy { window.contains($0.frame) }, "every row is there without a scroll")
            }
        }
        let pressed = buttons("Play from the console").last { window.contains(self.middle($0)) }
        at(middle(pressed ?? row)).tap()
        rest(1.5)
        XCTAssertFalse(any("Play from the console").exists, "one tap starts and closes the card")
    }

    /// On a game's own page the first tap brings a way to play the focus, the second starts; a finger on it scrolls the page.
    func testTheWaysOfAGamesPageTakeTwoTapsAndScroll() {
        library("-DelosXboxInstalled", "mixed", "-DelosXboxLibrary", "other_game")
        at(middle(button(secondCover))).press(forDuration: 1)
        XCTAssertTrue(any("Game info").waitForExistence(timeout: 5))
        rest(1)
        at(middle(any("Game info"))).tap()
        XCTAssertTrue(any("Play from the console").waitForExistence(timeout: 5), "the page has its buttons")
        rest(1.5)
        at(middle(any("Play from the console"))).tap()
        rest(1)
        let cloud = any("Play from the cloud")
        at(middle(cloud)).tap()
        rest(1)
        XCTAssertFalse(any("What is not saved is lost").exists, "the first tap only focuses")
        at(middle(cloud)).tap()
        rest(1.5)
        XCTAssertGreaterThan(buttons("Play from the cloud").count + buttons("Closes").count, 0)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The search is in the filter's title line too.
    func testTheFiltersTitleLineOpensTheSearch() {
        library()
        at(middle(button("Filter"))).tap()
        XCTAssertTrue(any("Leaving soon").waitForExistence(timeout: 5))
        rest(1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Search'")).count, 1, "what lies under the filter is hidden")
        XCTAssertFalse(button("New").exists, "the tabs too")
        at(middle(button("Search"))).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the field is there and takes text")
    }

    /// The chip shares the start screen's focus with the side: a tap opens the profiles' menu on every side, not the menu of a console.
    func testTheProfileChipOpensItsMenuOnEverySide() {
        for side in ["PC", "PlayStation", "XBOX"] {
            launch("startscreen")
            XCTAssertTrue(any(side).waitForExistence(timeout: 20))
            rest(2)
            at(middle(any(side))).tap()
            rest(1.5)
            at(middle(button("Player"))).tap()
            rest(1.5)
            XCTAssertFalse(any("Remove from the start screen").exists, "\(side): a console's menu")
            XCTAssertTrue(any("New profile").exists || any("Settings").exists, "\(side): the profiles' menu")
        }
    }

    /// The sides of the start screen while a finger has moved them a little and its drag ends without being let go: the screen leaves under it, or
    /// something opens over it. Then every press of L1 / R1 shows the side it goes to (owner, 2026-12-30: the tabs stood still, the focus went on).
    private func shows(_ side: String, _ seconds: Double) -> Bool {
        let shown = expectation(for: NSPredicate(format: "exists == YES AND isSelected == YES"), evaluatedWith: button(side))
        return XCTWaiter.wait(for: [shown], timeout: seconds) == .completed
    }

    private func sides(_ commands: String, back: Double) {
        // The preview begins on the XBOX side: first to the PC
        launch("startscreen", ["-DelosXboxPreview", "ready", "-DelosDemoCommands", "w4 nexttab " + commands])
        XCTAssertTrue(shows("PC", 20))
        rest(1)
        let from = CGPoint(x: window.width * 0.7, y: window.height * 0.82)
        at(from).press(forDuration: 0.02, thenDragTo: at(CGPoint(x: from.x - window.width * 0.1, y: from.y)), withVelocity: 300, thenHoldForDuration: back)
        for side in ["PlayStation", "XBOX", "PC"] {
            XCTAssertTrue(shows(side, 20), "\(side) is shown")
        }
    }

    /// A swipe that is let go turns the side, and a short one does not.
    func testASwipeTurnsTheSides() {
        launch("startscreen", ["-DelosXboxPreview", "ready"])
        XCTAssertTrue(shows("XBOX", 20), "the preview begins there")
        rest(2)
        let from = CGPoint(x: window.width * 0.8, y: window.height * 0.82)
        drag(from, x: -window.width * 0.08, hold: 0.4)
        rest(1)
        XCTAssertTrue(button("XBOX").isSelected, "a short drag goes back")
        for side in ["PC", "PlayStation", "XBOX"] {
            drag(from, x: -window.width * 0.4)
            rest(1.2)
            XCTAssertTrue(button(side).isSelected, "\(side) is shown")
        }
    }

    func testTheSidesTurnAfterTheScreenLeftUnderAFinger() { sides("w9 accept w6 back w8 nexttab w5 nexttab w5 nexttab", back: 10) }
    func testTheSidesTurnAfterAMenuOpenedOverAFinger() { sides("w9 options w3 back w10 nexttab w5 nexttab w5 nexttab", back: 8) }

    /// With DELOS Geranos the stream menu's swipe begins in the free middle of the bottom edge alone: under the stick and among the right hand's buttons a swipe is the game's.
    func testTheStreamMenusSwipeBeginsInTheFreeMiddle() throws {
        for (layout, others) in [("clean", [0.1, 0.83]), ("action", [0.1]), ("gamepad", [0.25])] {
            launch("stream", ["-hint_done_stream", "YES", "-hint_done_stream_menu", "YES", "-DelosDemoStreamStats", "off",
                              "-DelosDemoStreamSettings", "checkbox_geranos=true seekbar_geranos_opacity=100 list_geranos_layout=\(layout)"])
            rest(9)
            func swipe(_ x: Double, up: Double = 14) { drag(CGPoint(x: window.width * x, y: window.height - up), y: -window.height * 0.35) }
            for x in others {
                swipe(x)
                XCTAssertFalse(any("Resume").waitForExistence(timeout: 1.5), "\(layout) \(x)")
            }
            // On an iPhone L3 and R3 of the gamepad fill the middle: the place is above them
            if layout == "gamepad", window.height < 500 { swipe(0.5, up: 85) } else { swipe(0.4) }
            XCTAssertTrue(any("Resume").waitForExistence(timeout: 4), "\(layout): the free middle")
            app.terminate()
        }
    }

    /// Settings, Controls: one tap opens a subpage, a tap on Advanced opens its rows, a swipe goes on to the next tab and Controls comes back at its entries.
    func testASubpageOfControlsOpensWithOneTap() {
        launch("settings:controls")
        XCTAssertTrue(any("Gyroscope").waitForExistence(timeout: 20), "the entries are there")
        rest(1)
        at(middle(any("Gyroscope"))).tap()
        XCTAssertTrue(any("External gamepad gyroscope").waitForExistence(timeout: 3), "one tap opens the page")
        rest(1)
        // Its value alone: the switch takes a tap at once
        let more = any("Advanced").frame.intersection(window)
        at(CGPoint(x: more.maxX - 40, y: more.midY)).tap()
        XCTAssertTrue(any("Gyroscope on other").waitForExistence(timeout: 3), "the advanced rows open")
        rest(1)
        drag(CGPoint(x: window.width * 0.35, y: window.height * 0.7), x: -window.width * 0.25)
        XCTAssertTrue(any("Theme").waitForExistence(timeout: 3), "the next tab")
        rest(1)
        drag(CGPoint(x: window.width * 0.15, y: window.height * 0.7), x: window.width * 0.25)
        XCTAssertTrue(any("Mouse and trackpad").waitForExistence(timeout: 3), "Controls opens at its entries again")
    }
}
