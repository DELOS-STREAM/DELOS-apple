#if DELOS_XBOX_CLOUD
@testable import DelosXbox
import Foundation
import Testing
@testable import DelosUI

/// The ways to play a game (`XboxCloudWaysTest.kt`): which are there, which can be pressed, where the focus begins, and how the rows stand.
@MainActor struct XboxCloudWaysTests {
    private let game = CloudGame(id: "GAME1", target: XboxTarget(.cloud, "T"), name: "Game", playable: true)
    private let account = XboxAccountState(signedIn: true)
    private static let starts: [CloudStart] = [.outside, .noHours, .offline, .other, .wait, .now, .unknown]

    private func console(_ id: String, _ status: XboxStatus = .on) -> XboxEntry { XboxEntry(console: XboxKept(id: id, given: "Console \(id)", type: "XboxSeriesX"), status: status, warnings: []) }
    private func ways(_ verdict: CloudStart, _ consoles: XboxEntry..., installed: [String: Set<String>] = [:], account: XboxAccountState? = nil) -> [CloudWay]? {
        CloudWay.of(game, verdict, consoles, account ?? self.account, installed)
    }
    private func first(_ ways: [CloudWay]?, last: String? = nil) -> String { CloudWay.first(ways!) { $0.id == last }.id }

    @Test func withoutAConsoleThereIsNothingToChoose() { for verdict in Self.starts { #expect(ways(verdict) == nil) } }

    @Test func theCloudComesFirstThenEachConsoleInItsOrder() {
        #expect(ways(.now, console("b"), console("a"))!.map(\.id) == [CloudWay.cloud, "b", "a"])
    }

    @Test func onlyTheConsolesOwnAnswerSaysThatTheGameIsNotThere() {
        func downloads(_ installed: [String: Set<String>]) -> Bool { ways(.now, console("a"), installed: installed)![1].download }
        #expect(!downloads([:]), "no answer yet, or none to be had")
        #expect(!downloads(["another": []]))
        #expect(downloads(["a": ["GAME2"]]))
        #expect(!downloads(["a": ["GAME1"]]))
    }

    @Test func theCloudIsClosedOnlyWhereItCannotStartTheGame() {
        #expect(Self.starts.filter { !ways($0, console("a"))![0].open } == [.outside, .noHours])
    }

    @Test func thereIsAlwaysAWayToPress() {
        for verdict in Self.starts {
            for status in [XboxStatus.on, .asleep, .off, .unreachable, .unknown] {
                for state in [account, XboxAccountState(signedIn: false, failure: .signedOut)] {
                    let ways = ways(verdict, console("a", status), account: state)!
                    #expect(ways.first { $0.id == first(ways) }!.open, "\(verdict), \(status)")
                }
            }
        }
    }

    @Test func theFocusBeginsOnWhatWasUsedLastElseOnTheCloudElseOnAConsoleThatGoes() {
        func two(_ verdict: CloudStart) -> [CloudWay]? { ways(verdict, console("off", .off), console("on")) }
        #expect(first(two(.now)) == CloudWay.cloud)
        #expect(first(two(.now), last: "on") == "on")
        #expect(first(two(.noHours), last: CloudWay.cloud) == "on", "the hours are gone")
        #expect(first(two(.wait), last: "sold") == CloudWay.cloud, "a console that is no longer there")
        #expect(first(ways(.outside, console("off", .off))) == "off", "nothing goes for sure: the page of what is wrong")
    }

    @Test func theWayUsedLastIsKeptPerGameWithoutTheConsolesID() {
        let suite = "xbox-ways-tests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = CloudWayMemory(defaults: defaults), both = ways(.now, console("SECRET-ID"))!
        #expect(!memory.last(game, both[0]))
        memory.use(game, both[1])
        #expect(memory.last(game, both[1]) && !memory.last(game, both[0]))
        #expect(!memory.last(CloudGame(id: "GAME2", target: game.target, name: "", playable: true), both[1]))
        #expect(!(defaults.persistentDomain(forName: suite) ?? [:]).values.contains { "\($0)".contains("SECRET") })
    }

    @Test func theRowsTakeTheFirstFormThatFits() {
        func fit(_ side: Bool, _ line: Bool, _ tall: Double) -> CloudWaysFit { .of(fits: { $0 ? line : side }, height: { $0.low ? tall / 2 : tall }, room: 800) }
        #expect(fit(true, true, 500) == CloudWaysFit(stack: false, low: false))
        #expect(fit(false, true, 500) == CloudWaysFit(stack: true, low: false))
        #expect(fit(true, true, 900) == CloudWaysFit(stack: false, low: true), "too high: one line for a fact")
        #expect(fit(true, false, 900) == CloudWaysFit(stack: true, low: true))
    }

    @Test func aRowHoldsItsTextsAndNeverGetsLowerThanThePrototypes() {
        for low in [false, true] {
            for stack in [false, true] {
                for size in [1, 1.3, 1.8] {
                    let (label, first, second) = (35 * size, 31 * size, 30 * size), fit = CloudWaysFit(stack: stack, low: low), facts = low ? first : first + 4 + second
                    let row = fit.row(label, first, second)
                    #expect(row >= (low ? 76 : 108) && row >= (low ? 16 : 28) + (stack ? label + 4 + facts : max(label, facts)))
                }
            }
        }
    }

    @Test func theButtonsOfGameInfoStandBesideEachOtherWhileTheyFit() {
        #expect(WaysForm.of([400, 400], [300, 200], 860) == .row)
        #expect(WaysForm.of([400, 400], [300, 200], 800) == .beside)
        #expect(WaysForm.of([400, 400], [300, 200], 700) == .under)
        #expect(WaysForm.of([300, 300], [420, 300], 780) == .beside, "a fact wider than its button counts")
    }

    @Test func aConsoleWithoutAnAnswerNeverSaysDownload() {
        let way = ways(.now, console("a"))![1]
        #expect(WayText(way, account, .now, nil, nil).title == L("xbox_way_console"))
        #expect(WayText(way.turned, account, .now, nil, nil).title == L("xbox_way_get"))
    }
}
#endif
