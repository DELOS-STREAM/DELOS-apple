/// Session-local reduction of DualSense PCM into motor strengths. The wire format, gain and idle timeout mirror
/// PsStream.kt:153-183. Apple cannot drive the voice coils directly, so retain each unit's peak rather than its mean:
/// averaging a brief impact with the rest of the unit's silence can otherwise erase it entirely.
struct PSHaptics {
    struct Strength: Equatable {
        let left: Int
        let right: Int
        static let zero = Strength(left: 0, right: 0)
    }

    private var strength = Strength.zero
    private var lastUnitMilliseconds: Double = 0
    private var receivedUnit = false
    private var peakWindowStart: Double?
    private var peak = 0

    mutating func receive(_ pcm: [UInt8], nowMilliseconds now: Double) -> (first: Bool, strength: Strength?)? {
        guard pcm.count >= 4 else { return nil }
        var left = 0, right = 0
        var i = 0
        while i + 4 <= pcm.count {
            left = max(left, abs(Int(Int16(bitPattern: UInt16(pcm[i]) | UInt16(pcm[i + 1]) << 8))))
            right = max(right, abs(Int(Int16(bitPattern: UInt16(pcm[i + 2]) | UInt16(pcm[i + 3]) << 8))))
            i += 4
        }
        let next = Strength(left: min(255, left * 4 / 128), right: min(255, right * 4 / 128))
        let first = !receivedUnit
        receivedUnit = true
        lastUnitMilliseconds = now
        if peakWindowStart == nil { peakWindowStart = now }
        peak = max(peak, max(next.left, next.right))
        let changed = next != strength
        strength = next
        return (first, changed ? next : nil)
    }

    mutating func stopIfIdle(nowMilliseconds now: Double) -> Strength? {
        guard strength != .zero, now - lastUnitMilliseconds >= 100 else { return nil }
        strength = .zero
        return .zero
    }

    /// The stream's existing 50 ms idle timer also flushes short bursts; no extra timer or per-unit log allocation.
    mutating func takeDiagnosticPeak(nowMilliseconds now: Double) -> Int? {
        guard let start = peakWindowStart, now - start >= 1000 else { return nil }
        peakWindowStart = now
        let result = peak
        peak = 0
        return result > 0 ? result : nil
    }

    /// Classic motor commands keep the same byte offsets as PsStream.kt:358 (the first byte is not a motor).
    static func classicRumble(_ payload: [UInt8]) -> Strength? {
        guard payload.count >= 3 else { return nil }
        return Strength(left: Int(payload[1]), right: Int(payload[2]))
    }
}
