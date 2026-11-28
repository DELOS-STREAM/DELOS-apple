import Testing
@testable import DelosUI

@MainActor @Suite struct NetworkRouteWarningTests {
    @Test func noRouteRaisesAfterFiveSecondsAndClearsAfterTen() {
        var judge = NetworkRouteWarning()
        judge.update(.none, now: 0)
        judge.tick(now: 4.999)
        #expect(judge.problem == nil)
        judge.tick(now: 5)
        #expect(judge.problem == .noRoute)
        judge.update(.wifi, now: 6)
        judge.tick(now: 15.999)
        #expect(judge.problem == .noRoute)
        judge.tick(now: 16)
        #expect(judge.problem == nil)
    }
    @Test func twoWifiDropsWithinThirtySecondsWarnAndExpire() {
        var judge = NetworkRouteWarning()
        judge.update(.wifi, now: 0)
        judge.update(.other, now: 1)
        judge.update(.wifi, now: 2)
        judge.update(.other, now: 3)
        judge.update(.wifi, now: 4)
        judge.tick(now: 9)
        #expect(judge.problem == .unstableWifi)
        judge.tick(now: 31)
        judge.tick(now: 41)
        #expect(judge.problem == nil)
    }
    @Test func transientLossDoesNotWarn() {
        var judge = NetworkRouteWarning()
        judge.update(.none, now: 0)
        judge.update(.wifi, now: 4)
        judge.tick(now: 10)
        #expect(judge.problem == nil)
        judge.update(.cellular, now: 11)
        judge.tick(now: 16)
        #expect(judge.problem == .cellular)
    }
}
