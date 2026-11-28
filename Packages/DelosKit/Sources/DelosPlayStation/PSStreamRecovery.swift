import Foundation

/// Queue-confined recovery: never submit dependent pictures after a reset or a loss.
public struct PSVideoRecovery: Sendable {
    public private(set) var needsKeyframe = true
    private var requests = 0
    private var askedAtMs: UInt64 = 0
    private var references: PSHEVCReferences?
    private var lastIndex: Int?
    private var pictureNumber = 0

    public init(hevc: Bool) { references = hevc ? PSHEVCReferences() : nil }

    public mutating func parameterSets(_ header: [UInt8]) {
        references = references.map { _ in PSHEVCReferences() }
        for nal in PSNAL.split(header) {
            if let type = PSNAL.type(nal, hevc: true), type == 33 || type == 34 {
                references?.parameterSet(nal, type: type)
            }
        }
        requireKeyframe()
    }

    public mutating func requireKeyframe() {
        needsKeyframe = true
        requests = 0
        askedAtMs = 0
    }

    /// First repeats are quick (250 ms), then once per second until a keyframe arrives.
    public mutating func shouldRequest(nowMs: UInt64) -> Bool {
        guard needsKeyframe else { return false }
        let delay: UInt64 = requests <= 3 ? 250 : 1_000
        guard requests == 0 || nowMs - askedAtMs >= delay else { return false }
        requests += 1
        askedAtMs = nowMs
        return true
    }

    public mutating func accept(_ unit: PSVideoAccessUnit) -> PSVideoAccessUnit? {
        pictureNumber += lastIndex.map { max(1, (unit.frameNumber - $0) & 0xFFFF) } ?? 1
        lastIndex = unit.frameNumber
        guard !needsKeyframe || unit.isIDRFrame else { return nil }
        var data = unit.data
        if references?.usable == true {
            var nals = PSNAL.split(data)
            let rewritten = references?.rewritten
            guard references?.process(&nals, number: pictureNumber) == true else { requireKeyframe(); return nil }
            if references?.rewritten != rewritten { data = nals.flatMap { $0 } }
        }
        if unit.isIDRFrame { needsKeyframe = false }
        return PSVideoAccessUnit(data: data, frameNumber: unit.frameNumber, isIDRFrame: unit.isIDRFrame,
                                 adaptiveIndex: unit.adaptiveIndex, recovered: unit.recovered, receiveTimeUs: unit.receiveTimeUs)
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
