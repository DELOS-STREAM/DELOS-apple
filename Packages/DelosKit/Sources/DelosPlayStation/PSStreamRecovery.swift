import Foundation
import DelosCore

/// Queue-confined recovery, mirroring PsConnection.kt:722-831.
public struct PSVideoRecovery: Sendable {
    public private(set) var needsKeyframe = true
    public var isBridging: Bool { bridgingSinceMs != nil }
    private var requests = 0
    private var askedAtMs: UInt64 = 0
    private var waitSinceMs: UInt64?
    private var bridgingSinceMs: UInt64?
    private var droppedInRow = 0
    private var rewriteFailures = 0
    private var refsLogMs: UInt64 = 0
    private var loggedRewritten = 0, loggedDropped = 0, loggedRecovered = 0
    private var references: PSHEVCReferences?
    private var lastIndex: Int?
    private var pictureNumber = 0

    public init(hevc: Bool) { references = hevc ? PSHEVCReferences() : nil }

    public mutating func parameterSets(_ header: [UInt8]) {
        references = references.map { _ in PSHEVCReferences() }
        loggedRewritten = 0; loggedDropped = 0; loggedRecovered = 0
        for nal in PSNAL.split(header) {
            if let type = PSNAL.type(nal, hevc: true), type == 33 || type == 34 {
                references?.parameterSet(nal, type: type)
            }
        }
        requireKeyframe()
    }

    public mutating func requireKeyframe(nowMs: UInt64 = DispatchTime.now().uptimeNanoseconds / 1_000_000) {
        if !needsKeyframe {
            DiagLog.i("PlayStation", "waiting for a keyframe")
            requests = 0
            waitSinceMs = nowMs
        }
        needsKeyframe = true
        bridgingSinceMs = nil
        droppedInRow = 0
    }

    /// PsConnection.kt:726: keep held HEVC references while asking for a clean picture.
    public mutating func lost(nowMs: UInt64 = DispatchTime.now().uptimeNanoseconds / 1_000_000) {
        if references?.hasHeldPicture == true, rewriteFailures < 3, !needsKeyframe {
            if bridgingSinceMs == nil {
                bridgingSinceMs = nowMs
                requests = 0
                waitSinceMs = nowMs
            }
        } else {
            requireKeyframe(nowMs: nowMs)
        }
    }

    public mutating func decoderRejected(rewritten: Bool, nowMs: UInt64 = DispatchTime.now().uptimeNanoseconds / 1_000_000) {
        if rewritten {
            rewriteFailures += 1
            if rewriteFailures == 3 {
                DiagLog.w("PlayStation", "reference rewrite off for this stream: the decoder rejected rewritten pictures")
            }
        }
        requireKeyframe(nowMs: nowMs)
    }

    /// First repeats are quick (250 ms), then once per second until a keyframe arrives.
    public mutating func shouldRequest(nowMs: UInt64) -> Bool {
        guard needsKeyframe || isBridging else { return false }
        let delay: UInt64 = requests <= 3 ? 250 : 1_000
        guard requests == 0 || nowMs - askedAtMs >= delay else { return false }
        if waitSinceMs == nil { waitSinceMs = nowMs }
        requests += 1
        askedAtMs = nowMs
        return true
    }

    public mutating func accept(_ unit: PSVideoAccessUnit,
                                nowMs: UInt64 = DispatchTime.now().uptimeNanoseconds / 1_000_000) -> PSVideoAccessUnit? {
        pictureNumber += lastIndex.map { max(1, (unit.frameNumber - $0) & 0xFFFF) } ?? 1
        lastIndex = unit.frameNumber
        // The assembler's flag includes non-IDR I slices (PsConnection.kt:844-848).
        guard !needsKeyframe || unit.isIDRFrame else { return nil }
        if unit.isIDRFrame { bridgingSinceMs = nil }
        var data = unit.data
        var rewritten = false
        if references?.usable == true, rewriteFailures < 3 {
            var nals = PSNAL.split(data)
            let before = references?.rewritten
            guard references?.process(&nals, number: pictureNumber) == true else {
                droppedInRow += 1
                if droppedInRow >= 3 || bridgingSinceMs.map({ nowMs - $0 > 200 }) == true {
                    requireKeyframe(nowMs: nowMs)
                }
                return nil
            }
            droppedInRow = 0
            rewritten = references?.rewritten != before
            if rewritten { data = nals.flatMap { $0 } }
            if let refs = references, nowMs - refsLogMs >= 10_000,
               refs.rewritten + refs.dropped + refs.consoleRecovered > loggedRewritten + loggedDropped + loggedRecovered {
                DiagLog.i("PlayStation", "reference rewrite 10 s: \(refs.rewritten - loggedRewritten) rewritten, \(refs.dropped - loggedDropped) dropped, \(refs.consoleRecovered - loggedRecovered) recovered by the console")
                refsLogMs = nowMs
                loggedRewritten = refs.rewritten; loggedDropped = refs.dropped; loggedRecovered = refs.consoleRecovered
            }
        }
        if unit.isIDRFrame {
            if let since = waitSinceMs {
                DiagLog.i("PlayStation", "keyframe after \(nowMs - since) ms, \(requests) requests")
            }
            needsKeyframe = false
            waitSinceMs = nil
            droppedInRow = 0
        }
        var accepted = PSVideoAccessUnit(data: data, frameNumber: unit.frameNumber, isIDRFrame: unit.isIDRFrame,
                                         adaptiveIndex: unit.adaptiveIndex, recovered: unit.recovered, receiveTimeUs: unit.receiveTimeUs)
        accepted.referenceRewritten = rewritten
        return accepted
    }
}

/// Decisions use monotonic elapsed time, independently of the timer and network implementation.
struct PSStreamWatchdog: Sendable {
    enum Decision: Equatable { case healthy, poor, end }
    static func decision(quietMs: UInt64) -> Decision {
        if quietMs > 10_000 { return .end }
        return quietMs > 2_500 ? .poor : .healthy
    }
}

/// A queue-confined connect waiter. Timeout, cancellation and ready compete for one completion only.
final class PSStreamStartWaiter: @unchecked Sendable {
    private var waiter: CheckedContinuation<Void, Error>?
    private var generation: UInt64 = 0

    func wait(on queue: DispatchQueue, timeout: Double, start: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.generation &+= 1
                let token = self.generation
                self.waiter = continuation
                queue.asyncAfter(deadline: .now() + timeout) {
                    guard token == self.generation else { return }
                    self.finish(.failure(PSStreamError("UDP connection timed out")))
                }
                start()
            }
        }
    }

    func finish(_ result: Result<Void, Error>) {
        generation &+= 1
        let pending = waiter
        waiter = nil
        pending?.resume(with: result)
    }
}
