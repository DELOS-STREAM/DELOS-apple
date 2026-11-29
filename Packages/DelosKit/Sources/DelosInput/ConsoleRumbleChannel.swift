/// The console sends a quiet PCM envelope, not the PC host's motor commands. Keep a felt floor and hold each level for
/// 80 ms, coalescing newer values rather than restarting a haptic pattern. Zero is also held; explicit stop resets at once.
struct ConsoleRumbleChannel {
    private(set) var amplitude = 0
    private var target = 0
    private var heldUntil: Double = 0

    mutating func set(low: UInt16, high: UInt16? = nil, nowMilliseconds now: Double) -> Int {
        // A combined locality must not attenuate an already quiet console effect with the PC's motor weights.
        let raw = Int(max(low, high ?? 0) >> 8)
        target = raw == 0 ? 0 : 64 + (raw - 1) * 191 / 254
        return advance(nowMilliseconds: now)
    }

    mutating func advance(nowMilliseconds now: Double) -> Int {
        if amplitude != target, now >= heldUntil {
            amplitude = target
            heldUntil = amplitude == 0 ? now : now + 80
        }
        return amplitude
    }

    func nextUpdateMilliseconds(now: Double) -> Double? {
        amplitude != target ? max(0, heldUntil - now) : nil
    }
}

/// Console haptics bypass the PC rumble feel: their strengths already represent a PCM envelope.
public enum RumbleSource: Sendable {
    case host, playStation
}
