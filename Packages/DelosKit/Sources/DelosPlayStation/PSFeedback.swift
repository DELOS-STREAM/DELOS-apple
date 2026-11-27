import Foundation

/// The controller state the console sees: signed 16-bit sticks (Y positive down), gyro rad/s, acceleration g.
public struct PSControllerState: Sendable, Equatable {
    public var buttons: UInt32 = 0
    public var l2: Int = 0, r2: Int = 0
    public var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
    public var gyroX: Float = 0, gyroY: Float = 0, gyroZ: Float = 0
    public var accelX: Float = 0, accelY: Float = 1, accelZ: Float = 0
    public var orientX: Float = 0, orientY: Float = 0, orientZ: Float = 0, orientW: Float = 1
    public var touches: [PSTouch] = []
    public init() {}
}

public struct PSTouch: Sendable, Equatable {
    public var id: Int
    public var x: Int
    public var y: Int
    public init(id: Int, x: Int, y: Int) { self.id = id; self.x = x; self.y = y }
}

/// Digital buttons and their FEEDBACK_HISTORY codes.
public enum PSButton: Int, Sendable, CaseIterable {
    case cross, circle, square, triangle, dpadUp, dpadDown, dpadLeft, dpadRight, l1, r1
    case l3, r3, options, share, touchpad, ps
    public var mask: UInt32 { 1 << rawValue }
    var code: UInt8 {
        switch self {
        case .cross: 0x88
        case .circle: 0x89
        case .square: 0x8A
        case .triangle: 0x8B
        case .dpadUp: 0x80
        case .dpadDown: 0x81
        case .dpadLeft: 0x82
        case .dpadRight: 0x83
        case .l1: 0x84
        case .r1: 0x85
        case .l3: 0x8F
        case .r3: 0x90
        case .options: 0x8C
        case .share: 0x8D
        case .touchpad: 0x91
        case .ps: 0x8E
        }
    }
    var toggle: Bool { rawValue >= Self.l3.rawValue }
    /// Value buttons send 80 code SS; toggles send 80 (code + 0x20) on press, 80 code on release.
    func event(_ pressed: Bool) -> [UInt8] {
        toggle ? [0x80, pressed ? code + 0x20 : code] : [0x80, code, pressed ? 0xFF : 0]
    }
}

enum PSFeedback {
    /// FEEDBACK_STATE bytes before encryption: 25 bytes for Takion v9, 28 for v12.
    static func state(_ state: PSControllerState, v12: Bool) -> [UInt8] {
        var out: [UInt8] = []; out.reserveCapacity(v12 ? 28 : 25)
        out.append(0xA0)
        func little(_ value: UInt16) { out.append(UInt8(truncatingIfNeeded: value)); out.append(UInt8(value >> 8)) }
        for v in [state.gyroX, state.gyroY, state.gyroZ] { little(scale(v, range: 30)) }
        for v in [state.accelX, state.accelY, state.accelZ] { little(scale(v, range: 5)) }
        let q = orientation(state.orientX, state.orientY, state.orientZ, state.orientW)
        for shift in stride(from: 0, through: 24, by: 8) { out.append(UInt8(truncatingIfNeeded: q >> shift)) }
        for v in [state.lx, state.ly, state.rx, state.ry] {
            let bits = UInt16(bitPattern: v); out.append(UInt8(bits >> 8)); out.append(UInt8(truncatingIfNeeded: bits))
        }
        if v12 { out.append(contentsOf: [0, 0, 1]) }
        return out
    }
    private static func scale(_ value: Float, range: Float) -> UInt16 {
        let scaled = 65535.0 * Double(value + range) / Double(2 * range)
        if scaled.isNaN || scaled <= 0 { return 0 }
        if scaled >= 65535 { return 65535 }
        return UInt16(scaled)
    }
    /// Smallest-three compression of a unit quaternion.
    static func orientation(_ x: Float, _ y: Float, _ z: Float, _ w: Float) -> UInt32 {
        let q = [x, y, z, w]
        var largest = 0
        for i in 1..<4 where abs(q[i]) > abs(q[largest]) { largest = i }
        var out = UInt32((q[largest] < 0 ? 1 : 0) | largest << 1)
        let half = 1.0 / sqrt(2.0)
        var k = 0
        for i in 0..<4 where i != largest {
            let c = min(max(Double(q[i]), -half), half)
            let scaled = (c + half) * (511.0 / (2 * half))
            let v = scaled.isNaN ? UInt32(0) : UInt32(scaled) & 0x1FF
            out |= v << (3 + 9 * k); k += 1
        }
        return out
    }
    /// D0 down/moved or C0 up, seven-bit id, then twelve-bit X and Y.
    static func touchEvent(down: Bool, id: Int, x: Int, y: Int) -> [UInt8] {
        let x = min(max(x, 0), 0xFFF), y = min(max(y, 0), 0xFFF)
        return [down ? 0xD0 : 0xC0, UInt8(id & 0x7F), UInt8(x >> 4), UInt8((x & 0xF) << 4 | y >> 8), UInt8(truncatingIfNeeded: y)]
    }
    /// Events in console order: releases, touch changes, presses, L2, R2.
    static func events(old: PSControllerState, new: PSControllerState) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for b in PSButton.allCases where old.buttons & b.mask != 0 && new.buttons & b.mask == 0 { out.append(b.event(false)) }
        // Preserve first appearance order and last value, like Kotlin associateBy's LinkedHashMap.
        func unique(_ touches: [PSTouch]) -> [PSTouch] {
            var result: [PSTouch] = []
            for t in touches {
                if let i = result.firstIndex(where: { $0.id == t.id }) { result[i] = t } else { result.append(t) }
            }
            return result
        }
        let oldTouches = unique(old.touches), newTouches = unique(new.touches)
        for t in oldTouches where !newTouches.contains(where: { $0.id == t.id }) { out.append(touchEvent(down: false, id: t.id, x: t.x, y: t.y)) }
        for t in newTouches where oldTouches.first(where: { $0.id == t.id }) != t { out.append(touchEvent(down: true, id: t.id, x: t.x, y: t.y)) }
        for b in PSButton.allCases where old.buttons & b.mask == 0 && new.buttons & b.mask != 0 { out.append(b.event(true)) }
        if old.l2 != new.l2 { out.append([0x80, 0x86, UInt8(clamping: new.l2)]) }
        if old.r2 != new.r2 { out.append([0x80, 0x87, UInt8(clamping: new.r2)]) }
        return out
    }
}
