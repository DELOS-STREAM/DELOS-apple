#if DELOS_XBOX_CLOUD
import DelosInput
@testable import DelosXbox
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

private func game(_ id: String, _ name: String? = nil, playable: Bool = true, genres: [String] = [], players: Set<CloudPlayers>? = nil, touch: Bool = false) -> CloudGame {
    CloudGame(id: id, target: XboxTarget(.cloud, id), name: name ?? "Game \(id)", playable: playable, categories: genres, touch: touch, players: players)
}

/// A stage of that many stage px.
@MainActor private func stage(_ width: Double, _ height: Double, _ shape: StageShape) -> Stage {
    let size = CGSize(width: width, height: height)
    if shape == .compact { return Stage(duo: nil, size: size, unit: 1, safe: EdgeInsets()) }
    return Stage(size: size, sizing: StageSizing(size: 1 / min(width / Stage.designWidth, height / Stage.designHeight)))
}

private extension CloudLibrary {
    func with(_ change: (inout CloudLibrary) -> Void) -> CloudLibrary {
        var next = self
        change(&next)
        return next
    }
}

/// What the filter, the shelves and the search leave of an invented library, and in what order (`XboxCloudCatalogTest.kt`).
@MainActor struct XboxCloudCatalogTests {
    private let library = CloudLibrary(
        games: [
            game("z", "Zahrada", genres: ["Akce"], players: [.solo]),
            game("t", "The Anchor", genres: ["Strategie", "Akce"], players: [.online], touch: true),
            game("c", "Čekárna", genres: ["Rolové"]),
            game("d", "Dům", playable: false, genres: ["Rolové"]),
            game("b", "Bouře", playable: false, genres: ["Akce"]),
        ],
        recent: [CloudPlayed(id: "z", at: 2), CloudPlayed(id: "d", at: 1), CloudPlayed(id: "gone", at: 1)], new: ["b", "c"], popular: ["c", "d", "z"])
    private var catalog: CloudCatalog { CloudCatalog(library, Locale(identifier: "cs")) }

    private func ids(_ filter: CloudFilter) -> String { catalog.list(filter).map(\.id).joined() }

    @Test func onlyPlayableGamesShowAtFirst() {
        #expect(ids(CloudFilter()) == "ztc", "the one played last leads, the others by name without their article")
        #expect(ids(CloudFilter(everything: true)) == "zdtbc")
    }

    @Test func theOrdersKeepTheNamesUnderThem() {
        #expect(ids(CloudFilter(everything: true, sort: .name)) == "tbcdz")
        #expect(ids(CloudFilter(everything: true, sort: .popular)) == "cdztb")
    }

    @Test func answersOfOneQuestionAddUpAndQuestionsNarrow() {
        #expect(ids(CloudFilter(genres: ["Akce", "Rolové"], sort: .name)) == "tcz")
        #expect(ids(CloudFilter(genres: ["Akce"], players: [.online])) == "t")
        #expect(ids(CloudFilter(players: [.solo, .online])) == "zt", "a game whose players are not known is not claimed")
        #expect(ids(CloudFilter(touch: true)) == "t")
        #expect(ids(CloudFilter(shelf: .new)) == "c")
    }

    @Test func aCountIsTheListsLength() {
        for everything in [false, true] {
            for shelf in CloudShelf.allCases {
                let filter = CloudFilter(everything: everything, shelf: shelf)
                #expect(catalog.count(filter) == catalog.list(filter).count, "\(filter)")
            }
        }
    }

    @Test func theAnswersCountsAreThoseOfEachAlone() {
        let answers = [CloudFilter(), CloudFilter(genres: ["Akce"]), CloudFilter(players: [.online]), CloudFilter(touch: true),
                       CloudFilter(shelf: .popular, genres: ["Rolové"]), CloudFilter(shelf: .recent, players: [.solo])]
        for filter in answers + answers.map({ $0.with { $0.everything = true } }) {
            let counts = catalog.counts(filter)
            #expect(counts.mine == catalog.count(filter.with { $0.everything = false }), "\(filter)")
            #expect(counts.everything == catalog.count(filter.with { $0.everything = true }), "\(filter)")
            for shelf in CloudShelf.allCases { #expect(counts.shelves[shelf] == catalog.count(filter.with { $0.shelf = shelf }), "\(filter), \(shelf)") }
            for players in CloudPlayers.allCases { #expect(counts.players[players] == catalog.count(filter.with { $0.players = [players] }), "\(filter), \(players)") }
            #expect(counts.touch == catalog.count(filter.with { $0.touch = true }), "\(filter)")
            for genre in catalog.genres(filter) { #expect(genre.count == catalog.count(filter.with { $0.genres = [genre.name] }), "\(filter), \(genre.name)") }
        }
    }

    @Test func anEmptyShelfIsNotOffered() {
        let shelves = catalog.shelves(everything: false)
        #expect(!shelves.contains(.leaving))
        #expect(shelves.contains(.new) && shelves.contains(.recent))
        #expect(CloudCatalog(CloudLibrary(), Locale(identifier: "en")).shelves(everything: true) == [.all])
        // One whose games the account may not play is there only with the whole catalogue
        let leaving = CloudCatalog(library.with { $0.leaving = ["d"] }, Locale(identifier: "cs"))
        #expect(!leaving.shelves(everything: false).contains(.leaving) && leaving.shelves(everything: true).contains(.leaving))
    }

    @Test func genresCountWithTheRestOfTheFilterAndAChosenOneStays() {
        #expect(catalog.genres(CloudFilter()).map { "\($0.name) \($0.count)" } == ["Akce 2", "Rolové 1", "Strategie 1"])
        #expect(catalog.genres(CloudFilter(genres: ["Rolové"], touch: true)).map { "\($0.name) \($0.count)" } == ["Akce 1", "Strategie 1", "Rolové 0"])
    }

    @Test func theBoxHoldsOnlyWhatCanBePlayed() { #expect(catalog.recentGames.map(\.id) == ["z"]) }

    @Test func theSearchReadsWithoutAccentsAndPutsPlayableGamesFirst() {
        #expect(catalog.search("cek").map(\.id) == ["c"])
        #expect(catalog.search("r").map(\.id).filter { $0 != "c" } == ["t", "z", "b"], "playable first, then the others")
        #expect(catalog.search(" DUM ").map(\.id) == ["d"])
        #expect(catalog.search("  ").isEmpty)
    }

    @Test func aCheckTellsWhatCameAndWhatGoes() {
        let now = library.with { library in
            library.games = library.games.map { game in
                var game = game
                if game.id == "d" { game.playable = true } else if game.id == "z" { game.playable = false }
                return game
            }
        }
        #expect(CloudChanges.between(library, now) == CloudChanges(came: ["d"], going: ["z"]))
        #expect(!CloudChanges.between(library, library.with { $0.checking = true }).any)
        #expect(!CloudChanges.sameLists(library, now))
        #expect(CloudChanges.sameLists(library, library.with { $0.checking = true }))
    }

    @Test func aCoverCarriesItsMostPressingMark() {
        let shelves = CloudCatalog(library.with { $0.leaving = ["c"] }, Locale(identifier: "en")), changes = CloudChanges(going: ["b"])
        #expect(CloudMark.of("b", shelves, changes) == .going, "about to go comes before everything")
        #expect(CloudMark.of("c", shelves, changes) == .leaving, "leaving soon comes before new")
        #expect(CloudMark.of("b", shelves, CloudChanges()) == .new)
        #expect(CloudMark.of("z", shelves, changes) == nil)
    }

    @Test func theRenewalIsSaidOnlyWhenItIsKnown() {
        func of(_ resets: CloudReset?, unlimited: Bool = false, narrow: Bool = false) -> String? {
            cloudRenewal(CloudTime(leftMinutes: 60, totalMinutes: 900, unlimited: unlimited, resets: resets), narrow: narrow)
        }
        #expect(of(nil) == nil)
        #expect(of(.monthly) == "xbox_cloud_hours_renew")
        #expect(of(.monthly, narrow: true) == "xbox_cloud_hours_renew_short")
        #expect(of(.weekly) == "xbox_cloud_hours_renew_week")
        #expect(of(.daily) == "xbox_cloud_hours_renew_day")
        #expect(of(.daily, unlimited: true) == "xbox_cloud_hours_month", "unlimited hours have nothing to renew")
    }

    /// The String Catalog picks a plural by itself; these texts are not in it.
    @Test(arguments: [("en", [1: "one", 2: "other", 0: "other"]), ("fr", [0: "one", 1: "one", 2: "other"]), ("cs", [1: "one", 3: "few", 5: "other", 22: "other"]),
                      ("uk", [1: "one", 11: "many", 21: "one", 3: "few", 13: "many", 24: "few", 5: "many"]), ("ja", [1: "other"])] as [(String, [Int: String])])
    func aCountTakesItsLanguagesForm(_ language: String, _ forms: [Int: String]) {
        for (count, form) in forms { #expect(XboxPlural.form(count, language) == form, "\(language) \(count)") }
    }

    @Test func everyPluralHasEveryFormOfItsLanguage() {
        for name in ["xbox_cloud_games", "xbox_cloud_playable", "xbox_cloud_of", "xbox_cloud_came", "xbox_cloud_going", "xbox_cloud_empty_outside"] {
            for count in [0, 1, 2, 5, 11, 21, 160] { #expect(XP(name, count, "\(count)") != name, "\(name) \(count)") }
        }
    }
}

/// The page on every shape of the prototype: the covers fit, a part of them shows under the box, and the page rests at whole places (`XboxCloudLayoutTest.kt`).
@MainActor struct XboxCloudLayoutTests {
    private static let shapes: [(name: String, stage: Stage)] = [
        ("16:9", stage(1920, 1080, .standard)), ("square", stage(1080, 941, .compact)), ("4:3", stage(1454, 1091, .compact)), ("short", stage(1080, 720, .compact)),
        ("phone", stage(1841, 829, .compact)), ("tablet", stage(2011, 1257, .tall)),
    ]

    @Test func everyShapeStartsWithItsOwnCoversARow() {
        #expect(Self.shapes.map { Int($0.stage.width.rounded()) } == [1920, 1080, 1454, 1080, 1841, 2011])
        let columns = Self.shapes.map { "\($0.name) \(XboxCloudLayout($0.stage, hasRecent: true).columns)" }
        #expect(columns == ["16:9 6", "square 4", "4:3 5", "short 4", "phone 6", "tablet 6"])
    }

    @Test func theChosenNumberKeepsWithinWhatTheStageCanShow() {
        for (name, stage) in Self.shapes {
            for wish in 1...9 {
                let layout = XboxCloudLayout(stage, hasRecent: true, columns: wish)
                #expect(layout.choices.contains(layout.columns) && XboxCloudLayout.columnRange.contains(layout.columns), "\(name): \(wish) gives \(layout.columns)")
                #expect(abs(Double(layout.columns) * layout.coverWidth + Double(layout.columns - 1) * layout.gapX - layout.width) < 0.01, "\(name) fills its width")
                #expect(layout.gapX >= 2 * XboxCloudLayout.reach(layout.coverWidth), "\(name): two focused neighbours do not touch")
                #expect(layout.pinnedY + layout.coverHeight <= layout.bottom, "\(name): a whole cover fits under the tabs")
            }
        }
    }

    @Test func aPartOfTheFirstCoversShowsUnderTheBox() {
        for (name, stage) in Self.shapes {
            let layout = XboxCloudLayout(stage, hasRecent: true)
            #expect(layout.bottom - layout.gridY >= 59 || name == "short", "\(name) shows \(layout.bottom - layout.gridY)")
            #expect(layout.tabsY + XboxCloudLayout.tabsHeight <= layout.bottom, "\(name): the tabs end above the hints")
        }
    }

    @Test func theMessageOfAnEmptyListHasRoomOnEveryShape() {
        for (name, stage) in Self.shapes where name != "short" {
            let layout = XboxCloudLayout.of(stage, recent: true, empty: true, columns: nil, searching: false, keyboard: 0, bare: false)
            #expect(layout.bottom - layout.gridY >= 240, "\(name) has \(layout.bottom - layout.gridY)")
            #expect(XboxCloudLayout.of(stage, recent: true, empty: false, columns: nil, searching: false, keyboard: 0, bare: false).hasRecent, "\(name)")
        }
    }

    @Test func withoutGamesPlayedLastTheTabsFollowTheStrip() {
        let layout = XboxCloudLayout(Self.shapes[0].stage, hasRecent: false)
        #expect(abs(layout.top + layout.stripHeight + layout.gap - 2 - layout.tabsY) < 0.01, "the pill stands 2 inside its row")
    }

    @Test func thePageRestsWithTheFocusedRowClearOfTheFades() {
        for (name, stage) in Self.shapes {
            for columns in 3...6 {
                let layout = XboxCloudLayout(stage, hasRecent: true, columns: columns), count = 97, rows = layout.rows(count)
                var y = 0.0
                for row in Array(0..<rows) + (0..<rows).reversed() {
                    y = layout.rest(row, y, count)
                    let at = layout.gridY + Double(row) * layout.pitch - y
                    #expect(y == 0 || y >= layout.fold, "\(name) \(columns), row \(row) folded: \(y)")
                    #expect(at >= layout.pinnedY - 1, "\(name) \(columns), row \(row) starts at \(at)")
                    #expect(at + layout.coverHeight <= layout.bottom + 1, "\(name) \(columns), row \(row) ends at \(at + layout.coverHeight)")
                    #expect(layout.shown(y, stage.height, count).contains(row), "\(name) \(columns), row \(row) is not made")
                }
            }
        }
    }

    /// The rules' floors, with the focus's reach (docs/DESIGN_SYSTEM.md of the design system: L1, L2, L3, L4, L11), on every shape and interface size.
    @Test func everyGapKeepsTheFocusClear() {
        let air = FocusSpacing.air
        for (name, stage) in Self.shapes {
            let area = stage.contentArea(.statusBar, .hintBar)
            for recent in [true, false] {
                for columns in [nil, 3, 6] as [Int?] {
                    let layout = XboxCloudLayout(stage, hasRecent: recent, columns: columns), ring = XboxCloudLayout.reach(layout.coverHeight), what = "\(name) \(recent) \(columns ?? 0)"
                    #expect(layout.top == area.top && layout.bottom == stage.height - area.bottom, "\(what): its own insets")
                    #expect(layout.pinnedY - ring - (layout.top + XboxCloudLayout.tabsHeight) >= air - 1, "\(what): the standing tabs")
                    #expect(layout.gridY - ring - (layout.tabsY + XboxCloudLayout.tabsHeight) >= air - 1, "\(what): the tabs")
                    #expect(layout.gap >= air)
                    // A row in the middle of the page is whole: its ring lies in neither fade
                    let y = layout.rest(7, 0, 97), at = layout.gridY + 7 * layout.pitch - y, shown = layout.fades(stage.height)
                    #expect(at - ring >= shown.start.solid - 1 && at + layout.coverHeight + ring <= stage.height - shown.end.solid + 1, "\(what): the focused row fades")
                    #expect(min(layout.gapX, layout.gapY) >= FocusSpacing.gap(reach: XboxCloudLayout.reach(layout.coverWidth)) - 1, "\(what): between covers \(layout.gapX) \(layout.gapY)")
                    #expect(layout.gapY >= FocusSpacing.gap(reach: ring) - 1, "\(what): between rows")
                    let last = layout.gridY + Double(layout.rows(97) - 1) * layout.pitch - layout.end(97) + layout.coverHeight + ring
                    #expect(last <= layout.bottom + 1, "\(what): the last row ends at \(last)")
                    let fades = layout.fades(stage.height)
                    #expect(abs(fades.end.clear - area.bottom) < 0.01, "\(what): gone at the footer's limit")
                    guard recent, layout.boxHeight > 0 else { continue }
                    let card = XboxCloudLayout.cardReach(layout.cardHeight)
                    #expect(layout.cardY - card - layout.boxTitleHeight >= air - 1, "\(what): under the title")
                    #expect(layout.tabsY - layout.top - layout.boxY - layout.boxHeight - card >= air - 1, "\(what): from a focused card to the tabs")
                    #expect(layout.cardGap >= FocusSpacing.gap(reach: XboxCloudLayout.cardReach(layout.cardWidth)) - 1, "\(what): between cards of \(layout.cardWidth)")
                }
            }
        }
    }

    /// No number of covers a row with huge gaps (owner, 2026-12-29), and no page that rests half folded.
    @Test func coversFillTheirRowAndShortListsFoldWhole() {
        for (name, stage) in Self.shapes {
            let usual = XboxCloudLayout(stage, hasRecent: true)
            for n in usual.choices {
                let layout = XboxCloudLayout(stage, hasRecent: true, columns: n)
                #expect(layout.columns == n && layout.gapX <= 1.36 * usual.gapX, "\(name) \(n): gaps of \(layout.gapX) beside \(usual.gapX)")
            }
            for count in 1...30 { #expect(usual.end(count) == 0 || usual.end(count) >= usual.fold, "\(name) \(count)") }
        }
        #expect(!XboxCloudLayout(Self.shapes[0].stage, hasRecent: true).choices.contains(3), "on 16:9 three are too few")
    }

    @Test func aRowThatIsAlreadyClearDoesNotMoveThePage() {
        let layout = XboxCloudLayout(stage(1920, 2400, .tall), hasRecent: true, columns: 6), y = layout.rest(4, 0, 200)
        #expect(layout.rest(3, y, 200) == y, "one row back stays")
    }

    @Test func aPhoneAndASquareKeepTheirOwnNumberOfCovers() {
        #expect(Self.shapes.map { XboxCloudLayout.kind($0.stage) } == ["wide", "narrow", "compact", "narrow", "flat", "wide"])
    }

    @Test func theInfoPagesNameHasRoomBesideTheCover() {
        for (name, stage) in Self.shapes {
            let fit = XboxCloudInfo.fit(stage), gap = stage.width - 2 * fit.side - fit.cover - fit.column
            #expect((30...90).contains(gap), "\(name): \(gap) between cover and text")
            #expect(fit.column >= 560, "\(name): \(fit.column) for the text")
        }
    }

    /// iPhone Duo's own arrangements: a grid worth the name in every pose, and the covers' half of an active fold without the head.
    @Test(arguments: ["closed", "open", "book", "clamshell", "tall"]) func iPhoneDuoShowsCoversInEveryPose(_ pose: String) throws {
        #if DEBUG
        let duo = Duo(try #require(DemoDuo.window(pose))), split = duo.fold != nil && duo.side != nil
        let stage = duo.stage(in: split ? duo.column : duo.main), layout = XboxCloudLayout(stage, hasRecent: true, bare: split)
        #expect(split == ["book", "clamshell"].contains(pose))
        #expect(layout.columns >= 3)
        #expect(layout.bottom - layout.gridY >= 100, "\(layout.bottom - layout.gridY) for the covers")
        #expect((layout.stripHeight == 0) == split)
        #endif
    }
}

/// The focused game's picture over the wave (`XboxCloudTintTest.kt`).
struct XboxCloudTintTests {
    private static let area = HeroArea.standard
    private static let whole = HeroGeometry.Layout(extended: false, left: 0, top: 0, width: area.width, height: area.height, fade: 0)

    /// What a flat picture of `colour` becomes, at a share of the width and the height of the stage.
    private func at(_ colour: UInt32, _ dark: Bool, _ x: Double, _ y: Double, _ layout: HeroGeometry.Layout = whole) -> [Double] {
        var pixels = [UInt32](repeating: colour, count: 210 * 126)
        XboxCloudTint.tint(&pixels, 210, 126, Self.area, 1920, 1080, layout, dark: dark)
        let c = pixels[Int((90 + y * 1080) / 10) * 210 + Int((90 + x * 1920) / 10)]
        return [16, 8, 0].map { Double(c >> UInt32($0) & 255) }
    }

    private func light(_ c: [Double]) -> Double { (c[0] * 0.3 + c[1] * 0.59 + c[2] * 0.11) / 255 }

    @Test(arguments: [true, false]) func everyColourTurnsGreenAndKeepsItsLight(_ dark: Bool) {
        for colour in [0xFFB0_4020, 0xFF20_40C0, 0xFF80_8080, 0xFFE0_D040] as [UInt32] {
            let green = at(colour, dark, 0.9, 0.1), own = [16, 8, 0].map { Double(colour >> UInt32($0) & 255) }
            #expect(green[1] > green[0] && green[0] > green[2], "\(green)")
            #expect(abs(light(own) - light(green)) < 0.02, "\(own) to \(green)")
        }
    }

    @Test func whereThePictureIsGoneItAddsNothing() {
        #expect(at(0x00FF_FFFF, true, 0.5, 0.5) == [0, 0, 0], "black adds nothing by screen")
        #expect(at(0, false, 0.5, 0.5) == [255, 255, 255], "white takes nothing by multiply")
    }

    @Test(arguments: [true, false]) func itGivesWayAtTheBottomAndOnTheLeft(_ dark: Bool) {
        func strength(_ x: Double, _ y: Double) -> Double { let l = light(at(dark ? 0xFFFF_FFFF : 0xFF00_0000, dark, x, y)); return dark ? l : 1 - l }
        #expect(abs(strength(0.9, 0.1) - 1) < 0.01)
        #expect(abs(strength(0, 0.1) - 0.4) < 0.02 && abs(strength(0.9, 0.995) - 0.4) < 0.03)
    }

    @Test func theDarkEdgeUnderAWidePictureIsLightInTheLightTheme() {
        let band = HeroGeometry.Layout(extended: true, left: 0, top: 0, width: Self.area.width, height: 600, fade: HeroGeometry.fade), tint: UInt32 = 0xFF0E_1224
        #expect(light(at(tint, false, 0.9, 0.7, band)) > light(at(tint, false, 0.9, 0.1, band)) + 0.4)
    }
}

/// What the cloud's page keeps, and when a change of the library may move something under the player's hand (`XboxCloudStateTest.kt`).
@MainActor struct XboxCloudStateTests {
    private static let first = CloudLibrary(games: [game("a"), game("b"), game("c")], new: ["b"])

    private func state(_ now: CloudLibrary = first) -> XboxCloudState {
        let fake = XboxLibraryFake("none")
        fake.state = now
        let suite = "xbox-cloud-tests-\(UUID().uuidString)"
        return XboxCloudState(fake, columns: XboxCloudColumns(defaults: UserDefaults(suiteName: suite)!), locale: Locale(identifier: "en"))
    }

    private func shown(_ state: XboxCloudState) -> String { state.page.games.map(\.id).joined() }

    @Test func aChangeWaitsUntilThePlayerIsAtTheTop() async {
        let state = state(), before = state.page.number
        await state.take(Self.first.with { $0.games.append(game("d")) }) { false }
        #expect(shown(state) == "abc")
        #expect(state.changes.any, "the bar tells of it")
        state.settle()
        #expect(shown(state) == "abcd")
        #expect(!state.changes.any)
        #expect(state.page.number != before, "another list is another page")
    }

    @Test func theAnswersFollowTheFilterAndTheLibrary() async {
        let state = state()
        #expect(state.answers.counts.mine == 3 && state.answers.counts.shelves[.new] == 1)
        state.filter { $0.shelf = .new }
        #expect(state.answers.counts.mine == 1)
        // The same filter over another library
        await state.take(Self.first.with { $0.games.append(game("d")); $0.new = ["b", "d"] }) { true }
        #expect(state.answers.counts.mine == 2)
    }

    @Test func atTheTopItComesAtOnceAndTheSameGamesNeverTurnThePage() async {
        let state = state()
        await state.take(Self.first.with { $0.games.removeFirst() }) { true }
        #expect(shown(state) == "bc")
        let page = state.page.number
        await state.take(state.catalog.library.with { $0.time = CloudTime(leftMinutes: 10, totalMinutes: 900) }) { true }
        #expect(state.page.number == page)
    }

    @Test func aChangeOfTheFilterBringsWhatWaited() async {
        let state = state()
        await state.take(Self.first.with { $0.games.append(game("d", playable: false)) }) { false }
        state.filter { $0.everything = true }
        #expect(shown(state) == "abcd")
    }

    @Test func nothingSettlesUnderAnOpenInfo() async {
        let state = state()
        state.info = state.page.games[0]
        await state.take(Self.first.with { $0.games.append(game("d")) }) { true }
        state.settle()
        #expect(shown(state) == "abc")
        state.info = nil
        state.settle()
        #expect(shown(state) == "abcd")
    }

    @Test func anotherShelfWithAWaitingChangeStillSlidesAndKeepsItsPlace() async {
        let state = state()
        await state.take(Self.first.with { $0.games.append(game("d")); $0.new = ["b", "d"] }) { false }
        state.filter(travel: 1, scroll: 340) { $0.shelf = .new }
        #expect(shown(state) == "bd" && state.page.travel == 1 && state.page.start == 340)
    }

    @Test func aShelfWithoutAGameToPlayGivesWayToAllOfThem() {
        let state = state(Self.first.with { $0.games.append(game("d", playable: false)); $0.leaving = ["d"] })
        state.filter { $0.everything = true; $0.shelf = .leaving }
        #expect(shown(state) == "d")
        state.filter { $0.everything = false }
        #expect(state.filter.shelf == .all && shown(state) == "abc")
    }

    @Test func aShelfThatIsGoneGivesAllGames() async {
        let state = state()
        state.filter { $0.shelf = .new }
        #expect(shown(state) == "b")
        await state.take(Self.first.with { $0.new = [] }) { true }
        #expect(state.filter.shelf == .all)
        #expect(shown(state) == "abc")
    }

    @Test func theFocusStaysOnItsGameWhileTheListHasIt() {
        let state = state()
        state.focused = "b"
        state.filter { $0.shelf = .new }
        #expect(state.focused == "b")
        state.focused = "c"
        state.filter { $0.shelf = .all }
        state.filter { $0.shelf = .new }
        #expect(state.focused == "b")
    }

    @Test func theNextAccountStartsAfresh() async {
        let state = state()
        state.filter { $0.shelf = .new }
        state.focused = "b"
        await state.take(CloudLibrary(failure: .signedOut)) { false }
        #expect(state.page.games.isEmpty && state.filter == CloudFilter() && state.focused == nil && !state.changes.any)
    }

    @Test func theSearchLooksEverywhereAndGivesTheListBack() {
        let state = state(Self.first.with { $0.games.append(game("d", playable: false)) })
        state.look(for: "game d")
        #expect(shown(state) == "d")
        state.look(for: nil)
        #expect(shown(state) == "abc")
    }

    @Test func theLaterOfBothTimesIsWhenItWasPlayed() {
        let state = state(Self.first.with { $0.recent = [CloudPlayed(id: "a", at: 50)] })
        #expect(state.lastPlayed("a", nil) == 50)
        #expect(state.lastPlayed("a", CloudPlayTime(millis: 1, lastAt: 80)) == 80)
        #expect(state.lastPlayed("b", CloudPlayTime(millis: 1, lastAt: 20)) == 20)
        #expect(state.lastPlayed("c", nil) == nil)
    }

    /// The strongest reason first.
    @Test func theStrongestReasonOfAStartIsTold() {
        let hours = CloudLibrary(time: CloudTime(leftMinutes: 60, totalMinutes: 900), games: [game("a")]), a = game("a")
        func told(_ wait: Int?, _ sessions: Int? = 0, _ other: CloudGame? = nil) -> CloudAnswer { CloudAnswer(wait: wait, running: sessions.map { CloudRunning(game: other, sessions: $0) }) }
        let none = hours.with { $0.time = CloudTime(leftMinutes: 0, totalMinutes: 900) }
        #expect(CloudStart.of(game("a", playable: false), none, told(5, 1, game("b"))) == .outside)
        #expect(CloudStart.of(a, none, told(5, 1, game("b"))) == .noHours)
        #expect(CloudStart.of(a, hours, told(nil, nil)) == .offline, "neither question was answered")
        #expect(CloudStart.of(a, hours, told(5, 1, game("b"))) == .other)
        #expect(CloudStart.of(a, hours, told(0, 1)) == .other, "a session whose game is not known is another one")
        #expect(CloudStart.of(a, hours, told(0, 1, a)) == .other, "the service refuses a second session of the same game too")
        #expect(CloudStart.of(a, hours, told(5)) == .wait)
        #expect(CloudStart.of(a, hours, told(nil)) == .unknown)
        #expect(CloudStart.of(a, hours, nil) == .unknown)
        // The check failed before the network came; the answer now proves that it is there
        var stale = hours
        stale.failure = .noNetwork
        #expect(CloudStart.of(a, stale, told(0)) == .now)
        let free = hours.with { $0.time = CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true) }
        #expect(CloudStart.of(a, free, told(0)) == .now, "unlimited hours never run out")
    }

    /// The same games with another cover or offer: the grid has what the check learned, on the same page.
    @Test func theSameGamesTakeOverWhatACheckLearned() async {
        let state = state(), page = state.page.number
        await state.take(Self.first.with { $0.games[0].cover = "https://example.invalid/new" }) { false }
        #expect(state.page.games[0].cover == "https://example.invalid/new")
        #expect(state.page.number == page)
    }

    @Test func theStoryIsNotToldTwice() {
        func details(_ summary: String?, _ description: String? = nil) -> CloudDetails { CloudDetails(id: "a", description: description, summary: summary) }
        let short = "A calm game about a loud machine.", long = "\(short) It goes on, " + String(repeating: "and on ", count: 30)
        let whole = long.trimmingCharacters(in: .whitespaces)
        #expect(cloudStory(nil) == nil)
        #expect(cloudStory(details(short)) == short)
        #expect(cloudStory(details(short, long)) == whole, "a line only gives way to the text")
        let summary = String(repeating: "Another beginning. ", count: 9).trimmingCharacters(in: .whitespaces)
        #expect(cloudStory(details(summary, long)) == "\(summary)\n\n\(whole)")
    }
}

/// Where a direction leads on the page, and what B and X do there (`XboxCloudScreen.kt`).
@MainActor struct XboxCloudModelTests {
    private let fx = ShellFixture()
    private let launcher = Launcher()

    @MainActor private final class Launcher: XboxLauncher {
        var started: [String] = []
        func start(target: String, name: String) { started.append(target) }
    }

    private func model(_ library: String = "ready", split: Bool = false) -> XboxCloudModel {
        let fake = XboxLibraryFake(library)
        let state = XboxCloudState(fake, columns: XboxCloudColumns(defaults: UserDefaults(suiteName: "xbox-cloud-tests-\(UUID().uuidString)")!), locale: Locale(identifier: "en"))
        let model = XboxCloudModel(XboxWorld(XboxFakes("ready")), state, focus: FocusModel(initial: nil), actions: fx.actions)
        model.launcher = launcher
        model.memory = CloudWayMemory(defaults: UserDefaults(suiteName: "xbox-cloud-tests-\(UUID().uuidString)")!)
        model.reduced = true
        model.configure(stage(1920, 1080, .standard), keyboard: 0, split: split)
        model.open()
        return model
    }

    private func to(_ model: XboxCloudModel, _ from: String, _ direction: FocusDirection) -> XboxCloudModel.Step? { model.step(from: AnyHashable(from), direction) }

    @Test func theRowsLeadIntoEachOther() {
        let model = model(), games = model.games.map { XboxCloudIDs.game($0.id) }, columns = model.layout.columns
        #expect(to(model, games[1], .left) == .to(games[0]))
        #expect(to(model, games[0], .left) == .stay, "a row has an end")
        #expect(to(model, games[columns - 1], .right) == .stay)
        #expect(to(model, games[2], .down) == .to(games[columns + 2]))
        #expect(to(model, games[columns + 2], .up) == .to(games[2]))
        let last = games.count - 1
        #expect(to(model, games[last], .down) == .stay, "nothing is under the last row")
        // On Apple TV the tabs and the tools take the focus on the way
        model.skips = false
        #expect(to(model, games[0], .up) == .to(XboxCloudIDs.scope))
        #expect(to(model, XboxCloudIDs.filter, .down) == .to(games[columns - 1]), "the tools stand over the last covers")
        #expect(to(model, XboxCloudIDs.scope, .up) == .to(XboxCloudIDs.recent(model.recentGames[0].id)))
        #expect(to(model, XboxCloudIDs.recent(model.recentGames[1].id), .down) == .to(XboxCloudIDs.scope))
    }

    /// A controller has buttons for the tabs and the tools: one press each way between the games played last and the covers.
    @Test func theFocusSkipsTheTools() throws {
        let model = model(), layout = model.layout
        func go(_ direction: FocusDirection) throws -> String {
            guard case .to(let id)? = model.step(from: try #require(model.focus.focused), direction) else { return "" }
            model.focus.focus(id)
            model.focused(id)
            return try #require(id as? String)
        }
        let column = 4, cover = XboxCloudIDs.game(model.games[column].id)
        for i in 0...column { model.focused(XboxCloudIDs.game(model.games[i].id)) }
        model.focus.focus(cover)
        let card = try go(.up), middle = layout.place(column).x + layout.coverWidth / 2
        let nearest = model.recentGames.indices.min { a, b in
            func away(_ i: Int) -> Double { abs(layout.left + Double(i) * (layout.cardWidth + layout.cardGap) + layout.cardWidth / 2 - middle) }
            return away(a) < away(b)
        }!
        #expect(card == XboxCloudIDs.recent(model.recentGames[nearest].id))
        #expect(try go(.down) == cover)
        #expect(try go(.up) == card, "and to the same card again: the row does not wander")
    }

    @Test func withoutGamesPlayedLastUpShowsTheHeadFirst() async {
        let model = model()
        await model.state.take(model.state.catalog.library.with { $0.recent = [] }) { true }
        model.configure(model.stage, keyboard: 0, split: false)
        model.scroll.rest(at: 40, glides: false)
        let cover = XboxCloudIDs.game(model.games[0].id)
        #expect(to(model, cover, .up) == .stay)
        #expect(model.scroll.resting == 0)
        #expect(to(model, cover, .up) == nil, "the head is there: on to the status bar's buttons")
        #expect(to(model, "nav-home", .down) == .to(cover))
    }

    @Test func theFiltersTitleLineOpensTheSearch() async throws {
        let model = model()
        model.openFilter()
        model.sheet?.shown = true
        model.searchFromFilter()
        #expect(model.searching && model.state.zone == .search)
        for _ in 0..<500 where model.sheet != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.sheet == nil && model.focus.focused == AnyHashable(XboxCloudIDs.field))
    }

    /// The last row may be shorter: Down from a cover without one under it goes to the last game.
    @Test func aShortLastRowIsReachedFromEveryColumn() {
        let model = model(), columns = 5
        model.state.setColumns(XboxCloudLayout.kind(model.stage), columns)
        model.configure(model.stage, keyboard: 0, split: false)
        let games = model.games
        #expect(games.count % columns != 0)
        let above = (games.count - 1) / columns * columns - 1
        #expect(to(model, XboxCloudIDs.game(games[above].id), .down) == .to(XboxCloudIDs.game(games[games.count - 1].id)))
    }

    @Test func thePageOpensOnTheGamePlayedLast() {
        let model = model()
        #expect(model.focus.focused == AnyHashable(XboxCloudIDs.recent(model.recentGames[0].id)))
        #expect(model.current?.id == model.recentGames[0].id)
    }

    @Test func aFoldLeavesTheWayBetweenTheHalvesToTheGeometry() {
        let model = model(split: true), columns = model.layout.columns
        #expect(to(model, XboxCloudIDs.game(model.games[columns - 1].id), .right) == nil)
        #expect(to(model, XboxCloudIDs.recent(model.recentGames[0].id), .down) == nil)
    }

    /// B: from the search to the list, from the tools to the covers, from deep in the covers to the box, then out.
    @Test func backGoesUpBeforeItGoesOut() {
        let model = model()
        model.skips = false
        #expect(!model.capture(.back), "on the box it leaves")
        model.focused(XboxCloudIDs.scope)
        #expect(model.capture(.back))
        model.focused(XboxCloudIDs.game(model.games[0].id))
        #expect(!model.capture(.back), "from the first row too")
        model.focused(XboxCloudIDs.game(model.games[model.layout.columns].id))
        #expect(model.inRows)
        #expect(model.capture(.back))
        #expect(model.focus.focused == AnyHashable(XboxCloudIDs.recent(model.recentGames[0].id)))
        model.openSearch()
        #expect(model.capture(.back))
        #expect(!model.searching)
    }

    /// The bar's arrow closes the search, and leaves the library from wherever the focus is.
    @Test func theArrowClosesTheSearchFirst() {
        let model = model(), navigator = fx.actions.navigator
        let router = ShellRouter(navigator: navigator, layers: fx.layers, toasts: fx.toasts, actions: fx.actions)
        router.transition = { $0() }
        navigator.push(.xboxCloud)
        navigator.takeInput(model) { model.capture($0) }
        model.openSearch()
        router.arrowBack()
        #expect(navigator.current == .xboxCloud && !model.searching)
        model.focused(XboxCloudIDs.game(model.games[model.layout.columns].id))
        #expect(model.inRows)
        router.arrowBack()
        #expect(navigator.current != .xboxCloud)
    }

    /// X is a game's page on a game and on Apple TV the search on the tools; the right menu button, the same command, keeps the context menu.
    @Test func xIsTheGamesPageOrTheSearch() {
        let model = model(), navigator = fx.actions.navigator
        navigator.commandFromX = true
        #expect(model.capture(.options))
        #expect(model.info?.game.id == model.recentGames[0].id)
        let tools = self.model()
        tools.skips = false
        tools.focused(XboxCloudIDs.scope)
        #expect(tools.capture(.options))
        #expect(tools.searching)
        navigator.commandFromX = false
    }

    @Test func theShouldersTurnTheTabsAndTheTriggersTheSize() {
        let model = model(), shelf = model.state.filter.shelf, columns = model.layout.columns
        #expect(model.capture(.nextTab))
        #expect(model.state.filter.shelf != shelf)
        #expect(model.capture(.nextSubTab))
        #expect(model.state.columns(XboxCloudLayout.kind(model.stage)) == columns - 1, "R2 makes the covers larger")
    }

    /// A quick press before the service answered: what runs elsewhere is said first, and only the second press ends it.
    @Test func aStartWaitsForWhatRuns() async throws {
        let model = model("other_game"), game = model.recentGames[0]
        model.start(game, nil)
        let sheet = try #require(model.sheet)
        model.ask(game, sheet)
        sheet.shown = true
        model.play(game)
        while sheet.busy || sheet.answer?.asking != false { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.sheet === sheet && launcher.started.isEmpty, "the card says what runs")
        #expect(CloudStart.of(game, model.state.library.state, sheet.answer) == .other)
        try await Task.sleep(for: XboxCloudSheet.settles)
        model.play(game)
        while sheet.busy { try await Task.sleep(for: .milliseconds(20)) }
        #expect(launcher.started == [game.target.text])
    }

    /// The page of a failed start leads back to what it was about.
    @Test func theProblemPagesButtonStartsTheSameAgain() throws {
        let world = XboxWorld(XboxFakes("ready")), navigator = fx.actions.navigator
        func again(_ problem: XboxProblemPage, _ target: String?) { XboxHandOver.again(problem, target, "Any", world, launcher, fx.actions) }
        let console = XboxTarget.console("one").text, title = XboxLibraryFake("ready").state.games[0].target.text
        again(.unreachable, console)
        #expect(launcher.started == [console] && navigator.current == .start)
        again(.cloud, title)
        #expect(launcher.started == [console, title] && navigator.current == .xboxCloud)
        again(.running, title)
        #expect(launcher.started.count == 2, "what runs elsewhere is said first")
        #expect(navigator.current == .xboxCloud)
        again(.service, nil)
        #expect(launcher.started.count == 2 && navigator.current == .start, "nothing was started before")
        again(.signIn, title)
        #expect(navigator.current == .xbox(.code(.cloud)))
    }

    @Test func aGameThatWasAskedForOpensItsCard() {
        let fake = XboxLibraryFake("ready"), state = XboxCloudState(fake, locale: Locale(identifier: "en")), game = fake.state.playable[3]
        state.asked = game.id
        let model = XboxCloudModel(XboxWorld(XboxFakes("ready")), state, focus: FocusModel(initial: nil), actions: fx.actions)
        model.configure(stage(1920, 1080, .standard), keyboard: 0, split: false)
        model.open()
        guard case .start(let shown, _)? = model.sheet?.kind else { Issue.record("no card"); return }
        #expect(shown.id == game.id && state.asked == nil)
    }

    /// The answer comes under the thumb: a press meant for "Play" ends no other device's game.
    @Test func aLateAnswerEndsNoGame() async throws {
        let model = model("other_game"), game = model.recentGames[0]
        model.start(game, nil)
        let sheet = try #require(model.sheet)
        sheet.shown = true
        var now = ContinuousClock.now
        sheet.now = { now }
        model.ask(game, sheet)
        _ = await sheet.asking?.value
        now += XboxCloudSheet.settles - .milliseconds(1)
        model.play(game)
        #expect(!sheet.busy, "the button has only just changed")
        now += .milliseconds(1)
        #expect(sheet.settled)
        model.play(game)
        #expect(sheet.busy)
    }

    /// Neither does it lead elsewhere: the card's button is another one for a moment, whatever changed it, and "Play" at once again.
    @Test func aButtonThatTurnedTakesNoPressForAMoment() throws {
        let model = model(), game = model.recentGames[0]
        model.start(game, nil)
        let sheet = try #require(model.sheet)
        var now = ContinuousClock.now
        sheet.now = { now }
        #expect(sheet.settled, "it plays")
        sheet.tell(CloudAnswer(wait: nil, running: nil), game, model.state.library.state)
        #expect(!sheet.settled, "it tries again")
        now += XboxCloudSheet.settles
        #expect(sheet.settled)
        sheet.turns(to: .noHours)
        #expect(!sheet.settled, "it leads to the consoles")
        sheet.turns(to: .now)
        #expect(sheet.settled, "it plays")
    }

    /// Closed while the other game is being ended: nothing starts.
    @Test func aCardThatWasClosedStartsNothing() async throws {
        let model = model("other_game"), game = model.recentGames[0]
        model.start(game, nil)
        let sheet = try #require(model.sheet)
        sheet.shown = true
        var now = ContinuousClock.now
        sheet.now = { now }
        model.ask(game, sheet)
        _ = await sheet.asking?.value
        now += XboxCloudSheet.settles
        model.play(game)
        #expect(sheet.busy)
        model.closeSheet()
        while sheet.busy { try await Task.sleep(for: .milliseconds(20)) }
        #expect(launcher.started.isEmpty)
    }

    /// The zoom to another number of covers a row: the focused one stays the focused one and in view, and the old sheet keeps its look while it leaves.
    @Test func anotherNumberOfCoversKeepsTheFocusedOneInView() async throws {
        let model = model(), old = model.layout, id = model.games[20].id
        model.focused(XboxCloudIDs.game(id))
        model.resize(-1)
        let layout = model.layout, y = model.scroll.resting, at = layout.place(20)
        #expect(layout.columns == old.columns - 1 && model.state.focused == id)
        #expect(at.y - y >= layout.pinnedY - 1 && at.y - y + layout.coverHeight <= layout.bottom + 1, "\(at.y - y)")
        let left = try #require(model.left)
        #expect(left.number == model.state.sheet - 1 && left.layout == old)
        #expect(model.zoom == nil, "reduced motion only fades")
        #expect(model.scroll.head == 1 && model.scroll.y >= layout.fold, "the covers above are gone under the tabs: \(model.scroll.head) at \(model.scroll.y) of \(layout.fold)")
        // The sheet before is gone by then
        while model.left != nil { try await Task.sleep(for: .milliseconds(10)) }
        model.reduced = false
        model.resize(1)
        let zoom = try #require(model.zoom)
        #expect(zoom.ratio < 1 && Motion.zoomScale(zoom.ratio) > zoom.ratio)
        // Where the focused cover was on the screen, the old sheet still has it
        let back = try #require(model.left), was = back.layout.place(20)
        #expect(abs((was.y + back.shift - model.scroll.resting) - (at.y - y)) < 0.5)
    }

    @Test func aZoomIsAThirdOfTheChange() {
        #expect(abs(Motion.zoomScale(1.3) - 1.1) < 0.001 && abs(Motion.zoomScale(1.3) * Motion.zoomScale(1 / 1.3) - 1) < 0.001 && Motion.zoomScale(1) == 1)
    }

    /// The glide's end is known, so the rows on its way are made before it gets there.
    @Test func theRowsOfAGlideAreMadeAhead() {
        let model = model(), stage = model.stage, scroll = XboxCloudScroll()
        scroll.configure(model.layout, stage: stage, count: 97)
        let before = scroll.covers, layout = model.layout
        scroll.rest(at: model.layout.rest(6, 0, 97), glides: true)
        #expect(scroll.covers.contains(6 * layout.columns) && scroll.covers.contains(0), "\(before) became \(scroll.covers)")
    }

    /// A finger's scroll finds its covers made, and no frame makes more than one of them unless it is faster than that.
    @Test func aScrollMakesOneCoverAFrame() {
        let columns = 6, count = 300
        func covers(_ rows: Range<Int>) -> Range<Int> { max(rows.lowerBound, 0) * columns..<min(rows.upperBound * columns, count) }
        for later in [true, false] {
            var made = covers(18..<25)
            for frame in 0..<60 {
                // A row in ten frames
                let row = later ? 20 + frame / 10 : 20 - frame / 10, seen = covers(row..<row + 3), wanted = covers(row - 2..<row + 5), before = made
                made = CloudBuild.step(made, seen: seen, wanted: wanted, later: later)
                #expect(made.contains(seen.lowerBound) && made.contains(seen.upperBound - 1))
                #expect(Set(made).subtracting(before).count <= 1, "\(before) became \(made)")
                #expect(made.count <= 7 * columns + columns)
            }
        }
        // At rest it ends with exactly what is wanted
        var made = covers(5..<8)
        for _ in 0..<60 { made = CloudBuild.step(made, seen: covers(5..<8), wanted: covers(3..<10), later: true) }
        #expect(made == covers(3..<10))
        // A jump: what is seen now, nothing in between
        #expect(CloudBuild.step(made, seen: covers(40..<43), wanted: covers(38..<45), later: true) == covers(40..<43))
    }
}
#endif
