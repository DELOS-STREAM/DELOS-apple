/// HEVC explicit short-term reference-picture rewrite (7.3.1). Owned by the stream actor.
public struct PSHEVCReferences: Sendable {
    private struct Params: Sendable {
        var pocBits: Int = 0, addressBits: Int = 0
        var dependent = false, output = false
        var extra = 0
    }
    private struct Slice {
        var p = false, intra = false
        var deltas: [Int] = [], used: [Bool] = [], flags: [Int] = []
    }
    private var sps: (Int, Int)?
    private var pps: Params?
    private var params: Params?
    private var delivered: [Int] = []
    public private(set) var consoleRecovered = 0, rewritten = 0, dropped = 0
    public var usable: Bool { params != nil }
    /// Parsing support alone cannot bridge a loss before the first delivered picture.
    public var hasHeldPicture: Bool { usable && !delivered.isEmpty }
    public init() {}
    /// Parameter sets with their Annex B start codes; VPS is ignored.
    public mutating func parameterSet(_ nal: [UInt8], type: Int) {
        let bytes = Self.unescape(nal, from: PSNAL.payloadOffset(nal) + 2, to: nal.count)
        if type == 33 { sps = try? Self.parseSPS(bytes) }
        if type == 34 {
            pps = try? { () throws -> Params in
                var r = PSBitReader(bytes); _ = try r.ue(); _ = try r.ue()
                let dependent = try r.bit() == 1, output = try r.bit() == 1
                return Params(dependent: dependent, output: output, extra: try r.bits(3))
            }()
        }
        params = nil
        if let sps, var p = pps { p.pocBits = sps.0; p.addressBits = sps.1; params = p }
    }
    /// Rewrites P slice used flags in place; false means no listed reference is held.
    public mutating func process(_ slices: inout [[UInt8]], number: Int) -> Bool {
        guard let p = params, let first = slices.first(where: { (0...21).contains(PSNAL.type($0, hevc: true) ?? -1) }),
              let header = try? Self.parseSlice(first, p) else { return true }
        if header.intra { delivered.removeAll(keepingCapacity: true); deliver(number); return true }
        if !header.p { return true }
        var back = 0
        let numbers = header.deltas.map { back += $0; return number - back }
        guard let r = header.used.firstIndex(of: true) else { deliver(number); return true }
        if r > 0 { consoleRecovered += 1 }
        if delivered.contains(numbers[r]) { deliver(number); return true }
        guard let j = ((r + 1)..<numbers.count).first(where: { delivered.contains(numbers[$0]) }) else { dropped += 1; return false }
        for k in slices.indices {
            guard (0...21).contains(PSNAL.type(slices[k], hevc: true) ?? -1) else { continue }
            guard let h = try? Self.parseSlice(slices[k], p) else { return true }
            if !h.p || h.flags.count <= j { continue }
            let start = PSNAL.payloadOffset(slices[k]) + 2
            var rbsp = Self.unescape(slices[k], from: start, to: slices[k].count)
            for i in 0...j {
                let bit = h.flags[i], mask = UInt8(1 << (7 - bit % 8))
                if i == j { rbsp[bit / 8] |= mask } else { rbsp[bit / 8] &= ~mask }
            }
            slices[k] = Array(slices[k].prefix(start)) + Self.escape(rbsp)
        }
        rewritten += 1; deliver(number); return true
    }
    private mutating func deliver(_ number: Int) { delivered.append(number); if delivered.count > 16 { delivered.removeFirst() } }
    private static func parseSlice(_ nal: [UInt8], _ p: Params) throws -> Slice? {
        guard let type = PSNAL.type(nal, hevc: true) else { return nil }
        let start = PSNAL.payloadOffset(nal) + 2
        var r = PSBitReader(unescape(nal, from: start, to: min(nal.count, start + 128)))
        let first = try r.bit() == 1
        if (16...23).contains(type) { _ = try r.bit() }
        _ = try r.ue()
        if !first {
            if p.dependent { if try r.bit() == 1 { return nil } }
            _ = try r.bits(p.addressBits)
        }
        _ = try r.bits(p.extra); let sliceType = try r.ue()
        if p.output { _ = try r.bit() }
        if type != 19 && type != 20 { _ = try r.bits(p.pocBits) }
        if sliceType == 2 { return Slice(intra: true) }
        if sliceType != 1 { return Slice() }
        guard try r.bit() == 0 else { return nil }
        let negative = try r.ue(), positive = try r.ue()
        guard positive == 0, (1...16).contains(negative) else { return nil }
        var result = Slice(p: true)
        for _ in 0..<negative { result.deltas.append(try r.ue() + 1); result.flags.append(r.position); result.used.append(try r.bit() == 1) }
        return result
    }
    private static func parseSPS(_ data: [UInt8]) throws -> (Int, Int)? {
        var r = PSBitReader(data)
        _ = try r.bits(4); let layers = try r.bits(3); _ = try r.bit()
        _ = try r.bits(32); _ = try r.bits(32); _ = try r.bits(32)
        _ = try r.ue(); let chroma = try r.ue()
        let separate = chroma == 3 ? try r.bit() == 1 : false
        let width = try r.ue(), height = try r.ue()
        if try r.bit() == 1 { for _ in 0..<4 { _ = try r.ue() } }
        _ = try r.ue(); _ = try r.ue(); let poc = try r.ue() + 4
        let all = try r.bit() == 1
        for _ in (all ? 0 : layers)...layers { for _ in 0..<3 { _ = try r.ue() } }
        let minCB = try r.ue() + 3, ctbLog = try r.ue() + minCB
        for _ in 0..<4 { _ = try r.ue() }
        var sets = 0
        let scaling = try r.bit() == 1
        let checked = scaling ? try r.bit() != 1 : true
        if checked {
            _ = try r.bit(); _ = try r.bit()
            if try r.bit() == 1 { _ = try r.bits(8); _ = try r.ue(); _ = try r.ue(); _ = try r.bit() }
            sets = try r.ue(); _ = try r.bit()
        }
        guard (0...30).contains(ctbLog), width > 0, height > 0 else { return nil }
        let ctb = 1 << ctbLog, ctbs = ((width + ctb - 1) / ctb) * ((height + ctb - 1) / ctb)
        var address = 0; while 1 << address < ctbs { address += 1 }
        return layers == 0 && !separate && sets == 0 ? (poc, address) : nil
    }
    /// Removes emulation-prevention bytes (00 00 03 → 00 00).
    public static func unescape(_ data: [UInt8], from: Int, to: Int) -> [UInt8] {
        guard from >= 0, from <= to, to <= data.count else { return [] }
        var result: [UInt8] = []; result.reserveCapacity(to - from); var zeros = 0
        for b in data[from..<to] {
            if zeros >= 2 && b == 3 { zeros = 0; continue }
            zeros = b == 0 ? zeros + 1 : 0; result.append(b)
        }
        return result
    }
    /// Inserts emulation-prevention bytes before 00 00 0x with x ≤ 3.
    public static func escape(_ rbsp: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []; result.reserveCapacity(rbsp.count + 8); var zeros = 0
        for b in rbsp {
            if zeros >= 2 && b <= 3 { result.append(3); zeros = 0 }
            result.append(b); zeros = b == 0 ? zeros + 1 : 0
        }
        return result
    }
}
