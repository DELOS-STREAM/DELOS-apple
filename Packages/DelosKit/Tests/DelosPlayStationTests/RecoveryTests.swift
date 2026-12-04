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

    private func bits(_ fields: [(Int, Int)]) -> [UInt8] {
        var data: [UInt8] = []
        var position = 0
        for (value, count) in fields {
            for shift in (0..<count).reversed() {
                if position % 8 == 0 { data.append(0) }
                data[position / 8] |= UInt8((value >> shift) & 1) << (7 - position % 8)
                position += 1
            }
        }
        return data
    }

    private func hevcRecovery(held: Bool = true) -> PSVideoRecovery {
        let sps = bits([(0, 4), (0, 3), (1, 1), (0, 32), (0, 32), (0, 32),
                        (1, 1), (1, 1), (2, 3), (2, 3), (0, 1), (1, 1), (1, 1),
                        (1, 1), (0, 1), (1, 1), (1, 1), (1, 1),
                        (1, 1), (1, 1), (1, 1), (1, 1), (1, 1), (1, 1),
                        (0, 1), (0, 1), (0, 1), (0, 1), (1, 1), (0, 1)])
        var recovery = PSVideoRecovery(hevc: true)
        recovery.parameterSets([0, 0, 1, 66, 1] + PSHEVCReferences.escape(sps) + [0, 0, 1, 68, 1, 0xC0])
        if held { _ = recovery.accept(hevcIntra(1), nowMs: 0) }
        return recovery
    }

    private func hevcIntra(_ number: Int) -> PSVideoAccessUnit {
        PSVideoAccessUnit(data: [0, 0, 1, 38, 1] + bits([(1, 1), (0, 1), (1, 1), (3, 3)]),
                          frameNumber: number, isIDRFrame: true, adaptiveIndex: 0, recovered: false, receiveTimeUs: 0)
    }

    private func hevcP(_ number: Int) -> PSVideoAccessUnit {
        // Picture n lists n-1 (used) and n-2 (held fallback).
        PSVideoAccessUnit(data: [0, 0, 1, 2, 1] + bits([(1, 1), (1, 1), (2, 3), (number & 15, 4),
                                                      (0, 1), (3, 3), (1, 1),
                                                      (1, 1), (1, 1), (1, 1), (0, 1)]),
                          frameNumber: number, isIDRFrame: false, adaptiveIndex: 0, recovered: false, receiveTimeUs: 0)
    }

    @Test func lossBridgesHeldHEVCReferenceAndKeepsRequesting() {
        var recovery = hevcRecovery()
        recovery.lost(nowMs: 10)
        #expect(recovery.isBridging)
        let firstRequest = recovery.shouldRequest(nowMs: 10)
        #expect(firstRequest)
        let original = hevcP(3)
        let accepted = recovery.accept(original, nowMs: 20)
        #expect(accepted?.data != original.data)
        #expect(accepted?.referenceRewritten == true)
        #expect(!recovery.needsKeyframe)
        #expect(recovery.accept(hevcP(4), nowMs: 30) != nil)
        let repeatedRequest = recovery.shouldRequest(nowMs: 260)
        #expect(repeatedRequest)
        _ = recovery.accept(hevcIntra(5), nowMs: 270)
        #expect(!recovery.isBridging)
        let requestAfterKeyframe = recovery.shouldRequest(nowMs: 520)
        #expect(!requestAfterKeyframe)
    }

    @Test func lossWithoutHeldReferenceWaits() {
        var recovery = hevcRecovery(held: false)
        recovery.lost(nowMs: 10)
        #expect(recovery.needsKeyframe)
        #expect(!recovery.isBridging)
        #expect(recovery.accept(hevcP(3), nowMs: 20) == nil)
        var h264 = PSVideoRecovery(hevc: false)
        _ = h264.accept(picture(true))
        h264.lost(nowMs: 10)
        #expect(h264.needsKeyframe)
    }

    @Test func threeUnbridgeablePicturesOrBridgingTimeoutWait() {
        var recovery = hevcRecovery()
        recovery.lost(nowMs: 10)
        for number in 5...7 {
            #expect(recovery.accept(hevcP(number), nowMs: 20) == nil)
            #expect(recovery.needsKeyframe == (number == 7))
        }
        var timeout = hevcRecovery()
        timeout.lost(nowMs: 10)
        #expect(timeout.accept(hevcP(5), nowMs: 210) == nil)
        #expect(!timeout.needsKeyframe)
        #expect(timeout.accept(hevcP(6), nowMs: 211) == nil)
        #expect(timeout.needsKeyframe)
        let timeoutRequest = timeout.shouldRequest(nowMs: 211)
        #expect(timeoutRequest)
    }

    @Test func nonIDRFirstISliceEndsWaiting() {
        var assembler = PSVideoAssembler(hevc: true, fecDecoder: { _, _, _ in false })
        let results = assembler.add(.init(frameIndex: 1, unitIndex: 0, unitsInFrame: 1, fecUnits: 0,
                                          payload: [0, 0, 0, 0, 1, 2, 1, 0xD8]))
        guard case .frame(let frame) = results.first else { Issue.record("Missing I slice"); return }
        #expect(PSNAL.type(frame.data, hevc: true) == 1)
        #expect(frame.isIDRFrame)
        var recovery = PSVideoRecovery(hevc: true)
        #expect(recovery.accept(frame) != nil)
        #expect(!recovery.needsKeyframe)
    }

    @Test func threeDecoderRewriteRejectionsDisableBridgingAcrossProfiles() {
        var recovery = hevcRecovery()
        for attempt in 0..<3 {
            let base = attempt * 4
            let now = UInt64(attempt * 100)
            if attempt > 0 { _ = recovery.accept(hevcIntra(base + 1), nowMs: now) }
            recovery.lost(nowMs: now + 10)
            let rewritten = recovery.accept(hevcP(base + 3), nowMs: now + 20)
            #expect(rewritten?.referenceRewritten == true)
            recovery.decoderRejected(rewritten: rewritten?.referenceRewritten == true, nowMs: now + 21)
            #expect(recovery.needsKeyframe)
        }
        _ = recovery.accept(hevcIntra(13), nowMs: 400)
        recovery.lost(nowMs: 410)
        #expect(recovery.needsKeyframe)
        #expect(!recovery.isBridging)
        recovery.parameterSets([])
        _ = recovery.accept(hevcIntra(14), nowMs: 420)
        recovery.lost(nowMs: 430)
        #expect(!recovery.isBridging)
    }

    @Test func watchdogBoundaries() {
        #expect(PSStreamWatchdog.decision(quietMs: 0) == .healthy)
        #expect(PSStreamWatchdog.decision(quietMs: 2_500) == .healthy)
        #expect(PSStreamWatchdog.decision(quietMs: 2_501) == .poor)
        #expect(PSStreamWatchdog.decision(quietMs: 10_000) == .poor)
        #expect(PSStreamWatchdog.decision(quietMs: 10_001) == .silent)
        #expect(PSStreamWatchdog.decision(quietMs: 1) == .healthy)
    }

    /// PsConnection.kt:191-192: a silence after packets always reconnects; three reconnects in a row without a packet are
    /// the last, the fourth ends the stream; a packet in between starts the count over.
    @Test func reconnectEndsAfterThreeQuietSessions() {
        var reconnect = PSReconnect()
        let answers = [true, false, false, false, true].map { reconnect.begin(packetSinceLast: $0) }
        #expect(answers == [true, true, true, false, true])
        #expect(reconnect.consecutive == 1)
    }

    /// PsConnection.kt:202-204: only a second reconnect in a row asks for 720p at most.
    @Test func secondReconnectInARowStepsDown() {
        var reconnect = PSReconnect()
        let steps = [true, false, false, true].map { _ = reconnect.begin(packetSinceLast: $0); return reconnect.stepDown }
        #expect(steps == [false, true, true, false])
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
