#if os(macOS)
import CoreGraphics
import DelosData
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI

/// What a step of the focus in Settings and its search draws anew (DELOS-apple#93: on an Apple TV every step drew the whole interface,
/// every row and the list of every setting), and that the search makes only the rows around its view.
extension CountedDrawing {
@MainActor @Suite(.serialized) struct SettingsFocusCostTests {
    private func turns(_ shell: ShellHarness, _ count: Int = 12) async {
        var n = 0
        await shell.host.until { n += 1; return n > count }
    }

    /// What the screen of [focus] drew anew while [work] ran and settled.
    private func drawn(_ shell: ShellHarness, of focus: FocusModel, _ work: () -> Void) async -> [String: Int] {
        BodyCount.start(of: focus)
        defer { BodyCount.stop() }
        work()
        await turns(shell)
        return BodyCount.take()
    }

    private func settings() async -> ShellHarness {
        let shell = ShellHarness(root: .settings)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) && shell.navigator.focus.registeredFrames.count > 8 }
        shell.letGatesPass()
        // Past the entrance, whose end hands every row's plate over
        try? await Task.sleep(for: .milliseconds(1200))
        await turns(shell)
        return shell
    }

    private func search() async -> (shell: ShellHarness, focus: FocusModel) {
        let shell = await settings()
        shell.press(.toastAction)
        await shell.host.until { shell.navigator.screenModal?.registeredFrames.keys.contains { result($0) } == true }
        await turns(shell)
        return (shell, shell.navigator.screenModal ?? FocusModel())
    }

    private func result(_ id: AnyHashable?) -> Bool { (id as? String)?.hasPrefix(SettingsSearchView.resultID("")) == true }
    private func built(_ focus: FocusModel) -> Int { focus.registeredFrames.keys.count { result($0) } }

    @Test func aStepDrawsTheTwoRowsItConcernsAndTheHelp() async throws {
        let shell = await settings()
        let from = try #require(shell.focused)
        let counts = await drawn(shell, of: shell.navigator.focus) { shell.press(.down) }
        let to = try #require(shell.focused)
        #expect(from != to)
        #expect(Set(counts.keys.filter { $0.hasPrefix("row ") }) == ["row \(from)", "row \(to)"], "\(counts)")
        #expect(counts["screen"] == nil && counts["header"] == nil, "\(counts)")
        #expect(counts["help"] == 1 && counts["item"] == 2, "\(counts)")
    }

    /// The header stays under the search: the focus of the row that left with the list does not fall to it, and Back is on that row.
    @Test func theFocusWaitsForItsRowWhileTheSearchIsOpen() async throws {
        let shell = await settings()
        shell.press(.down)
        shell.press(.down)
        let row = try #require(shell.focused)
        shell.press(.toastAction)
        await shell.host.until { shell.navigator.screenModal != nil }
        await turns(shell)
        #expect(shell.focused == row)
        shell.press(.back)
        #expect(await shell.waitFor(AnyHashable(row)))
        #expect(shell.focused == row)
    }

    /// Both stay: opening the search and closing it shows the one and hides the other, whatever is in them.
    @Test func openingAndClosingTheSearchMakesNothing() async {
        let (shell, search) = await search()
        let settings = shell.navigator.focus
        for focus in [settings, search] {
            shell.press(.back)
            await shell.host.until { shell.navigator.screenModal == nil }
            // Past the rest after which the search goes back to its start
            try? await Task.sleep(for: SettingsSearchModel.rest + .milliseconds(300))
            await turns(shell)
            for command in [MenuCommand.toastAction, .back, .toastAction] {
                let counts = await drawn(shell, of: focus) { shell.press(command) }
                #expect(counts.keys.allSatisfy { !$0.hasPrefix("row ") }, "\(command): \(counts)")
                #expect(counts["screen"] == nil && counts["header"] == nil, "\(command): \(counts)")
                #expect((counts["item"] ?? 0) <= 5, "\(command): \(counts)")
            }
            #expect(shell.navigator.screenModal === search)
        }
    }

    /// It opens as a new search, also right after the last one: no query, the first results, the focus where it starts.
    @Test func theSearchOpensAnewEachTime() async {
        let (shell, focus) = await search()
        focus.focus(SettingsSearchView.letterID(0))
        for _ in 0..<5 { focus.handle(.accept) }
        await turns(shell)
        #expect(built(focus) == 0)
        shell.press(.back)
        shell.press(.toastAction)
        await turns(shell)
        #expect(shell.navigator.screenModal === focus && focus.focused == AnyHashable(SettingsSearchView.initialFocus))
        #expect(built(focus) > 0)
    }

    /// The tab's own rows show, not those of the tab the search was opened from.
    @Test func aResultOfAnotherTabOpensThatTabsRows() async {
        let (shell, focus) = await search()
        // Far down the results, it is made as the focus gets there
        let theme = AnyHashable(SettingsSearchView.resultID(AppearanceForm.theme))
        focus.focus(theme)
        await shell.host.until { focus.registeredFrames[theme] != nil }
        shell.letGatesPass()
        shell.press(.accept)
        #expect(await shell.waitFor(AnyHashable(AppearanceForm.theme)))
        #expect(shell.focused == AppearanceForm.theme)
        let old = AnyHashable(SettingsScreen.firstRow(.stream))
        await shell.host.until { shell.navigator.focus.registeredFrames[old] == nil }
        #expect(shell.navigator.focus.registeredFrames[old] == nil)
        shell.press(.down)
        #expect(shell.focused != AppearanceForm.theme, "the new rows take the moves")
    }

    /// Down from the search circle still leads to the row the focus went up from, with the circle never drawn again for it.
    @Test func downFromTheSearchCircleReturnsToTheRowFocusedLast() async throws {
        let shell = await settings()
        shell.press(.down)
        shell.press(.down)
        await turns(shell)
        let row = try #require(shell.focused)
        shell.navigator.focus.focus(SettingsScreen.searchID)
        await turns(shell)
        shell.press(.down)
        #expect(shell.focused == row)
    }

    @Test func aStepInTheSearchDrawsTheTwoItemsItConcerns() async {
        let (shell, focus) = await search()
        focus.focus(SettingsSearchView.letterID(0))
        await turns(shell)
        let counts = await drawn(shell, of: focus) { focus.focus(SettingsSearchView.letterID(1)) }
        #expect(counts == ["item": 2], "\(counts)")
    }

    @Test func aLetterDrawsTheResultsNotThePicker() async {
        let (shell, focus) = await search()
        focus.focus(SettingsSearchView.letterID(1))
        await turns(shell)
        let counts = await drawn(shell, of: focus) { focus.handle(.accept) }
        #expect(counts["search"] == nil, "\(counts)")
        #expect((counts["results"] ?? 0) >= 1, "\(counts)")
        // The pressed key's squeeze, the field and the few results in view; not some forty keys and ninety results
        #expect((counts["item"] ?? 0) < 25, "\(counts)")
    }

    /// Steps faster than the screen draws wait for the next result to be made; they do not leave the list for a key of the picker.
    @Test func stepsAheadOfTheScreenStayInTheResults() async {
        let (shell, focus) = await search()
        for _ in 0..<12 where !result(focus.focused) {
            focus.handle(.down)
            await turns(shell, 3)
        }
        for _ in 0..<30 { focus.handle(.down) }
        #expect(result(focus.focused), "\(String(describing: focus.focused))")
        await turns(shell)
        let at = focus.focused
        focus.handle(.down)
        #expect(result(focus.focused) && focus.focused != at)
    }

    /// The controller reaches every result one after the other, though never more than those around the view exist.
    @Test func onlyTheResultsAroundTheViewExistAndAllAreReached() async throws {
        let (shell, focus) = await search()
        let most = Int((shell.host.stage.height / 92).rounded(.up)) + 2 * RowWindow.keep + 1
        #expect(built(focus) <= Int((shell.host.stage.height / 92).rounded(.up)) + RowWindow.ahead)
        // Down through the picker to the first result
        for _ in 0..<12 where !result(focus.focused) {
            focus.handle(.down)
            await turns(shell, 3)
        }
        #expect(result(focus.focused))
        var seen = [focus.focused], widest = 0
        while seen.count < 300 {
            let was = focus.focused
            focus.handle(.down)
            await turns(shell, 2)
            widest = max(widest, built(focus))
            guard focus.focused != was else { break }
            seen.append(focus.focused)
        }
        #expect(seen.count > 60 && Set(seen).count == seen.count && seen.allSatisfy(result), "\(seen.count) reached, \(seen.enumerated().filter { !result($0.element) })")
        #expect(widest <= most, "\(widest) results at once")
        let last = try #require(focus.focused), frame = try #require(focus.registeredFrames[last]), list = try #require(focus.registeredClips[last])
        #expect(frame.maxY <= list.maxY + 1 && frame.minY >= list.minY - 1, "the last result in view: \(frame) in \(list)")
        // And back up, to the same first result
        for _ in seen.dropFirst() {
            focus.handle(.up)
            await turns(shell, 2)
        }
        #expect(focus.focused == seen.first)
    }
}
}

/// Which rows of a windowed list exist, and where the others keep their places.
@Suite struct RowWindowTests {
    /// 100 rows, 100 high.
    private let tops = (0...100).map { Double($0) * 100 }

    @Test func theRowsInViewAndAFewAheadExist() {
        var window = RowWindow()
        window.show(offset: 0, viewport: 450, tops: tops)
        #expect(window.rows(100) == Array(0..<8))
        window.show(offset: 2000, viewport: 450, tops: tops)
        #expect(window.rows(100) == Array(17..<28))
        window.show(offset: 9550, viewport: 450, tops: tops)
        #expect(window.rows(100) == Array(92..<100))
    }

    @Test func aRowThatJustLeftStaysForTheWayBack() {
        var window = RowWindow()
        window.show(offset: 2000, viewport: 400, tops: tops)
        #expect(window.shown == 17..<27)
        window.show(offset: 2300, viewport: 400, tops: tops)
        #expect(window.shown == 17..<30)
        window.show(offset: 2600, viewport: 400, tops: tops)
        #expect(window.shown == 20..<33)
    }

    @Test func theRowsAroundTheFocusExistWhereverTheListIs() {
        var window = RowWindow()
        window.show(offset: 0, viewport: 400, tops: tops)
        window.focus(5, count: 100)
        #expect(window.rows(100) == Array(0..<9))
        window.focus(50, count: 100)
        #expect(window.rows(100) == Array(0..<7) + Array(47..<54))
        window.focus(nil, count: 100)
        #expect(window.rows(100) == Array(0..<7))
    }

    @Test func aShorterListKeepsNoRowPastItsEnd() {
        var window = RowWindow()
        window.show(offset: 2000, viewport: 400, tops: tops)
        window.focus(20, count: 100)
        #expect(window.rows(19) == [17, 18])
        #expect(window.rows(3).isEmpty)
    }

    @Test func rowsThatAreGoneKeepTheirHeights() {
        let heights = RowHeights(), ids = ["a", "b", "c", "d"]
        #expect(heights.tops(ids, gap: 10, estimate: 50) == [0, 60, 120, 180, 240])
        heights.set([(id: "a", height: 40), (id: "b", height: 80)], width: 300, text: 20)
        #expect(heights.tops(ids, gap: 10, estimate: 50) == [0, 50, 140, 190, 240])
        heights.set([(id: "c", height: 60)], width: 300, text: 20)
        #expect(heights.tops(ids, gap: 10, estimate: 50) == [0, 50, 140, 210, 260])
        // Another width: what was measured before says nothing
        heights.set([(id: "c", height: 90)], width: 200, text: 20)
        #expect(heights.tops(ids, gap: 0, estimate: 50) == [0, 90, 180, 270, 360])
    }
}

/// The order the search's elements are made in.
@MainActor @Suite struct SettingsSearchBuildTests {
    @Test func theKeysComeFirstThenTheResultsInViewThenThoseAhead() {
        let build = SettingsSearchBuild(keys: 5)
        (build.inView, build.ahead) = (2, 3)
        #expect(!build.hasKey(0))
        build.advance(found: 90)
        #expect(build.hasKey(0) && build.hasKey(1) && !build.hasKey(2))
        build.advance(found: 90)
        build.advance(found: 90)
        #expect(build.hasKey(4) && !build.hasActions)
        build.advance(found: 90)
        #expect(build.hasActions && build.rows == 0 && !build.ready)
        build.advance(found: 90)
        #expect(build.rows == 1 && !build.ready)
        build.advance(found: 90)
        #expect(build.rows == 2 && build.ready && !build.done)
        for _ in 0..<3 { build.advance(found: 90) }
        #expect(build.done && build.rows == .max)
    }

    @Test func nothingFoundHoldsNothingUp() {
        let build = SettingsSearchBuild(keys: 2)
        (build.inView, build.ahead) = (4, 3)
        for _ in 0..<3 { build.advance(found: 0) }
        #expect(build.ready && build.done)
    }
}

/// The search's model: one index for the same settings, and what the shell around the screen takes from its hints.
@MainActor @Suite struct SettingsSearchModelTests {
    private func placed(_ labels: String...) -> [SettingsSearchIndex.Placed] {
        labels.map { .init(row: SettingRow(id: $0, tab: .stream, section: "Video", icon: "", label: $0, value: .toggle(true), help: ""), place: "Stream") }
    }

    @Test func aQueryFollowsANewIndex() async {
        let model = SettingsSearchModel()
        await model.prepare(.init(source: .rows(placed("Bitrate", "Codec")), sizes: nil), urgent: true)
        model.type("BIT")
        #expect(model.query == "bit" && model.found.map(\.id) == ["Bitrate"])
        await model.prepare(.init(source: .rows(placed("Bitrate", "Codec", "Own bitrate")), sizes: nil), urgent: true)
        #expect(model.found.map(\.id) == ["Bitrate", "Own bitrate"])
        model.delete()
        model.clear()
        #expect(model.found.count == 3 && model.found[0].note == L("settings_screen_dot_join", "Stream", "Video"))
    }

    @Test func aLetterThatChangesNothingTellsNobody() async {
        final class Seen: @unchecked Sendable { var changed = false }
        let model = SettingsSearchModel(), seen = Seen()
        await model.prepare(.init(source: .rows(placed("Bitrate", "Bits")), sizes: nil), urgent: true)
        model.type("b")
        withObservationTracking { _ = model.found } onChange: { seen.changed = true }
        model.type("it")
        #expect(!seen.changed && model.found.count == 2)
        model.type("r")
        #expect(seen.changed && model.found.count == 1)
    }

    @Test func theQueryStaysWithinItsLength() async {
        let model = SettingsSearchModel()
        model.query = String(repeating: "x", count: SettingsSearch.maxLength + 5)
        #expect(model.query.count == SettingsSearch.maxLength)
        model.type("y")
        #expect(model.query == String(repeating: "x", count: SettingsSearch.maxLength))
    }

    /// The hints of the focused row change at nearly every step; the shell's root reads only what is open on the screen.
    @Test func theRowsHintsDoNotReachTheShellAround() {
        final class Seen: @unchecked Sendable { var changed = false }
        let navigator = Navigator(root: .settings), owner = FocusModel(), seen = Seen()
        withObservationTracking { _ = (navigator.chrome.settingsSearch, navigator.chrome.capturesBack, navigator.chrome.sheetOpen) } onChange: { seen.changed = true }
        navigator.setHints(ScreenHints(adjustable: true, rowOptions: true), from: owner)
        #expect(!seen.changed && navigator.screenHints.adjustable)
        navigator.setHints(ScreenHints(settingsSearch: true), from: owner)
        #expect(seen.changed && navigator.chrome.settingsSearch)
    }

    @Test func aLinkLeadsBeforeTheItemsOwnMovesWhileItsTargetIsThere() {
        let model = FocusModel(initial: AnyHashable("circle"))
        model.register("circle", frame: CGRect(x: 0, y: 0, width: 10, height: 10), moves: [.down: AnyHashable("own")]) {}
        model.register("own", frame: CGRect(x: 0, y: 20, width: 10, height: 10)) {}
        model.register("last", frame: CGRect(x: 0, y: 40, width: 10, height: 10)) {}
        model.link("circle", .down, to: "last")
        model.handle(.down)
        #expect(model.focused == AnyHashable("last"))
        model.focus("circle")
        model.link("circle", .down, to: nil)
        model.handle(.down)
        #expect(model.focused == AnyHashable("own"))
    }
}
#endif
