import Observation

/// Android DpadScroll.kt:17–42: move by 130 stage pixels without moving focus; pass through at either edge.
@MainActor @Observable final class DpadScroll {
    static let step = 130.0
    var offset = 0.0
    var limit = 0.0
    private(set) var target: Double?

    func step(direction: Int, scale: Double) -> Bool {
        guard direction == -1 || direction == 1, scale > 0 else { return false }
        let current = target ?? offset
        let next = min(max(0, current + Double(direction) * Self.step * scale), limit)
        guard next != current else { return false }
        target = next
        return true
    }

    func useObservedOffset(_ value: Double) {
        offset = value
        if let target, abs(value - target) < 0.5 { self.target = nil }
    }

    func reset(limit: Double = 0) {
        offset = 0
        self.limit = limit
        target = nil
    }
}
