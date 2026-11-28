import Foundation
import Testing
@testable import DelosPlayStation

struct RecoveryTests {
    private func picture(_ key: Bool, number: Int = 1) -> PSVideoAccessUnit {
        PSVideoAccessUnit(data: [0, 0, 1, key ? 0x65 : 0x41, 0x98], frameNumber: number,
                          isIDRFrame: key, adaptiveIndex: 0, recovered: false, receiveTimeUs: 0)
    }

    @Test func dropsDependentPicturesUntilKeyframe() {
        var recovery = PSVideoRecovery(hevc: false)
        var accepted: [Bool] = []
        for (key, number) in [(false, 1), (true, 2), (false, 3)] {
            accepted.append(recovery.accept(picture(key, number: number)) != nil)
        }
        recovery.requireKeyframe()
        for (key, number) in [(false, 4), (true, 5)] {
            accepted.append(recovery.accept(picture(key, number: number)) != nil)
        }
        #expect(accepted == [false, true, true, false, true])
        #expect(!recovery.needsKeyframe)
    }

    @Test func repeatsRequestsThenStopsOnKeyframe() {
        var recovery = PSVideoRecovery(hevc: false)
        let times: [UInt64] = [0, 249, 250, 500, 750, 1_000, 1_750]
        let asked = times.map { recovery.shouldRequest(nowMs: $0) }
        #expect(asked == [true, false, true, true, true, false, true])
        _ = recovery.accept(picture(true))
        let afterKeyframe = recovery.shouldRequest(nowMs: 10_000)
        #expect(!afterKeyframe)
        recovery.requireKeyframe()
        let afterReset = recovery.shouldRequest(nowMs: 10_000)
        #expect(afterReset)
    }

    @Test func watchdogBoundaries() {
        #expect(PSStreamWatchdog.decision(quietMs: 0) == .healthy)
        #expect(PSStreamWatchdog.decision(quietMs: 2_500) == .healthy)
        #expect(PSStreamWatchdog.decision(quietMs: 2_501) == .poor)
        #expect(PSStreamWatchdog.decision(quietMs: 10_000) == .poor)
        #expect(PSStreamWatchdog.decision(quietMs: 10_001) == .end)
        #expect(PSStreamWatchdog.decision(quietMs: 1) == .healthy)
    }

    @Test func connectStartTimesOut() async {
        let waiter = PSStreamStartWaiter()
        do {
            try await waiter.wait(on: DispatchQueue(label: "ps.test.timeout"), timeout: 0.01, start: {})
            Issue.record("Start should time out")
        } catch {
            #expect(String(describing: error).contains("timed out"))
        }
    }

    @Test func connectCancelledAndClosedResumeWaiterOnce() async {
        let waiter = PSStreamStartWaiter()
        let queue = DispatchQueue(label: "ps.test.cancel")
        do {
            try await waiter.wait(on: queue, timeout: 0.01) {
                waiter.finish(.failure(CancellationError()))
                waiter.finish(.success(()))
            }
            Issue.record("Cancelled start should fail")
        } catch { #expect(error is CancellationError) }
    }

    @Test func connectReadyInvalidatesItsTimeout() async throws {
        let waiter = PSStreamStartWaiter()
        let queue = DispatchQueue(label: "ps.test.ready")
        try await waiter.wait(on: queue, timeout: 0.01) { waiter.finish(.success(())) }
        // The old timeout must not finish a later wait on this same queue.
        try await waiter.wait(on: queue, timeout: 0.1) {
            queue.asyncAfter(deadline: .now() + 0.02) { waiter.finish(.success(())) }
        }
    }
}
