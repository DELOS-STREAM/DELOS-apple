#if DELOS_XBOX && DELOS_XBOX_CLOUD
import DelosCore
import DelosData
import Foundation
import Synchronization
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The cloud library against a scripted service, catalogue and picture host (XboxLibraryTest.kt). One thing is fetched at a time, so that the order
    /// can be told.
    @MainActor @Suite final class Library {
        /// A folder of one test, gone with it.
        private final class Folder {
            let url = URL.temporaryDirectory.appending(path: "delos-xbox-\(UUID().uuidString)", directoryHint: .isDirectory)
            init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            deinit { try? FileManager.default.removeItem(at: url) }
            var files: [URL] {
                (FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? [])
                    .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true && !$0.path.contains("/facts/") }
            }
            func block(_ name: String) {
                let place = url.appending(path: name)
                try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data("in the way".utf8).write(to: place)
            }
        }

        private nonisolated struct Game: Sendable {
            let id: String
            var playable = false
            var cover: String
            var name: String
            init(_ id: String, playable: Bool = false) {
                (self.id, self.playable) = (id, playable)
                (cover, name) = ("//store-images.s-microsoft.com/image/apps.\(id).1.cover", "Game \(id)")
            }

            func title(_ played: String? = nil) -> JsonObject {
                var o: JsonObject = ["titleId": .text("T\(id)"), "details": ["productId": .text(id.lowercased()), "hasEntitlement": .flag(playable), "userSubscriptions": ["XGPSTARTER"],
                                                                             "supportedInputTypes": id == "GAME1" ? ["Controller", "NativeTouch"] : ["Controller"]]]
                o["titleHistory"] = played.map { ["lastTimePlayed": .text($0)] }
                return o
            }

            var record: JsonObject {
                let host = "//store-images.s-microsoft.com/image"
                return [
                    "ProductTitle": .text(name), "PublisherName": "Somebody", "DeveloperName": "Someone", "LocalizedCategories": ["Bojové\u{a0}hry"], "ProductDescription": "Long",
                    "OriginalReleaseDate": "2026-06-11T15:00:00Z", "Attributes": [["Name": "SinglePlayer", "LocalizedName": "jeden hráč"], ["Name": "XblLocalCoop", "LocalizedName": "spolupráce  (2)"]],
                    "Image_Hero": ["URL": .text("\(host)/wide.\(id)")], "Screenshots": [["URL": .text("\(host)/shot.\(id)")]],
                    "ContentRating": ["LongName": "PEGI 12", "Description": "Od dvanácti let", "Age": 12, "LocalizedDescriptors": ["Násilí"]],
                    "Trailers": [["Caption": "First", "FormatURL": ["Hls": "https://cdn.trailers.xboxservices.com/a.m3u8"], "PreviewImageURL": "https://store-images.s-microsoft.com/image/poster"],
                                 ["Caption": "Steam's", "FormatURL": ["Hls": "https://video.akamai.steamstatic.com/a.m3u8"]],
                                 ["Caption": "No stream"], ["Caption": "Not Microsoft's", "FormatURL": ["Hls": "https://cdn.trailers.xboxservices.com.example/a.m3u8"]],
                                 ["Caption": "In the open", "FormatURL": ["Hls": "http://cdn.trailers.xboxservices.com/a.m3u8"]]],
                    "Image_Poster": ["URL": .text(cover)]]
            }
        }

        /// What the test decides, asked from the threads of the calls.
        private nonisolated final class Script: XboxPictures, XboxBytes, MetadataProviders, @unchecked Sendable {
            private let lock = NSLock()
            private var fetchedURLs: [String] = []
            private var sources: [String] = []

            var games = [Game("GAME1", playable: true), Game("GAME2"), Game("GAME3", playable: true), Game("GAME4")]
            var recent = ["GAME3"]
            var shelves = [XboxCatalog.new: ["game4", "ELSEWHERE"], XboxCatalog.leaving: [], XboxCatalog.popular: ["GAME1", "GAME2"]]
            var special: @Sendable (XboxRequest) throws(XboxNoAnswer) -> HttpsAnswer? = { _ in nil }
            var time: (code: Int, body: Data) = (404, Data())
            var streaming = false
            var metered = false
            var language = "cs-CZ"
            var wall = Int64(Date().timeIntervalSince1970 * 1000)

            func few() { (shelves, recent) = (shelves.mapValues { _ in [] }, []) }

            // The pictures' host
            var picture: @Sendable (String) throws(XboxNoPicture) -> Data = { _ in jpeg }
            var fetched: [String] { lock.withLock { fetchedURLs } }
            var covers: [String] { fetched.filter { $0.contains("cover") }.map { String($0.split(separator: "apps.")[1].prefix { $0 != "." }) } }
            func forget() { lock.withLock { (fetchedURLs, sources) = ([], []) } }
            func fetch(_ url: String, version: String?) throws(XboxNoPicture) -> XboxPictureFile? {
                lock.withLock { fetchedURLs.append(url) }
                return XboxPictureFile(bytes: try picture(url), version: nil)
            }
            func get(_ url: String, _ headers: [String: String]) throws(XboxNoAnswer) -> (code: Int, body: Data) {
                lock.withLock { timeAsked += 1 }
                if timeOffline { throw XboxNoAnswer(reason: "offline") }
                return time
            }
            private var timeAsked = 0
            /// How often the plan's hours were asked for.
            var asked: Int { lock.withLock { timeAsked } }
            var timeOffline = false

            // The PC side's sources
            struct Down: Error {}
            var entries: [MetadataCandidate] = []
            var company = "Someone"
            var sourceDown = false
            /// The time to beat is answered once this is false.
            var timeWaits: Bool { get { waits.load(ordering: .relaxed) } set { waits.store(newValue, ordering: .relaxed) } }
            private let waits = Atomic(false)
            var looked: [String] { lock.withLock { sources } }
            private func look(_ what: String) throws {
                lock.withLock { sources.append(what) }
                if sourceDown { throw Down() }
            }
            let available = true
            func search(_ title: String) async throws -> [MetadataCandidate] { try look("search \(title)"); return entries }
            func game(_ id: Int64) async throws -> MetadataCandidate? { Issue.record("only for a match by hand"); return nil }
            func hdr(steamAppIDs: [Int64], name: String) async throws -> HDREvidence { Issue.record("not for the cloud"); return HDREvidence() }
            func steamTags(_ steamAppIDs: [Int64]) async throws -> [String] { Issue.record("not for the cloud"); return [] }
            func completion(steamAppIDs: [Int64], name: String) async throws -> CompletionTime? {
                while timeWaits { try await Task.sleep(for: .milliseconds(2)) }
                try look("time")
                return CompletionTime(id: 1, name: name, seconds: 5 * 3600 + 90, url: "https://example.com")
            }
            func details(_ id: Int64) async throws -> GameDetails? {
                try look("details")
                return try Library.entry(id, company)
            }
        }

        nonisolated static func entry(_ id: Int64, _ company: String?) throws -> GameDetails {
            let o: JsonObject = ["id": .number(id), "name": "Any", "rating": .number("81.4"), "ratingCount": 210, "criticRating": .number("77.6"), "criticRatingCount": 9,
                                 "companies": .list(company.map { [["name": .text($0), "developer": true, "publisher": false, "porting": false, "supporting": false]] } ?? [])]
            return try JSONDecoder().decode(GameDetails.self, from: Data(o.description.utf8))
        }

        private nonisolated static let jpeg = Data([0xFF, 0xD8, 0xFF]) + Data(count: 197)

        private let folder = Folder()
        private let clock = FakeClock()
        private let service: FakeService
        private let store = FakeStore(Secrets.refresh)
        private let lines = Lines()
        private let tokens: XboxTokens
        private let script = Script()
        private let records = TestRecords()
        private let played: XboxPlayed

        init() {
            service = FakeService(clock)
            tokens = XboxTokens(service, clock, store, lines.log)
            played = XboxPlayed(records.again)
            service.override = { [script] r, _ throws(XboxNoAnswer) in
                if let answer = try script.special(r) { return answer }
                switch r.step {
                case "free cloud login": return FakeService.error(403, "OfferingAccessDenied")
                case "titles": return FakeService.ok(["results": .list(script.games.map { .object($0.title()) })])
                case "recent titles": return FakeService.ok(["results": .list(script.recent.map { .object(Game($0).title("2026-12-28T15:39:00Z")) })])
                case "title names", "game details":
                    return FakeService.ok(["Products": .object(JsonObject(Self.asked(r).compactMap { id in script.games.first { $0.id == id }.map { (id, .object($0.record)) } }))])
                case "shelf":
                    let id = r.url.split(separator: "id=")[1].prefix { $0 != "&" }
                    return HttpsAnswer(code: 200, body: Json.list([["title": "Shelf"]] + script.shelves[String(id)]!.map { ["id": .text($0)] }).description)
                default: return nil
                }
            }
        }

        private nonisolated static func asked(_ r: XboxRequest) -> [String] { parseObject(r.body!)!["Products"]!.list!.compactMap(\.string) }
        private func asked(_ step: String) -> [[String]] { service.requests.filter { $0.step == step }.map(Self.asked) }

        /// The waits of pauses: they end when the test says so.
        private nonisolated final class Pauses: Sendable {
            private let waiting = Mutex<[CheckedContinuation<Void, any Error>]>([])
            var some: Bool { waiting.withLock { !$0.isEmpty } }
            func rest() async throws {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { one in
                        waiting.withLock { $0.append(one) }
                        if Task.isCancelled { end(CancellationError()) }
                    }
                } onCancel: { end(CancellationError()) }
            }
            func end(_ error: (any Error)? = nil) {
                let all = waiting.withLock { list in defer { list = [] }; return list }
                for one in all { if let error { one.resume(throwing: error) } else { one.resume() } }
            }
        }
        private let pauses = Pauses()

        private func library() -> XboxLiveLibrary {
            let (tokens, script, pauses) = (tokens, script, pauses)
            let sources = MetadataStore(providers: script, cache: DiskCache(directory: folder.url.appending(path: "facts"), budget: 1 << 20, maxEntryBytes: 1 << 20), now: { script.wall })
            let library = XboxLiveLibrary(.init(
                http: service, tokens: { tokens }, store: store, files: XboxLibraryStore(folder.url, lines.log), pictures: script, bytes: script, clock: clock, log: lines.log,
                locale: { script.language }, metered: { script.metered }, facts: XboxGameFacts(records: sources), played: played, wall: { script.wall }, workers: 1,
                rest: { _ in try await pauses.rest() }))
            library.streaming = { script.streaming }
            return library
        }

        /// Waits until `library` does nothing more, or pauses.
        private func quiet(_ library: XboxLiveLibrary) async {
            let from = ContinuousClock.now
            while library.isBusy || library.fetchesAhead && !pauses.some {
                if ContinuousClock.now - from > .seconds(20) { Issue.record("it does not come to rest: \(lines.text)"); return }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }

        private func done(_ library: XboxLiveLibrary, _ call: (XboxLiveLibrary) -> Void) async {
            call(library)
            await quiet(library)
        }

        private func shown() async -> XboxLiveLibrary {
            let library = library()
            await done(library) { $0.shown() }
            return library
        }

        private func goOn(_ library: XboxLiveLibrary) async {
            pauses.end()
            await quiet(library)
        }

        private func until(_ holds: () -> Bool) async {
            let from = ContinuousClock.now
            while !holds() {
                if ContinuousClock.now - from > .seconds(20) { Issue.record("it never comes: \(lines.text)"); return }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }

        private func later(_ ms: Int64) throws {
            script.wall += ms
            try clock.sleep(ms)
        }

        private func silent() {
            #expect(Secrets.found(in: lines.text).isEmpty)
            for name in ["GAME1", "Game GAME"] { #expect(!lines.text.contains(name), "\(lines.text)") }
        }

        private var lists: Bool { folder.files.contains { $0.lastPathComponent.hasPrefix("lists-") } }
        private func offline() { script.special = { _ throws(XboxNoAnswer) in throw XboxNoAnswer(reason: "offline") } }
        private func normal() { script.special = { _ in nil } }

        // MARK: - Opening

        @Test func theFirstOpeningTakesThreeStepsAndShowsEverything() async {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000))
            let library = library()
            let steps = Box<[CloudOpening]>([])
            let look: @Sendable () -> Void = {
                DispatchQueue.main.sync { MainActor.assumeIsolated { if let step = library.state.opening { steps.value.append(step) } } }
            }
            script.special = { _ in look(); return nil }
            script.picture = { _ in look(); return Self.jpeg }
            await done(library) { $0.shown() }
            let seen = steps.value
            let order: [CloudStep] = seen.map(\.step).reduce(into: []) { if $0.last != $1 { $0.append($1) } }
            #expect(order == [.titles, .names, .covers])
            #expect(seen.last { $0.step == .names }?.total == 4 && seen.last { $0.step == .covers }?.total == 2, "names of all, covers of what can be played")
            let now = library.state
            #expect(now.opening == nil && now.access == .allowed && now.plan == "Game Pass Starter Edition" && !now.checking && now.failure == nil)
            #expect(now.time == CloudTime(leftMinutes: 592, totalMinutes: 600, resets: .monthly))
            #expect(now.playable.map(\.id) == ["GAME1", "GAME3"])
            let first = now.byID["GAME1"]!
            #expect([first.name, first.publisher, first.categories.first, first.target.text] == ["Game GAME1", "Somebody", "Bojové hry", "xgpuweb TGAME1"])
            #expect(first.touch && now.byID["GAME2"]?.touch == false)
            #expect(first.players == [.solo, .local] && first.released == CloudDay(2026, 6, 11), "from the full records, which follow the covers")
            #expect(now.recent == [CloudPlayed(id: "GAME3", at: 1_798_472_340_000)])
            #expect([now.new, now.leaving, now.popular] == [["GAME4"], [], ["GAME1", "GAME2"]], "only games of the lists, whatever their case")
            #expect(script.covers == ["GAME1", "GAME3", "GAME2", "GAME4"], "the playable ones first")
            #expect(now.ahead?.finished == true && library.kept(first.cover!, .cover) != nil)
            #expect(script.fetched.first == "https://store-images.s-microsoft.com/image/apps.GAME1.1.cover?w=480&format=jpg")
            silent()
        }

        @Test func theNextRunHasItAllAtOnceAndAsksOnlyForWhatChanged() async throws {
            _ = await shown()
            service.forget()
            script.forget()
            let next = await shown()
            #expect(service.steps().isEmpty, "nothing is asked in the first minutes")
            #expect(next.state.games.count == 4 && next.state.games.first?.players == [.solo, .local])
            // One came, one went
            script.games = script.games.dropFirst() + [Game("GAME5", playable: true)]
            try later(XboxLiveLibrary.freshMs)
            await done(next) { $0.shown() }
            #expect(next.state.games.map(\.id) == ["GAME2", "GAME3", "GAME4", "GAME5"])
            #expect(asked("title names") == [["GAME5"]] && asked("game details") == [["GAME5"]], "only the new game's")
            #expect(script.covers == ["GAME5"])
            #expect(!folder.files.contains { $0.lastPathComponent.contains("GAME1") }, "the cover and the record of the game that left are gone")
            #expect(!next.state.checking)
            silent()
        }

        @Test func onceADayAllNamesAreAskedForAndAChangedCoverComes() async throws {
            let library = await shown()
            script.forget()
            script.games[1].cover += "2"
            script.games[1].name = "Renamed"
            try later(XboxLiveLibrary.freshMs)
            await done(library) { $0.shown() }
            #expect(library.state.byID["GAME2"]?.name == "Game GAME2")
            try later(XboxLiveLibrary.namesFreshMs)
            await done(library) { $0.shown() }
            #expect(library.state.byID["GAME2"]?.name == "Renamed" && script.fetched.count == 1)
        }

        /// Every plan the library can name has its picture, and one it cannot name has none.
        @Test func onlyUltimateGetsMoreThanFullHD() {
            func of(_ code: String) -> XboxPlanPicture? { .of(XboxLiveLibrary.plan([code])) }
            #expect(of("XGPULTIMATE") == XboxPlanPicture(lines: 1440, megabits: 30))
            for code in ["XGPPREMIUM", "XGPSTANDARD", "XGPESSENTIAL", "XGPCORE", "XGPSTARTER"] { #expect(of(code) == XboxPlanPicture(lines: 1080, megabits: 12), "\(code)") }
            #expect(XboxPlanPicture.of(nil) == nil && of("SOMETHINGNEW") == nil)
        }

        // MARK: - What can go wrong

        @Test func theStartScreenLearnsThePlanAndTheHoursWithoutTheCatalogue() async {
            let library = library()
            await done(library) { $0.glance() }
            #expect(library.state.access == .allowed && library.state.plan == "Game Pass Starter Edition")
            #expect(library.state.games.isEmpty && library.state.opening == nil, "no loader for it")
            for step in ["title names", "game details", "shelf"] { #expect(service.count(step) == 0, "\(step)") }
            let asked = service.requests.count
            await done(library) { $0.glance() }
            #expect(service.requests.count == asked, "not again within the minute")
            await done(library) { $0.shown() }
            #expect(library.state.games.count == 4, "the dashboard still opens it all")
        }

        @Test func aDashboardOpenedRightAfterTheStartScreenIsNotForgotten() async throws {
            let library = library()
            await done(library) { library in
                library.resume()
                library.glance()
                library.shown()
            }
            #expect(library.state.games.count == 4)
            var known = library.state
            try later(11 * 60_000)
            script.special = { r throws(XboxNoAnswer) in if r.step == "titles" { throw XboxNoAnswer(reason: "offline") } else { nil } }
            await done(library) { $0.glance() }
            var now = library.state
            (known.ahead, now.ahead) = (nil, nil)
            #expect(now == known, "without a connection all stays, and nothing says otherwise")
        }

        @Test func aStartScreenWhoseLoginsAreBothRefusedSaysSoAndForgetsItsGlanceWithTheAccount() async throws {
            var known: String?
            script.special = { r throws(XboxNoAnswer) in ["cloud login", "free cloud login"].contains(r.step) ? FakeService.error(403, "OfferingAccessDenied") : nil }
            let library = library()
            await done(library) { $0.glance() }
            #expect(library.state.access == .noPlan)
            known = store.account
            await library.forget()
            store.account = known
            normal()
            await done(library) { $0.glance() }
            #expect(library.state.access == .allowed, "another account is asked at once")
        }

        /// Who looks at the hours, as the library's page and the start screen do.
        private func look(_ library: XboxLiveLibrary) -> Task<Void, Never> {
            Task {
                var seen: Int64?, job: Task<Void, Never>?
                while !Task.isCancelled {
                    if library.uncounted != seen {
                        seen = library.uncounted
                        job?.cancel()
                        job = Task { await library.awaitCount() }
                    }
                    try? await Task.sleep(for: .milliseconds(1))
                }
                job?.cancel()
            }
        }

        /// A stream of so many minutes.
        private func play(_ library: XboxLiveLibrary, _ minutes: Int64) async {
            script.streaming = true
            let hours = library.hours { minutes * 60_000 }
            script.streaming = false
            hours.end()
            await quiet(library)
        }

        /// Every wait of the library ends after `ms`, and Microsoft was then asked `asked` times.
        private func after(_ ms: Int64, _ library: XboxLiveLibrary, asked: Int) async throws {
            // Who waits has to be there first
            try? await Task.sleep(for: .milliseconds(20))
            try later(ms)
            pauses.end()
            await until { script.asked >= asked }
            await quiet(library)
            #expect(script.asked == asked)
        }

        /// Back from a game: the games played last, however young the last check is, and no catalogue.
        @Test func afterAGameTheGamesPlayedLastAreAskedAgain() async {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000))
            let library = await shown(), names = service.count("title names")
            script.time = (200, Self.playTime(left: 470 * 60, most: 36_000))
            script.recent = ["GAME1", "GAME3"]
            await done(library) { $0.shown() }
            #expect(library.state.time?.leftMinutes == 592 && library.state.recent.map(\.id) == ["GAME3"], "the last check is young")
            script.streaming = true
            let hours = library.hours { 90_000 }
            hours.end()
            await until { pauses.some }
            #expect(library.state.recent.map(\.id) == ["GAME3"], "the stream still ends")
            script.streaming = false
            pauses.end()
            await until { pauses.some }
            pauses.end()
            await until { library.state.recent.map(\.id) == ["GAME1", "GAME3"] }
            #expect(service.count("title names") == names)
        }

        @Test func theOwnCountStandsUntilMicrosoftCountedTheStream() async throws {
            let counted = script.wall / 1000 - 9_000
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000, counted: counted))
            let library = await shown()
            await play(library, 40)
            #expect(library.state.time?.leftMinutes == 552, "at once, before Microsoft is asked")
            try later(XboxLiveLibrary.countedMs)
            await done(library) { $0.refresh() }
            #expect(library.state.time?.leftMinutes == 552, "the old answer does not bring the old hours back")
            script.time = (200, Self.playTime(left: 551 * 60, most: 36_000, counted: counted + 9_000))
            await done(library) { $0.refresh() }
            #expect(library.state.time?.leftMinutes == 551 && library.uncounted == nil)
        }

        @Test func anOpenLibraryAsksTwiceForTheHoursOfTheLastGame() async throws {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000, counted: script.wall / 1000 - 7_200))
            let library = await shown(), checks = service.count("titles"), before = script.asked
            let page = look(library)
            defer { page.cancel() }
            await play(library, 5)
            await done(library) { $0.refresh() }
            #expect(script.asked == before && library.state.time?.leftMinutes == 587, "Microsoft has not counted it that soon")
            try await after(XboxLiveLibrary.countedMs, library, asked: before + 1)
            #expect(library.state.time?.leftMinutes == 587, "not counted yet")
            #expect(lines.text.contains("play time in the library: \(587 * 60) s left were shown, the own count stays"))
            script.time = (200, Self.playTime(left: 586 * 60, most: 36_000, counted: script.wall / 1000 + 30))
            try await after(XboxLiveLibrary.countedLaterMs - XboxLiveLibrary.countedMs, library, asked: before + 2)
            #expect(library.state.time?.leftMinutes == 586)
            #expect(lines.text.contains("play time: \(586 * 60) s left of 36000 s, counted 30 s ago"))
            #expect(lines.text.contains("play time in the library: \(587 * 60) s left were shown, the answer is taken"))
            for _ in 0..<3 { try await after(XboxLiveLibrary.countedLaterMs, library, asked: before + 2) }
            #expect(service.count("titles") == checks + 1, "only the hours, but for the wish")
        }

        @Test func aLibraryThatWasLeftAsksWhenItIsOpenedAgain() async throws {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000, counted: 5))
            let library = await shown(), before = script.asked
            let page = look(library)
            await play(library, 5)
            page.cancel()
            await page.value
            for _ in 0..<3 { try await after(60_000, library, asked: before) }
            script.timeOffline = true
            await library.awaitCount()
            #expect(script.asked == before + 1 && library.state.time?.leftMinutes == 587, "a call that fails changes nothing")
            script.timeOffline = false
            script.time = (200, Self.playTime(left: 587 * 60, most: 36_000, counted: 500))
            await library.awaitCount()
            #expect(script.asked == before + 2 && library.state.time?.countedAt == 500)
            await library.awaitCount()
            #expect(script.asked == before + 2)
        }

        @Test func anAnswerThatNeverCountsTheStreamWinsAfterAWhile() async throws {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000, counted: 5))
            let library = await shown()
            await play(library, 40)
            #expect(library.state.time?.leftMinutes == 552)
            try clock.sleep(XboxLiveLibrary.countHoldsMs)
            await done(library) { $0.refresh() }
            #expect(library.state.time?.leftMinutes == 592)
        }

        @Test func aLookDuringAStreamAsksOnlyForTheHours() async throws {
            script.time = (200, Self.playTime(left: 592 * 60, most: 36_000, counted: 5))
            let library = await shown(), titles = service.count("titles")
            let hours = library.hours { 0 }
            script.time = (200, Self.playTime(left: 300 * 60, most: 36_000, counted: script.wall / 1000))
            hours.look()
            await quiet(library)
            #expect(hours.time?.leftMinutes == 300)
            try clock.sleep(XboxHours.askMs)
            script.timeOffline = true
            hours.look()
            await quiet(library)
            #expect(hours.time?.leftMinutes == 300, "no answer: the last value goes on")
            #expect(service.count("titles") == titles)
        }

        @Test func aFailedOpeningSaysSoAndTheWishTriesAgain() async {
            script.special = { r throws(XboxNoAnswer) in if r.step == "titles" { throw XboxNoAnswer(reason: "offline") } else { nil } }
            let library = await shown()
            #expect(library.state.failure == .noNetwork && library.state.opening?.step == .titles, "the step it stopped at stays")
            await done(library) { $0.shown() }
            #expect(service.count("titles") == 1, "not at every showing")
            normal()
            await done(library) { $0.refresh() }
            #expect(library.state.failure == nil && library.state.games.count == 4)
        }

        @Test func aFailedCheckLeavesTheLibraryAsItIs() async throws {
            let library = await shown()
            for answer in [nil, HttpsAnswer(code: 503, body: ""), FakeService.ok(["results": []])] {
                script.special = { r throws(XboxNoAnswer) in
                    guard let answer else { throw XboxNoAnswer(reason: "offline") }
                    return r.step == "titles" || !answer.ok ? answer : nil
                }
                try later(XboxLiveLibrary.freshMs)
                await done(library) { $0.refresh() }
                #expect(library.state.failure != nil && library.state.games.count == 4 && !library.state.checking)
            }
            normal()
            let next = self.library()
            await done(next) { $0.resume() }
            #expect(next.state.games.count == 4, "and so it is after a restart")
        }

        @Test func aLoginWithAFaultTakesNoGamesAway() async throws {
            let library = await shown()
            script.special = { r in
                switch r.step {
                case "cloud login": HttpsAnswer(code: 503, body: "")
                case "free cloud login": FakeService.ok(["gsToken": .text(Secrets.gsToken), "market": "CZ", "durationInSeconds": 14_400,
                                                         "offeringSettings": ["regions": [["name": "First", "baseUri": "https://first.xboxlive.com/", "isDefault": true]]]])
                case "titles": FakeService.ok(["results": [.object(Game("FREE").title())]])
                default: nil
                }
            }
            try clock.sleep(5 * 60 * 60_000)
            try later(XboxLiveLibrary.freshMs)
            await done(library) { $0.refresh() }
            #expect(library.state.failure == .serviceDown && library.state.games.count == 4)
            #expect(library.kept(library.state.games[0].cover!, .cover) != nil)
        }

        /// Another language: the covers are there, its lists are not. A login that did not work this once must not cost the covers of its games.
        @Test func aLoginWithAFaultDeletesNoCoversWithoutListsEither() async throws {
            let covers = await shown().state.games.map { $0.cover! }
            script.games.append(Game("FREE"))
            script.special = { r in
                switch r.step {
                case "cloud login": HttpsAnswer(code: 503, body: "")
                case "free cloud login": FakeService.ok(["gsToken": .text(Secrets.gsToken), "market": "CZ", "durationInSeconds": 14_400,
                                                         "offeringSettings": ["regions": [["name": "First", "baseUri": "https://first.xboxlive.com/", "isDefault": true]]]])
                case "titles": FakeService.ok(["results": [.object(Game("FREE").title())]])
                default: nil
                }
            }
            try clock.sleep(5 * 60 * 60_000)
            script.language = "de-DE"
            let library = await shown()
            #expect(library.state.games.map(\.id) == ["FREE"] && library.state.checkedAt == nil, "not the whole library: it is asked for again soon")
            #expect(covers.allSatisfy { library.kept($0, .cover) != nil })
            normal()
            try later(XboxLiveLibrary.againMs)
            await done(library) { $0.shown() }
            #expect(library.state.games.count == 5 && library.state.checkedAt != nil)
        }

        @Test func aSignInThatIsOverTakesItsListsAlong() async throws {
            let library = await shown()
            try clock.sleep(5 * 60 * 60_000)
            script.special = { r in r.step == "token renewal" ? FakeService.error(400, "invalid_grant") : nil }
            await done(library) { $0.refresh() }
            #expect(library.state == CloudLibrary(failure: .signedOut) && !lists)
        }

        @Test func anotherAccountDoesNotSeeTheListsThatWereKept() async {
            _ = await shown()
            store.account = "another"
            script.streaming = true
            offline()
            let next = library()
            await done(next) { $0.resume() }
            #expect(next.state.games.isEmpty && !lists)
        }

        @Test func shelvesAndHoursThatDoNotComeStopNothing() async {
            script.special = { r in ["shelf", "recent titles"].contains(r.step) ? HttpsAnswer(code: 404, body: "") : nil }
            let now = await shown().state
            #expect(now.failure == nil && now.games.count == 4 && now.recent.isEmpty && now.new.isEmpty && now.popular.isEmpty && now.time == nil)
        }

        @Test func namesThatDidNotComeAreAskedForAtTheNextShowing() async throws {
            script.games = (1...60).map { Game("GAME\($0)", playable: $0 == 1) }
            script.few()
            script.special = { r in r.step == "title names" && Self.asked(r).count < XboxCatalog.atOnce ? HttpsAnswer(code: 504, body: "") : nil }
            let library = await shown()
            #expect(library.state.games.count == XboxCatalog.atOnce, "a game without a name is not shown")
            normal()
            try later(XboxLiveLibrary.againMs)
            await done(library) { $0.shown() }
            #expect(library.state.games.count == 60)
        }

        @Test func anAccountWithoutTheCloudIsToldWhyAndKeepsNothing() async throws {
            let library = await shown()
            for (answer, access) in [(FakeService.error(403, "OfferingAccessDenied"), CloudAccess.noPlan), (HttpsAnswer(code: 404, body: ""), .notInCountry)] {
                script.special = { r in ["cloud login", "free cloud login"].contains(r.step) ? answer : nil }
                try clock.sleep(5 * 60 * 60_000)
                await done(library) { $0.refresh() }
                #expect(library.state.access == access && library.state.games.isEmpty && library.state.failure == nil)
            }
            #expect(!lists)
            script.special = { r in ["cloud login", "free cloud login"].contains(r.step) ? HttpsAnswer(code: 400, body: "") : nil }
            await done(library) { $0.refresh() }
            #expect(library.state.failure == .refused, "a refusal nobody knows says nothing of the plan")
        }

        // MARK: - Ahead

        @Test func nothingIsFetchedAheadDuringAStreamOrOnAMeteredNetwork() async {
            script.metered = true
            let library = await shown()
            #expect(script.covers.isEmpty, "only what is on the screen comes, when it is asked for")
            #expect(await library.picture(library.state.byID["GAME2"]!.cover!, .cover) != nil)
            #expect(library.state.ahead == CloudAhead(kept: 0, total: 4, pause: .metered))
            script.metered = false
            script.streaming = true
            await goOn(library)
            #expect(library.state.ahead == CloudAhead(kept: 1, total: 4, pause: .stream))
            await goOn(library)
            #expect(library.state.ahead?.pause == .stream, "still")
            script.streaming = false
            await goOn(library)
            #expect(library.state.ahead == CloudAhead(kept: 4, total: 4))
            #expect(script.covers.count == 4 && service.count("game details") == 1, "nothing twice")
        }

        @Test func whatIsOnTheScreenComesFirst() async {
            script.streaming = true
            let library = await shown()
            library.visible(["GAME4", "GAME1"])
            script.streaming = false
            await goOn(library)
            #expect(script.covers.prefix(2) == ["GAME4", "GAME1"])
        }

        @Test func aLostConnectionWaitsAndAMissingPictureDoesNot() async throws {
            script.games = (1...12).map { Game("GAME\($0)", playable: $0 == 1) }
            script.few()
            script.picture = { url throws(XboxNoPicture) in if url.contains("GAME1.") { Self.jpeg } else { throw .unreached("offline") } }
            let library = await shown()
            #expect(library.state.ahead == CloudAhead(kept: 1, total: 12, pause: .noNetwork))
            // Back, but one cover is no picture
            script.picture = { url in url.contains("GAME7.") ? Data("<html>".utf8) : Self.jpeg }
            try later(XboxLiveLibrary.offlineMs)
            await goOn(library)
            #expect(library.state.ahead == CloudAhead(kept: 11, total: 11) && library.kept(library.state.byID["GAME7"]!.cover!, .cover) == nil)
        }

        /// The host's "there is none" is no lost connection, or the same covers would be asked for as long as the app lives.
        @Test func manyMissingCoversHoldNothingUp() async {
            script.games = (1...20).map { Game("GAME\($0)", playable: $0 < 9) }
            script.few()
            script.picture = { url throws(XboxNoPicture) in
                if (1...8).contains(where: { url.contains("GAME\($0).") }) { throw .answered(404) }
                if url.contains("GAME9.") { throw .answered(503) }
                return Self.jpeg
            }
            let library = await shown()
            #expect(library.state.ahead == CloudAhead(kept: 11, total: 11))
            #expect(script.covers.count { $0 == "GAME9" } == 2, "one that had a fault is asked for twice")
            #expect(service.count("game details") == 1 && library.state.games.allSatisfy { $0.released != nil }, "the records came as well")
        }

        @Test func aFullDeviceEndsTheFetchingAhead() async {
            folder.block("details-cs-CZ")
            let library = await shown()
            #expect(service.count("game details") == 1, "not again and again")
            try? FileManager.default.removeItem(at: folder.url.appending(path: "details-cs-CZ"))
            await done(library) { $0.shown() }
            #expect(service.count("game details") == 1, "not in this run")
            await library.deletePictures()
            folder.block("pictures/cover")
            script.forget()
            await done(library) { $0.shown() }
            #expect(script.covers.count == 1)
        }

        @Test func aRestartGoesOnWhereTheLastRunStopped() async {
            script.streaming = true
            _ = await shown()
            service.forget()
            script.forget()
            script.streaming = false
            pauses.end(CancellationError())
            let next = library()
            await done(next) { $0.resume() }
            #expect(script.covers == ["GAME1", "GAME3", "GAME2", "GAME4"], "what was missing, without a question to the account")
            #expect(service.steps() == ["POST game details"] && next.state.ahead == CloudAhead(kept: 4, total: 4))
        }

        // MARK: - One game

        @Test func theFullRecordIsKeptAndAPictureComesOnce() async throws {
            let library = await shown()
            service.forget()
            let details = try #require(await library.details("GAME2"))
            #expect(service.count("game details") == 0, "from the device")
            #expect([details.description, details.developer, details.rating?.name, details.rating?.reasons.first] == ["Long", "Someone", "PEGI 12", "Násilí"])
            #expect(details.features == ["jeden hráč", "spolupráce (2)"])
            #expect(details.trailers == [CloudTrailer(title: "First", stream: "https://cdn.trailers.xboxservices.com/a.m3u8", poster: "https://store-images.s-microsoft.com/image/poster"),
                                         CloudTrailer(title: "Steam's", stream: "https://video.akamai.steamstatic.com/a.m3u8", poster: nil)])
            script.forget()
            async let one = library.picture(details.wide!, .wide)
            async let two = library.picture(details.wide!, .wide)
            let files = await [one, two]
            #expect(files[0] != nil && files[0] == files[1])
            #expect(try Data(contentsOf: files[0]!) == Self.jpeg)
            #expect(script.fetched == ["https://store-images.s-microsoft.com/image/wide.GAME2?w=1600&format=jpg"])
            #expect(await library.picture("https://example.com/a.jpg", .shot) == nil, "nobody else's host")
            #expect(await library.details("GAME99") == nil, "no such game")
            // An old record is asked for again, and stays without an answer
            script.special = { r throws(XboxNoAnswer) in if r.step == "game details" { throw XboxNoAnswer(reason: "offline") } else { nil } }
            script.wall += XboxLiveLibrary.recordFreshMs + 60_000
            #expect(await library.details("GAME2")?.description == "Long")
            #expect(service.count("game details") > 0)
        }

        @Test func theWaitAndASessionThatStillRuns() async {
            let library = library()
            #expect(await library.wait("GAME1") == nil, "nothing is known before the library")
            #expect(await library.running() == nil)
            await done(library) { $0.shown() }
            #expect(await library.wait("GAME1") == 6, "400 s")
            #expect(await library.running() == CloudRunning(game: nil, sessions: 0), "none is an answer")
            func session(_ title: String?) -> HttpsAnswer {
                var one: JsonObject = ["sessionPath": "v5/sessions/cloud/only-here"]
                one["titleId"] = title.map(Json.text)
                return FakeService.ok(["results": [.object(one)]])
            }
            let known = session("TGAME3"), unknown = session(nil)
            script.special = { r in r.step == "active sessions" ? known : nil }
            #expect(await library.running()?.game?.id == "GAME3")
            script.special = { r in r.step == "active sessions" ? unknown : r.step == "session end" ? HttpsAnswer(code: 500, body: "") : nil }
            let running = await library.running()
            #expect(running != nil && running?.game == nil, "one runs, nobody says which")
            #expect(await library.endRunning() == false)
            normal()
            #expect(await library.endRunning())
            #expect(service.steps().last == "DELETE session end")
            script.special = { r in
                r.step == "active sessions" ? FakeService.ok(["results": [["sessionPath": "v5/sessions/cloud/tv-1"], ["sessionPath": "v5/sessions/cloud/tv-2"]]]) : nil
            }
            #expect(await library.running()?.sessions ?? 0 >= 2, "all of them are told")
            offline()
            #expect(await library.wait("GAME1") == nil)
            #expect(await library.running() == nil, "no answer is none")
            #expect(await library.endRunning() == false, "nobody knows whether one runs")
        }

        /// The start card must know what the stream will meet once it goes to the service's own server (`XboxSession.start`).
        @Test func aChosenServerThatRefusesDoesNotHideWhatRunsOnTheDefault() async throws {
            let library = await shown()
            defer { store.server = nil }
            store.server = "Second"
            let runs = FakeService.ok(["results": [["sessionPath": "v5/sessions/cloud/tv", "titleId": "TGAME3"]]])
            @Sendable func chosen(_ r: XboxRequest) -> Bool { r.url.contains("second.xboxlive.com") }
            for status in [401, 403, 500, 503] {
                script.special = { r in chosen(r) ? HttpsAnswer(code: status, body: "") : r.step == "active sessions" && r.url.contains("/cloud/") ? runs : nil }
                let running = await library.running()
                #expect(running?.game?.id == "GAME3" && running?.sessions == 1, "HTTP \(status)")
                #expect(await library.wait("GAME1") == 6, "HTTP \(status): the wait where it will play")
            }
            #expect(await library.endRunning(), "and it can be ended")
            #expect(service.requests.last { $0.step == "session end" }?.url == "https://first.xboxlive.com/v5/sessions/cloud/tv")
            // Nothing runs, and the start is offered
            script.special = { r in chosen(r) ? HttpsAnswer(code: 500, body: "") : nil }
            let none = await library.running(), wait = await library.wait("GAME1")
            #expect(none?.sessions == 0 && wait == 6)
            #expect(try tokens.region(.cloud).name == "Second", "the chosen one is not blamed for a look")
            // Neither server answers: nobody knows the wait
            script.special = { r in r.step == "waiting time" ? HttpsAnswer(code: 500, body: "") : nil }
            #expect(await library.wait("GAME1") == nil)
            // The stream does not go elsewhere without a network, so the card does not promise it
            script.special = { r throws(XboxNoAnswer) in if chosen(r) { throw XboxNoAnswer(reason: "offline") } else { nil } }
            let offline = await library.running(), unknown = await library.wait("GAME1")
            #expect(offline == nil && unknown == nil)
            // A chosen server that answers without a number is not corrected by another one's
            script.special = { r in chosen(r) && r.step == "waiting time" ? FakeService.ok([:]) : nil }
            #expect(await library.wait("GAME1") == nil)
        }

        @Test func ratingsAndTimeToBeatOfTheOneGameThatIsLookedAt() async {
            script.entries = [MetadataCandidate(id: 7, name: "GAME GAME1", year: 2026), MetadataCandidate(id: 8, name: "Game GAME1 II", year: 2026)]
            let library = await shown()
            #expect(script.looked.isEmpty, "never for the catalogue")
            let expected = CloudFacts(critics: CloudScore(percent: 78, count: 9), players: CloudScore(percent: 81, count: 210), beatMinutes: 301)
            #expect(await library.facts("GAME1") == expected)
            #expect(script.looked == ["search Game GAME1", "details", "time"], "the ratings first, the time takes longer")
            #expect(await library.facts("GAME1") == expected)
            await quiet(library)
            #expect(script.looked.count == 3, "kept for a week")
            script.wall += 8 * 24 * 60 * 60_000
            script.sourceDown = true
            #expect(await library.facts("GAME1") == expected, "the old ones stay without an answer")
            await quiet(library)
            #expect(script.looked.count > 3)
            #expect(await library.facts("GAME99") == nil, "no such game")
            await library.forget()
            script.sourceDown = false
            await done(library) { $0.shown() }
            script.forget()
            _ = await library.facts("GAME1")
            #expect(script.looked.count == 3, "signing out forgot them")
        }

        @Test func theRatingsDoNotWaitForTheTimeToBeat() async {
            script.entries = [MetadataCandidate(id: 7, name: "Game GAME1", year: 2026)]
            script.timeWaits = true
            let library = await shown(), ratings = CloudFacts(critics: CloudScore(percent: 78, count: 9), players: CloudScore(percent: 81, count: 210))
            /// Asks for the facts and waits for the ratings alone.
            func asked() async -> (early: CloudFacts?, all: Task<CloudFacts?, Never>) {
                let (told, tells) = AsyncStream.makeStream(of: CloudFacts?.self)
                let all = Task { await library.facts("GAME1") { tells.yield($0) } }
                for await early in told { return (early, all) }
                return (nil, all)
            }
            let rested = await asked()
            #expect(rested.early == ratings)
            // Opened while the lookup of the game that was rested on still runs
            let opened = await asked()
            #expect(opened.early == ratings)
            script.timeWaits = false
            let first = await rested.all.value, second = await opened.all.value
            #expect(first?.beatMinutes == 301 && second?.beatMinutes == 301)
            #expect(script.looked == ["search Game GAME1", "details", "time"], "asked once")
        }

        @Test func theSourcesAreAskedByTheEnglishName() async {
            script.special = { r in r.step == "title names" && r.url.contains("language=en-US") ? FakeService.ok(["Products": ["GAME1": ["ProductTitle": "The Wild Hunt"]]]) : nil }
            script.entries = [MetadataCandidate(id: 7, name: "The Wild Hunt", year: 2026)]
            let library = await shown()
            #expect(await library.facts("GAME1") != nil)
            #expect(script.looked.first == "search The Wild Hunt")
            let asked = service.count("title names")
            _ = await library.facts("GAME1")
            await quiet(library)
            #expect(service.count("title names") == asked, "and only for a search")
        }

        @Test func withoutASureMatchNothingIsSaid() async {
            let library = await shown()
            #expect(await library.facts("GAME1") == nil, "no entry")
            script.entries = [MetadataCandidate(id: 7, name: "Game GAME2", year: 1994)]
            script.company = "Another House"
            #expect(await library.facts("GAME2") == nil, "one name, another studio and another year")
            script.entries = [MetadataCandidate(id: 7, name: "Game GAME3", year: 2026), MetadataCandidate(id: 8, name: "Game GAME3", year: 2025)]
            #expect(await library.facts("GAME3") == nil, "two of one name and about one year")
            script.entries = [MetadataCandidate(id: 7, name: "Game GAME4", year: 1994), MetadataCandidate(id: 8, name: "Game GAME4", year: 2026)]
            #expect(await library.facts("GAME4") != nil, "the year decides")
            silent()
        }

        @Test func theTimePlayedIsKeptPerAccountAndGame() async throws {
            let library = library()
            #expect(library.played("GAME1") == nil, "nobody is known yet")
            await done(library) { $0.shown() }
            let account = try #require(store.account, "learned with the library")
            #expect(!account.contains(Secrets.userID), "a hash, not the id")
            #expect(played.ofStream(.console(Secrets.consoleID), "GAME1") == nil, "a console's game is not known")
            let before = library.playedChanges, key = try #require(XboxPlayed.key(account, "GAME1"))
            played.add(90, key)
            played.add(30, key)
            played.add(0, key)
            #expect(library.played("GAME1")?.millis == 120_000 && library.played("GAME1")!.lastAt > 0 && library.playedChanges == before + 2)
            #expect(library.played("GAME2") == nil)
            store.account = "somebody-else"
            #expect(library.played("GAME1") == nil)
            store.account = account
            #expect(library.played("GAME1")?.millis == 120_000, "and back after signing in again")
            #expect(XboxPlayed.key(account, "") == nil)
        }

        // MARK: - Settings, languages, signing out

        @Test func picturesAreCountedAndDeletedAndComeAgain() async {
            let library = await shown()
            #expect(await library.picturesSize() == 4 * Int64(Self.jpeg.count))
            await library.deletePictures()
            #expect(await library.picturesSize() == 0)
            #expect(library.state.ahead == CloudAhead(kept: 0, total: 4))
            await done(library) { $0.shown() }
            #expect(library.state.ahead == CloudAhead(kept: 4, total: 4))
        }

        @Test func everyLanguageHasItsOwnLists() async {
            let library = await shown()
            script.games[0].name = "Hra"
            script.language = "en-US"
            await done(library) { $0.shown() }
            #expect(library.state.games.first?.name == "Hra")
            #expect(service.requests.last { $0.step == "title names" }?.url.contains("language=en-US") == true)
            script.language = "cs-CZ"
            await done(library) { $0.shown() }
            #expect(library.state.games.first?.name == "Game GAME1")
            #expect(XboxLiveLibrary.language(Locale(identifier: "cs_CZ")) == "cs-CZ" && XboxLiveLibrary.language(Locale(identifier: "de")) == "de")
        }

        @Test func signingOutDeletesTheListsAndNobodySignedInAsksNothing() async {
            let library = await shown()
            _ = await library.picture(await library.details("GAME1")!.wide!, .wide)
            await library.forget()
            #expect(library.state == CloudLibrary())
            #expect(Set(folder.files.map { $0.deletingLastPathComponent().lastPathComponent }) == ["cover"], "only the covers, which are everybody's")
            _ = tokens.signOut()
            service.forget()
            await done(library) { $0.shown() }
            await done(library) { $0.resume() }
            #expect(service.steps().isEmpty)
        }

        @Test func signingOutWaitsForNoPictureThatIsOnItsWay() async throws {
            let library = await shown()
            let asked = BlockingQueue<Int>()
            script.picture = { _ throws(XboxNoPicture) in
                asked.put(1)
                _ = BlockingQueue<Int>().poll(ms: 10_000)
                throw .unreached("stopped")
            }
            let picture = Task { await library.picture("https://store-images.s-microsoft.com/image/late.picture", .wide) }
            while asked.poll() == nil { try await Task.sleep(for: .milliseconds(1)) }
            let from = ContinuousClock.now
            await library.forget()
            #expect(await picture.value == nil)
            #expect(ContinuousClock.now - from < .seconds(3))
        }

        // MARK: - The files

        @Test func aDamagedFileIsNoLibraryAndAnOddIdNoFile() {
            let files = XboxLibraryStore(folder.url, lines.log)
            for text in [#"{"version":1,"market":"CZ","access":"ALLOWED","games":[{}]}"#, #"{"version":2}"#, "x"] {
                try? Data(text.utf8).write(to: folder.url.appending(path: "lists-cs-CZ.json"))
                #expect(files.read("cs-CZ") == nil && !lists)
            }
            files.write("cs-CZ", CloudDetails(id: "../../GAME1"))
            #expect(files.details("cs-CZ").isEmpty && files.details("cs-CZ", "../../GAME1") == nil)
            files.write("cs-CZ", CloudDetails(id: "GAME1"))
            try? Data("x".utf8).write(to: folder.url.appending(path: "details-cs-CZ/GAME1.json"))
            #expect(files.details("cs-CZ", "GAME1") == nil && files.details("cs-CZ").isEmpty)
            #expect(XboxLibraryStore.name("https://a.b/image/..").count == 64, "an address without a name of its own is hashed")
        }

        @Test func everyValueSurvivesTheDevice() {
            let game = CloudGame(id: "ABCD", target: XboxTarget(.cloudFree, "A TITLE"), name: "Name", playable: false, categories: ["A", "B"], touch: true, players: [.online])
            let library = CloudLibrary(access: .allowed, time: CloudTime(leftMinutes: 5, totalMinutes: 600, resets: .weekly, leftSeconds: 342, countedAt: 1_800_000_000), games: [game], recent: [CloudPlayed(id: "ABCD", at: nil)], new: ["ABCD"], checkedAt: 5)
            let files = XboxLibraryStore(folder.url, lines.log), kept = KeptLibrary(library: library, market: "CZ", namesAt: 7, account: "a")
            files.write("cs-CZ", kept)
            #expect(files.read("cs-CZ") == kept)
            let bare = CloudDetails(id: "ABCD")
            let full = CloudDetails(id: "EFGH", description: "d", summary: "s", publisher: "p", developer: "v", released: CloudDay(2024, 2, 29), rating: CloudRating(name: "PEGI 7", description: nil, age: 7, reasons: ["r"]),
                                    features: ["f"], wide: "w", screenshots: ["1"], trailers: [CloudTrailer(title: nil, stream: "s", poster: nil)], players: [.solo, .local])
            for record in [bare, full] {
                files.write("cs-CZ", record)
                #expect(files.details("cs-CZ", record.id)?.record == record)
            }
        }

        @Test func daysAndMomentsAreReadAsTheServicesWriteThem() {
            for text in ["2026-13-01", "2026-02-29", "2026-2-1", "2026-04-31", "x", "2026-00-10", "2026-01-00", "-026-01-01"] { #expect(CloudDay(text) == nil, "\(text)") }
            #expect(CloudDay("2024-02-29")?.description == "2024-02-29" && CloudDay("2000-02-29") != nil && CloudDay("1900-02-29") == nil)
            #expect(CloudDay("1970-01-01")?.sinceEpoch == 0 && CloudDay("1969-12-31")?.sinceEpoch == -1 && CloudDay("2000-03-01")?.sinceEpoch == 11_017)
            #expect(CloudDay(2026, 1, 2)! < CloudDay(2026, 2, 1)!)
            #expect(cloudMoment("1970-01-02T00:00:01.5000000Z")?.ms == 86_401_500)
            for text in ["2026-01-01", "2026-01-01T10:00:00", "2026-01-01T25:00:00Z", "2026-01-01T10:00Z"] { #expect(cloudMoment(text) == nil) }
        }

        @Test func aPlanIsNamedOnlyWhenItIsKnown() {
            let rows: [(Set<String>, String?)] = [(["GPULTIMATE", "XGPSTARTER"], "Game Pass Ultimate"), (["XGPSTANDARD"], "Game Pass Premium"), (["GPCORE"], "Game Pass Essential"), (["CALLISTO"], nil), ([], nil)]
            for (codes, name) in rows { #expect(XboxLiveLibrary.plan(codes) == name) }
        }

        @Test func theHoursOfThePlanAsTheServiceTellsThem() throws {
            func time(_ status: Int, _ body: Data) throws(XboxException) -> CloudTime? {
                script.time = (status, body)
                return try XboxPlayTime(tokens: tokens, log: lines.log, http: script).time("CZ")
            }
            // As on the owner's account, 2026-12-28
            #expect(try time(200, Self.playTime(left: 592 * 60, most: 36_000)) == CloudTime(leftMinutes: 592, totalMinutes: 600, resets: .monthly))
            #expect(try time(200, Self.playTime(left: 599, most: 600, counted: 77)) == CloudTime(leftMinutes: 9, totalMinutes: 10, resets: .monthly, leftSeconds: 599, countedAt: 77))
            #expect(try time(200, Self.playTime(left: 60, most: 0, resets: 2))?.resets == .daily)
            #expect(try time(200, Self.playTime(left: 60, most: 0, resets: 3))?.resets == .weekly)
            #expect(try time(200, Self.playTime(left: 60, most: 0, resets: 9)) == CloudTime(leftMinutes: 1, totalMinutes: nil))
            #expect(try time(200, Self.playTime(left: -1, most: -1, kind: XboxPlayTime.advertisements)) == nil, "games with advertisements and bought hours are not the plan's")
            #expect(try time(200, Self.playTime(left: 600, most: 600, kind: XboxPlayTime.bought)) == nil)
            #expect(try time(200, Self.playTime(left: -1, most: -1)) == CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true))
            #expect(try time(200, Data()) == nil, "an account without any")
            #expect(end { () throws(XboxException) in _ = try time(200, Data([0x0A, 9])) }?.failure == .unreadable)
            #expect(end { () throws(XboxException) in _ = try time(401, Data()) }?.failure == .refused)
            #expect(end { () throws(XboxException) in _ = try time(400, Data()) }?.status == 400, "asked for the USA as well")
            for broken in [[0x08], [0x0B], [0x00, 1], [0x0D, 1, 2], [0x09, 1]] as [[UInt8]] { #expect(XboxPlayTime.fields(Data(broken)) == nil) }
            #expect(XboxPlayTime.fields(Data([0x0D, 1, 2, 3, 4, 0x11, 1, 2, 3, 4, 5, 6, 7, 8]))?.count == 2)
            #expect(XboxPlayTime.fields(Data([0x08] + Array(repeating: 0xFF, count: 11))) == nil, "a number without an end")
        }

        private static func varint(_ value: Int64) -> Data {
            var rest = UInt64(bitPattern: value), out = Data()
            repeat {
                out.append(UInt8(rest & 0x7F) | (rest > 0x7F ? 0x80 : 0))
                rest >>= 7
            } while rest != 0
            return out
        }
        private static func inside(_ n: Int64, _ bytes: Data) -> Data { varint(n * 8 + 2) + varint(Int64(bytes.count)) + bytes }

        /// The answer with one time alone, in seconds.
        private static func playTime(left: Int64, most: Int64, kind: Int = XboxPlayTime.plan, resets: Int64 = 4, counted: Int64? = nil) -> Data {
            let numbers = ([16, left] + (counted.map { [24, $0] } ?? []) + [32, most, 40, resets]).map(varint).reduce(Data(), +)
            return inside(3, inside(1, Data(Secrets.userID.utf8)) + inside(2, inside(Int64(kind), numbers)))
        }

        @Test func theNetworksCostIsKnown() async {
            let network = XboxNetwork()
            _ = await network.isMetered()
            try? await Task.sleep(for: .milliseconds(50))
            #expect(await network.isMetered() == NetworkPath.isMetered())
        }
    }

    /// Which entry of the PC side's sources is a game of the cloud: the same one or none (XboxGameFactsTest.kt).
    @Suite struct GameFacts {
        private let record = CloudDetails(id: "GAME1", publisher: "Xbox Game Studios", developer: "Playground Games", released: CloudDay(2021, 11, 9))

        @Test func whatTheStoreAddsToANameIsNoPartOfIt() {
            for (name, title) in [
                ("Some Game (Xbox Series X|S)", "Some Game (Xbox Series X|S)"), ("Some Game for Xbox One", "Some Game"), ("Some Game - Xbox Series X|S Edition", "Some Game"),
                ("Some Game for Xbox One and Xbox Series X|S", "Some Game"), ("Some Game: Windows Edition", "Some Game"), ("Some Game for Windows 10", "Some Game"), ("Windows", "Windows"),
                ("Some Game® - Deluxe Edition", "Some Game®"), ("Some Game Digital Deluxe Edition", "Some Game"), ("Some Game: Definitive Edition", "Some Game: Definitive Edition"),
                ("The Xbox Story", "The Xbox Story"),
            ] { #expect(XboxGameFacts.title(name) == title) }
        }

        @Test func oneEntryIsTheGameOrNone() {
            func match(_ entries: (String, Int?)...) -> Int64? {
                XboxGameFacts.match("Forza", record, entries.enumerated().map { MetadataCandidate(id: Int64($0 + 1), name: $1.0, year: $1.1) })?.id
            }
            #expect(match(("FORZA", nil)) == 1)
            #expect(match(("Forza 2", 2021), ("Forza: Horizon", 2021)) == nil, "a sequel and a longer title are other games")
            #expect(match(("Forza Remastered", 2021), ("Forza", 1999)) == 2, "the same spelling")
            #expect(match(("Forza", 1999), ("Forza", 2022)) == 2, "the same year")
            #expect(match(("Forza", 2021), ("Forza", 2021)) == nil, "more than one is left")
            #expect(match(("Forza", 1999), ("Forza", nil)) == nil)
            #expect(XboxGameFacts.match("", record, []) == nil)
        }

        @Test func aNameAloneIsNotEnough() throws {
            func sure(_ company: String?, _ year: Int?, _ record: CloudDetails? = nil) throws -> Bool {
                XboxGameFacts.sure(try Library.entry(1, company), MetadataCandidate(id: 1, name: "Forza", year: year), record ?? self.record)
            }
            #expect(try sure("Playground Games Ltd.", nil), "the studio agrees, whatever it adds to its name")
            #expect(try sure("Turn 10 Studios", 2022), "so does the year")
            #expect(try !sure("Turn 10 Studios", 2005))
            #expect(try !sure(nil, nil))
            #expect(try !sure("Playground Games", 2021, CloudDetails(id: "GAME1")), "nothing to compare with")
        }
    }
}
#endif
