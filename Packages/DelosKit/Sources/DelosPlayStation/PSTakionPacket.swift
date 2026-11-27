/// Takion CONTROL datagrams: type, tag, GMAC, key position, then one chunk.
enum PSTakionPacket {
    static let chunkData: UInt8 = 0, chunkInit: UInt8 = 1, chunkInitAck: UInt8 = 2, chunkDataAck: UInt8 = 3
    static let chunkCookie: UInt8 = 0x0A, chunkCookieAck: UInt8 = 0x0B
    static let header = 0x11
    static let aRwnd: UInt32 = 0x19000
    private static func append<T: FixedWidthInteger>(_ value: T, to bytes: inout [UInt8]) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
    static func control(tag: UInt32, keyPosition: UInt32, chunkType: UInt8, flags: UInt8, payload: [UInt8]) -> [UInt8] {
        precondition(payload.count <= 65531)
        var out: [UInt8] = []; out.reserveCapacity(header + payload.count)
        out.append(0); append(tag, to: &out); append(UInt32(0), to: &out); append(keyPosition, to: &out)
        out.append(chunkType); out.append(flags); append(UInt16(payload.count + 4), to: &out); out.append(contentsOf: payload)
        return out
    }
    static func initialize(ownTag: UInt32) -> [UInt8] {
        var payload: [UInt8] = []; payload.reserveCapacity(16)
        append(ownTag, to: &payload); append(aRwnd, to: &payload)
        append(UInt16(100), to: &payload); append(UInt16(100), to: &payload); append(ownTag, to: &payload)
        return control(tag: 0, keyPosition: 0, chunkType: chunkInit, flags: 0, payload: payload)
    }
    static func cookie(consoleTag: UInt32, cookie: [UInt8]) -> [UInt8] {
        control(tag: consoleTag, keyPosition: 0, chunkType: chunkCookie, flags: 0, payload: cookie)
    }
    /// TSN, channel, zero, then (first fragment only) the data type and data.
    static func dataPayload(tsn: UInt32, channel: UInt16, dataType: UInt8?, data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []; out.reserveCapacity(8 + (dataType == nil ? 0 : 1) + data.count)
        append(tsn, to: &out); append(channel, to: &out); append(UInt16(0), to: &out)
        if let dataType { out.append(dataType) }
        out.append(contentsOf: data); return out
    }
    static func dataAck(consoleTag: UInt32, keyPosition: UInt32, cumulativeTsn: UInt32) -> [UInt8] {
        var payload: [UInt8] = []; payload.reserveCapacity(12)
        append(cumulativeTsn, to: &payload); append(aRwnd, to: &payload); append(UInt32(0), to: &payload)
        return control(tag: consoleTag, keyPosition: keyPosition, chunkType: chunkDataAck, flags: 0, payload: payload)
    }
    struct Control: Sendable, Equatable {
        let tag: UInt32
        let gmac: UInt32
        let keyPosition: UInt32
        let chunkType: UInt8
        let flags: UInt8
        let payload: [UInt8]
    }
    /// Returns nil for malformed CONTROL datagrams.
    static func parseControl(_ data: [UInt8], length: Int? = nil) -> Control? {
        let length = length ?? data.count
        guard length >= header, length <= data.count, data[0] & 0x0F == 0 else { return nil }
        func word(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 << 8 | UInt32(data[at + $1]) } }
        let size = Int(data[15]) << 8 | Int(data[16])
        guard size >= 4, 0x0D + size == length else { return nil }
        return Control(tag: word(1), gmac: word(5), keyPosition: word(9), chunkType: data[13], flags: data[14], payload: Array(data[header..<length]))
    }
    /// Splits data using min(MTU) − 50: first capacity m − 26, subsequent m − 25; last flag is one.
    static func fragments(_ data: [UInt8], mtu: Int) -> [(flags: UInt8, data: [UInt8])] {
        precondition(mtu > 76)
        let firstCapacity = mtu - 76
        if data.count <= firstCapacity { return [(1, data)] }
        var out: [(UInt8, [UInt8])] = []
        var at = 0
        while at < data.count {
            let n = min(at == 0 ? firstCapacity : firstCapacity + 1, data.count - at)
            out.append((at + n == data.count ? 1 : 0, Array(data[at..<(at + n)])))
            at += n
        }
        return out
    }
}
