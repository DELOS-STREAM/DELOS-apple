#if DELOS_XBOX
import DelosData
import Foundation
import Testing
@testable import DelosXbox

/// Records of one test in a file, gone with it; ``again``: as the next run of the app reads them.
final class TestRecords {
    let folder = URL.temporaryDirectory.appending(path: "delos-records-\(UUID().uuidString)", directoryHint: .isDirectory)
    var file: URL { folder.appending(path: "a.json") }
    var again: XboxRecords { XboxRecords(.file(file)) }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// Preferences of one test, gone with it.
final class TestPrefs {
    let name = "delos-xbox-test-\(UUID().uuidString)"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: name)! }
    deinit { defaults.removePersistentDomain(forName: name) }
}

extension XboxTests {
    /// The consoles on the start screen: what is kept, what the service says of them, and what the side shows (XboxConsolesTest.kt).
    @MainActor @Suite struct Consoles {
        private let kept = TestRecords()

        private func console(_ id: String, _ power: String = "On", name: String? = nil, type: String = "XboxSeriesX", away: Bool = false, wireless: Bool = false) -> XboxConsole {
            XboxConsole(id: id, name: name ?? id, type: type, power: power, awayWarning: away, wirelessWarning: wireless)
        }
        private func names(_ store: XboxConsoleStore? = nil) -> [String] { (store ?? XboxConsoleStore(kept.again)).consoles.map(\.name) }

        @Test func theChosenConsolesSurviveARestartInTheirOrder() {
            let store = XboxConsoleStore(kept.again)
            #expect(names(store).isEmpty)
            store.add(console("b"))
            store.add(console("a", type: "XboxOneX"))
            store.add(console("b", name: "again"))
            #expect(names() == ["b", "a"] && XboxConsoleStore(kept.again).consoles.last?.type == "XboxOneX")
            try? Data(#"{"consoles":[{"id":1"#.utf8).write(to: kept.file)
            #expect(names().isEmpty, "a damaged list is none")
        }

        @Test func removingCanBeUndoneAtItsPlace() {
            let store = XboxConsoleStore(kept.again)
            for id in ["a", "b", "c"] { store.add(console(id)) }
            let undo = store.remove("b")
            #expect(names(store) == ["a", "c"])
            undo()
            undo()
            #expect(names() == ["a", "b", "c"])
            store.remove("unknown")()
            #expect(store.consoles.count == 3)
            // Undone after another one went: at the end of what is left
            let last = store.remove("c")
            store.remove("a")
            last()
            #expect(names(store) == ["b", "c"])
        }

        @Test func clearingIsUndoneOnlyWhileNothingElseIsThere() {
            let store = XboxConsoleStore(kept.again)
            store.add(console("a"))
            store.clear()()
            #expect(names(store) == ["a"])
            let undo = store.clear()
            store.add(console("z"))
            undo()
            #expect(names(store) == ["z"])
        }

        @Test func aConsoleRenamedOnItselfGetsItsNewName() {
            let store = XboxConsoleStore(kept.again)
            store.add(console("a", name: "Old"))
            store.add(console("b"))
            store.update([console("a", name: "New"), console("other")])
            #expect(names() == ["New", "b"])
        }

        @Test func thePlayersOwnNameStaysWhateverTheServiceSays() {
            let store = XboxConsoleStore(kept.again)
            store.add(console("a", name: "Theirs"))
            store.add(console("b"))
            store.rename("a", to: "  Attic  ")
            store.rename("unknown", to: "x")
            #expect(names(store) == ["Attic", "b"])
            // A new list, one with another name of Microsoft's, a second press on it in the account's list and a restart
            store.update([console("a", name: "Theirs"), console("b")])
            store.update([console("a", name: "Renamed there"), console("b")])
            store.add(console("a", name: "Renamed there"))
            #expect(names() == ["Attic", "b"])
            // Empty: Microsoft's own again, the newest one
            XboxConsoleStore(kept.again).rename("a", to: "   ")
            #expect(names() == ["Renamed there", "b"])
        }

        @Test func aNameThatWasNotChangedGoesOnFollowingTheConsole() {
            let store = XboxConsoleStore(kept.again)
            store.add(console("a", name: "Theirs"))
            store.rename("a", to: "Theirs")
            store.update([console("a", name: "New")])
            #expect(names(store) == ["New"])
        }

        @Test func theOwnNameGoesWithTheConsoleAndComesBackWithIt() throws {
            func written() throws -> Bool { String(decoding: try Data(contentsOf: kept.file), as: UTF8.self).contains("Attic") }
            let store = XboxConsoleStore(kept.again)
            store.belongTo("me")
            store.add(console("a"))
            store.rename("a", to: "Attic")
            store.remove("a")()
            #expect(names(store) == ["Attic"])
            store.clear()()
            #expect(names(store) == ["Attic"], "the sign-out was undone")
            store.belongTo("me")
            #expect(try names(store) == ["Attic"] && written(), "the same account signs in again")
            store.clear()
            #expect(try !written(), "nothing of it is left")
            store.belongTo("me")
            store.add(console("a"))
            store.rename("a", to: "Attic")
            store.belongTo("other")
            #expect(try !written())
            store.add(console("a"))
            #expect(names(store) == ["a"])
        }

        @Test func theAccountsListNamesAKnownConsoleAsThePlayerDoes() {
            let kept = [XboxKept(id: "a", given: "Theirs", type: "XboxSeriesX", own: "Attic"), XboxKept(id: "b", given: "b", type: "XboxSeriesX")]
            #expect([console("a", name: "Theirs"), console("b"), console("new")].map { $0.named(kept).name } == ["Attic", "b", "new"])
        }

        @Test func anotherAccountsConsolesLeaveTheStartScreen() {
            let store = XboxConsoleStore(kept.again)
            store.add(console("a"))
            store.belongTo(nil)
            store.belongTo("one")
            store.belongTo("one")
            #expect(names(store) == ["a"], "whose they were was not known")
            store.belongTo("two")
            #expect(names().isEmpty)
        }

        @Test func everyStateAndModelOfTheServiceHasItsMeaning() {
            for (power, status) in [("On", XboxStatus.on), ("ConnectedStandby", .asleep), ("Off", .off), ("Unknown", .unknown), ("Updating", .unknown)] { #expect(XboxStatus.of(power) == status) }
            for (type, name) in [("XboxSeriesX", "XBOX Series X"), ("XboxSeriesS", "XBOX Series S"), ("XboxOneX", "XBOX One X"), ("XboxOneS", "XBOX One S"), ("XboxOne", "XBOX One"), ("Next", "XBOX")] {
                #expect(xboxModel(type) == name)
            }
        }

        private func keep(_ ids: String...) -> [XboxKept] { ids.map { XboxKept(id: $0, given: $0, type: "XboxSeriesS") } }

        @Test func theListAndAFailedStartDecideWhatAKeptConsoleShows() {
            let kept = keep("a", "b", "c")
            #expect(xboxEntries(kept, listed: nil, unreachable: []).map(\.status) == [.unknown, .unknown, .unknown])
            let listed = [console("a", wireless: true), console("b", "ConnectedStandby", away: true, wireless: true), console("new")]
            let entries = xboxEntries(kept, listed: listed, unreachable: [])
            // One the account does not list any more is not reachable, and the ones nobody chose stay out
            #expect(entries.map(\.status) == [.on, .asleep, .unreachable])
            #expect(entries.map(\.warnings) == [[.wireless], [.wireless, .away], []])
            #expect([entries[0].id, entries[0].name, entries[0].model] == ["a", "a", "XBOX Series S"])
            #expect(xboxEntries(kept, listed: listed, unreachable: ["a"])[0].status == .unreachable)
        }

        @Test func theSideShowsSetupLoadingOrTheConsoles() {
            func phase(_ state: XboxAccountState, _ kept: [XboxKept]) -> XboxStartContent.Phase { XboxStartContent(state, kept: kept, cloud: false).phase }
            #expect(phase(XboxAccountState(), []) == .loading)
            #expect(phase(XboxAccountState(), keep("a")) == .ready, "known consoles are there at once")
            #expect(phase(XboxAccountState(signedIn: false), keep("a")) == .setup)
            #expect(phase(XboxAccountState(signedIn: true, loading: true), []) == .loading)
            #expect(phase(XboxAccountState(signedIn: true, loading: true, listed: []), []) == .ready, "a second request does not empty the side")
            #expect(phase(XboxAccountState(signedIn: true, failure: .noNetwork), []) == .ready, "a failed one neither")
            #expect(XboxStartContent(XboxAccountState(signedIn: false), kept: keep("a"), cloud: false).consoles.isEmpty)
        }

        @Test func aSignInThatMicrosoftEndedKeepsTheConsoles() {
            let ended = XboxAccountState(signedIn: false, failure: .signedOut)
            let content = XboxStartContent(ended, kept: keep("a"), cloud: false)
            #expect(content.phase == .ready && content.consoles.map(\.status) == [.unknown])
            #expect(XboxStartContent(ended, kept: [], cloud: false).phase == .setup, "nothing to keep")
        }

        @Test func theCloudIsNeverOneOfTheConsoles() {
            for cloud in [false, true] {
                let content = XboxStartContent(XboxAccountState(signedIn: true), kept: keep("a"), cloud: cloud)
                #expect(content.cloud == cloud && content.consoles.map(\.id) == ["a"])
            }
        }

        @Test func nothingPersonalIsInWhatMayBeLogged() {
            #expect("\(XboxKept(id: Secrets.consoleID, given: Secrets.consoleName, type: "XboxOne"))" == "XboxOne")
            #expect("\(XboxKept(id: Secrets.consoleID, given: "x", type: "XboxOne", own: Secrets.consoleName))" == "XboxOne")
            #expect(Secrets.found(in: "\(console(Secrets.consoleID, name: Secrets.consoleName)) \(XboxTarget.console(Secrets.consoleID))").isEmpty)
        }
    }

    /// The command that puts a console to sleep, against the scripted service: what is sent, and what each answer means (XboxCommandsTest.kt).
    @Suite struct Commands {
        private let clock = FakeClock()
        private let service: FakeService
        private let lines = Lines()
        init() { service = FakeService(clock) }

        /// Every answer in order, the last one again and again; nil: no network.
        private func turnOff(_ answers: HttpsAnswer?...) -> XboxException? {
            service.override = { _, _ in nil }
            let tokens = XboxTokens(service, clock, FakeStore(Secrets.refresh), lines.log)
            service.forget()
            service.override = { r, before throws(XboxNoAnswer) in
                if r.step != XboxCommands.turnOffStep { return nil }
                guard let answer = answers[min(before, answers.count - 1)] else { throw XboxNoAnswer(reason: "offline") }
                return answer
            }
            defer { #expect(Secrets.found(in: lines.text).isEmpty) }
            return end { () throws(XboxException) in try XboxCommands(http: service, tokens: tokens, log: lines.log, uuid: { "command-1" }).turnOff(Secrets.consoleID) }
        }

        @Test func theCommandNamesTheConsoleAndTheAnswerIsLoggedWithoutNames() {
            let answer: JsonObject = ["status": ["errorCode": "OK", "errorMessage": .text("done for \(Secrets.gamertag) now")], "opId": .text(Secrets.session), "uiText": .null,
                                      "destination": ["id": .text(Secrets.consoleID), "name": "Livingroom", "powerState": "On"]]
            #expect(turnOff(FakeService.ok(answer)) == nil)
            #expect(!lines.text.contains("Livingroom"))
            let request = service.requests.last!
            #expect(request.method == "POST" && request.url == "https://xccs.xboxlive.com/commands")
            #expect(request.headers["Authorization"] == "XBL3.0 x=\(Secrets.hash);\(Secrets.xsts)")
            let body = parseObject(request.body!)!
            #expect(["destination", "type", "command", "sessionId", "linkedXboxId"].map(body.text) == ["Xbox", "Power", "TurnOff", "command-1", Secrets.consoleID])
            #expect(lines.all.contains { $0.hasPrefix("turn off: HTTP 200 ") && $0.contains("status {errorCode OK, errorMessage (text)}") })
        }

        private func commands(_ answer: HttpsAnswer) -> XboxCommands {
            let tokens = XboxTokens(service, clock, FakeStore(Secrets.refresh), lines.log)
            service.override = { r, _ in [XboxCommands.openStep, XboxCommands.installedStep].contains(r.step) ? answer : nil }
            return XboxCommands(http: service, tokens: tokens, log: lines.log, uuid: { "command-1" })
        }

        @Test func aGameNobodyWaitsForAnyMoreIsNotOpened() throws {
            let commands = commands(HttpsAnswer(code: 200, body: #"{"status":{"errorCode":"OK"},"opId":"op-1"}"#))
            #expect(end { () throws(XboxException) in _ = try commands.open(Secrets.consoleID, "9NGAME1") { false } }?.failure == .cancelled)
            #expect(service.count(XboxCommands.openStep) == 0)
            #expect(try commands.open(Secrets.consoleID, "9NGAME1") == "op-1")
            let body = parseObject(service.requests.last!.body!)!
            #expect(["type", "command"].map(body.text) == ["Shell", "ActivateApplicationWithOneStoreProductId"])
            #expect(body.children("parameters").map { $0.text("oneStoreProductId") } == ["9NGAME1"])
            #expect(!lines.text.contains("9NGAME1"))
        }

        #if DELOS_XBOX_CLOUD
        /// As the owner's console answered: add-ons and apps have ids too, isGame is nowhere.
        @Test func theGamesOfAConsoleAreThoseOfTheTypeGame() throws {
            let commands = commands(HttpsAnswer(code: 200, body: #"{"status":{"errorCode":"OK"},"result":[{"oneStoreProductId":"9ngame1","name":"Forza","contentType":"Game"},{"oneStoreProductId":"9NADDON","name":"Forza cars","contentType":"Dlc"},{"oneStoreProductId":"9NAPP","name":"Player","contentType":"App"},{"name":"A disc","contentType":"Game"}]}"#))
            #expect(try commands.games(Secrets.consoleID) == ["9NGAME1"])
            #expect(service.requests.last?.url == "https://xccs.xboxlive.com/lists/installedApps?deviceId=\(Secrets.consoleID)")
            #expect(lines.all.contains("installed list: 4 entries, 1 games"))
            #expect(!lines.text.contains("Forza") && !lines.text.uppercased().contains("9NGAME1"))
            let silent = self.commands(HttpsAnswer(code: 200, body: ""))
            #expect(end { () throws(XboxException) in _ = try silent.games(Secrets.consoleID) }?.failure == .unreadable, "no list is not an empty console")
        }
        #endif

        @Test func aRefusalSaysItsStatusAndCode() {
            #expect(turnOff(FakeService.error(403, "RemoteManagementDisabled")) == XboxException(.refused, "turn off", 403, "RemoteManagementDisabled"))
            #expect(service.count(XboxCommands.turnOffStep) == 1, "a refusal is not asked twice")
            #expect(turnOff(FakeService.ok(["status": ["errorCode": "XboxNotFound"]])) == XboxException(.refused, "turn off", 200, "XboxNotFound"), "taken as a request, refused as a command")
        }

        @Test func withoutANetworkTheConsoleStaysOn() {
            #expect(turnOff(nil)?.failure == .noNetwork)
            #expect(turnOff(HttpsAnswer(code: 503, body: ""))?.failure == .serviceDown)
        }

        @Test func anExpiredTokenIsRenewedOnce() {
            #expect(turnOff(HttpsAnswer(code: 401, body: ""), HttpsAnswer(code: 202, body: "")) == nil)
            #expect(service.count(XboxCommands.turnOffStep) == 2 && service.count("token renewal") == 2, "one for the chain, one after the refusal")
            let refused = turnOff(HttpsAnswer(code: 401, body: ""))
            #expect(refused?.failure == .refused && refused?.status == 401)
            #expect(service.count(XboxCommands.turnOffStep) == 2, "and not for ever")
        }
    }

    #if DELOS_XBOX_CLOUD
    /// What is installed on the consoles: asked for when a card opens, never taken for "not installed" without an answer (XboxConsoleGamesTest.kt).
    @MainActor @Suite struct ConsoleGames {
        private let clock = FakeClock()
        private let asked = Box<[String]>([])
        private let answer = Box<Set<String>?>(["9NGAME1"])
        private let games: XboxLiveConsoleGames

        init() {
            games = XboxLiveConsoleGames(clock, XboxLog { _ in }) { [asked, answer] id throws(XboxException) in
                asked.value += [id]
                guard let answer = answer.value else { throw XboxException(.noNetwork, "installed list") }
                return answer
            }
        }
        private func look(_ consoles: String...) async { games.look(consoles); await games.settled() }
        private func installed(_ product: String, _ console: String = "A") -> XboxInstalled { games.installed.on(console, product) }

        @Test func anAnswerSaysYesOrNoAndHoldsForAMinute() async throws {
            #expect(installed("9NGAME1") == .unknown)
            await look("A")
            #expect(["9NGAME1", "9ngame1", "9NOTHER"].map { installed($0) } == [.yes, .yes, .no])
            #expect(installed("9NGAME1", "B") == .unknown, "another console was not asked")
            await look("A", "B")
            #expect(asked.value == ["A", "B"])
            try clock.sleep(XboxLiveConsoleGames.freshMs)
            answer.value = ["9NOTHER"]
            await look("A")
            #expect(["9NGAME1", "9NOTHER"].map { installed($0) } == [.no, .yes])
        }

        @Test func aConsoleThatDoesNotAnswerIsNotKnownAndAskedAgain() async throws {
            await look("A")
            try clock.sleep(XboxLiveConsoleGames.freshMs)
            answer.value = nil
            await look("A")
            #expect(installed("9NGAME1") == .unknown, "not the old answer, and no 'not installed'")
            answer.value = []
            await look("A")
            #expect(asked.value.count == 3 && installed("9NGAME1") == .no, "at once at the next look")
            games.forget()
            #expect(games.installed.isEmpty)
            await look("A")
            #expect(asked.value.count == 4, "another account starts anew")
        }
    }
    #endif

    /// The stream's settings (XboxPrefsTest.kt); the rows of the settings are the interface's.
    @Suite struct Prefs {
        private let kept = TestPrefs()
        private var prefs: UserDefaults { XboxPrefs.prepared(kept.defaults) }

        @Test func aNewFileHoldsWhatAConsoleStreams() {
            let prefs = prefs
            #expect([XboxPrefs.size, "list_resolution", "list_fps", "video_format"].map { prefs.string(forKey: $0) } == ["auto", "2560x1440", "60", "neverh265"])
            #expect(!prefs.bool(forKey: "checkbox_enable_hdr") && prefs.string(forKey: "list_device_vibration") == "fallback")
            var expected = XboxStreamSettings(bitsPerSecond: 30_000_000)
            expected.automaticBitrate = true
            #expect(XboxStreamSettings.of(prefs, metered: false) == expected, "nothing is asked of the console, and the bitrate follows the network")
        }

        @Test func everyStreamSettingReachesTheStream() {
            let prefs = prefs
            XboxPrefs.setSize(prefs, "1440")
            #expect(prefs.string(forKey: "list_resolution") == "2560x1440")
            #expect(XboxStreamSettings.of(prefs, metered: false).picture == XboxWantedPicture(width: 2560, height: 1440, framesPerSecond: 60, alias: "1440"))
            XboxPrefs.setSize(prefs, "720")
            prefs.set("30", forKey: "list_fps")
            prefs.set(false, forKey: "ps_auto_bitrate")
            prefs.set(25_000, forKey: "seekbar_bitrate_kbps")
            prefs.set(false, forKey: "ps_visible_loss")
            prefs.set(true, forKey: "ps_keyframe_on_loss")
            var expected = XboxStreamSettings(bitsPerSecond: 25_000_000)
            (expected.visibleLossOnly, expected.keyframeAtGap) = (false, true)
            expected.picture = XboxWantedPicture(width: 1280, height: 720, framesPerSecond: 30, alias: "720HQ")
            #expect(XboxStreamSettings.of(prefs, metered: false) == expected)
            prefs.set(true, forKey: "ps_auto_bitrate")
            #expect(XboxStreamSettings.of(prefs, metered: false).bitsPerSecond == 10_000_000, "automatic goes no higher than the size needs")
            XboxPrefs.setSize(prefs, "auto")
            #expect(XboxStreamSettings.of(prefs, metered: false).picture?.alias == "Auto", "only the rate is limited")
        }

        @Test func theHighQualityTierIsAskedForAndTheBitratesZonesEndWhereTheTiersDo() {
            #expect(XboxPrefs.sizes.map(XboxQuality.tier) == ["Auto", "720HQ", "1080HQ", "1440"])
            #expect([720, 1080, 1440].map(XboxPrefs.sureKbps) == [5_000, 12_000, 20_000])
            #expect([720, 1080, 1440].map(XboxPrefs.reportedKbps) == [8_000, 18_000, 30_000])
            #expect(XboxPrefs.sizes.dropFirst().allSatisfy { XboxPrefs.reportedKbps(Int($0)!) <= XboxPrefs.autoCeilingKbps($0) }, "what is sure is never above what is automatic")
        }

        @Test func aTierUnderTestIsLimitedByNothingElse() {
            let prefs = prefs
            XboxPrefs.setSize(prefs, "720")
            XboxQuality.trial = "1080"
            defer { XboxQuality.trial = nil }
            let tried = XboxQuality.tried(.of(prefs, metered: false))
            #expect(tried.picture == XboxWantedPicture(width: 1920, height: 1080, framesPerSecond: 60, alias: "1080") && tried.bitsPerSecond == 30_000_000 && !tried.automaticBitrate)
            let own = XboxStreamSettings.of(prefs, metered: true)
            #expect(XboxQuality.tried(own, metered: true).bitsPerSecond == own.bitsPerSecond, "a metered network keeps its limit")
            XboxQuality.trial = nil
            #expect(XboxQuality.tried(.of(prefs, metered: false)).picture?.alias == "720HQ")
        }

        @Test func theLogSaysOnceWhatBecameOfATier() {
            let lines = Lines(), asked = XboxWantedPicture(width: 1920, height: 1080, framesPerSecond: 60, alias: "1080HQ")
            var watch = XboxQualityWatch(nil, lines.log)
            _ = watch.second(nil)
            watch.ask(asked)
            for _ in 0..<20 { #expect(watch.second(XboxPicture(width: 1280, height: 720)) == nil) }
            #expect(lines.all == ["quality: asked for 1080HQ, a smaller picture came: 1280 × 720, 10 s after the request"])
            #expect(XboxQuality.outcome(asked, nil).hasSuffix("no picture came"))
            #expect(XboxQuality.outcome(asked, XboxPicture(width: 2560, height: 1440)).contains("a larger picture came"))
            #expect(XboxQuality.outcome(asked, XboxPicture(width: 1920, height: 1080)).hasSuffix("1920 × 1080 came"))
        }

        @Test func anOlderFileLearnsWhatTheConsoleSendsAndLosesAPacingItCannotHave() {
            let prefs = prefs
            prefs.set("1920x1080", forKey: "list_resolution")
            prefs.set("phase-lock", forKey: "frame_pacing")
            let read = self.prefs
            #expect(read.string(forKey: "list_resolution") == "2560x1440" && read.object(forKey: "frame_pacing") == nil)
            prefs.set("balanced", forKey: "frame_pacing")
            #expect(self.prefs.string(forKey: "frame_pacing") == "balanced")
        }

        @Test func theSizeAskedForNeverGoesOverTheDecodersAndKeepsThePlayers() {
            let prefs = prefs
            func within(_ size: String, _ height: Int) -> String { XboxPrefs.setSize(prefs, size); return XboxPrefs.sizeWithin(prefs, height) }
            #expect([1440, 1080, 900, 360].map { within("auto", $0) } == ["auto", "1080", "720", "720"])
            #expect([1440, 1080, 720].map { within("1080", $0) } == ["1080", "1080", "720"])
        }

        @Test func aMeteredNetworkHasItsOwnBitrate() {
            let prefs = prefs
            func bitrate(_ metered: Bool) -> [Int] { let s = XboxStreamSettings.of(prefs, metered: metered); return [s.bitsPerSecond, s.automaticBitrate ? 1 : 0] }
            prefs.set(false, forKey: "ps_auto_bitrate")
            prefs.set(45_000, forKey: "seekbar_bitrate_kbps")
            prefs.set(7_000, forKey: "ps_metered_bitrate")
            #expect(bitrate(true) == [7_000_000, 1])
            prefs.set(false, forKey: "ps_metered_auto_bitrate")
            #expect(bitrate(true) == [7_000_000, 0])
            #expect(bitrate(false) == [30_000_000, 0], "an older file has more than any XBOX sends")
        }

        @Test func theAudioBufferKeepsItsTimeWhateverAFrameLasts() {
            let prefs = prefs
            func buffer(_ depth: String, _ frame: Int, _ internet: Bool = false) -> [Int] {
                prefs.set(depth, forKey: "ps_audio_buffer")
                let buffer = XboxPrefs.audioBuffer(prefs, frameMs: frame, internet: internet)
                return [buffer.initial, buffer.maximum]
            }
            #expect(["low", "normal", "high"].map { buffer($0, 20) } == [[1, 6], [2, 6], [3, 6]], "room for a stall of 80 ms and the frame after it")
            #expect(buffer("high", 10) == [6, 12])
            #expect(["low", "normal", "high"].map { buffer($0, 20, true) } == [[2, 6], [2, 6], [4, 7]], "the way to the cloud is less even")
        }
    }
}
#endif
