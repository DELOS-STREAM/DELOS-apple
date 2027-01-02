import Foundation

/// Owned Annex B access unit; parameter sets precede picture data on keyframes.
public struct PSVideoAccessUnit: Sendable, Equatable {
    public let data: [UInt8]
    public let frameNumber: Int
    /// Also true for a non-IDR first I slice, matching the console's keyframe replies.
    public let isIDRFrame: Bool
    public let adaptiveIndex: Int
    public let recovered: Bool
    public let receiveTimeUs: UInt64
    /// Propagated with this picture so decoder rejection is attributed without queue races.
    public var referenceRewritten = false
}

/// Rebuilds video frames from Takion units (7.3). Confine this value to the stream actor.
public struct PSVideoAssembler: Sendable {
    public typealias FECDecoder = @Sendable (inout [[UInt8]?], Int, Int) -> Bool
    public struct Unit: Sendable {
        public let frameIndex: Int
        public let unitIndex: Int
        public let unitsInFrame: Int
        public let fecUnits: Int
        public let adaptiveIndex: Int
        public let payload: [UInt8]
        public init(frameIndex: Int, unitIndex: Int, unitsInFrame: Int, fecUnits: Int, adaptiveIndex: Int = 0, payload: [UInt8]) {
            self.frameIndex = frameIndex; self.unitIndex = unitIndex; self.unitsInFrame = unitsInFrame
            self.fecUnits = fecUnits; self.adaptiveIndex = adaptiveIndex; self.payload = payload
        }
    }
    public enum Result: Sendable, Equatable {
        case frame(PSVideoAccessUnit)
        case lost(from: Int, to: Int)
    }
    private let decode: FECDecoder
    private let hevc: Bool
    private var frameIndex = -1, sources = 0, unitSize = 0, received = 0, adaptive = 0
    private var units: [[UInt8]?] = []
    private var flushedIndex = -1, statTotal = 0, statReceived = 0
    private var beganUs: UInt64 = 0
    private var flushedShort = false
    private var pendingLoss: (Int, Int)?
    /// How many frames of the range ``takeLoss()`` gives never came at all: the others were a ``Result/lost(from:to:)`` already.
    private(set) var neverCame = 0
    private var extraBits = 0
    private var parameterSets: [Int: [UInt8]] = [:]
    public private(set) var lastComplete = -1
    public private(set) var unitsReceived = 0, unitsLost = 0, visibleLoss = 0, lateUnits = 0
    public private(set) var needsKeyframe = true
    public init(hevc: Bool, fecDecoder: @escaping FECDecoder) { self.hevc = hevc; decode = fecDecoder }
    /// A decoder reset or loss requires a keyframe; the stream sends the keyframe request.
    public mutating func requestKeyframe() { needsKeyframe = true }
    /// STREAMINFO's out-of-band parameter sets replace the old profile before its pictures are assembled.
    public mutating func setParameterSets(_ header: [UInt8]) {
        parameterSets.removeAll(keepingCapacity: true)
        extraBits = 0
        for nal in PSNAL.split(header) {
            guard let type = PSNAL.type(nal, hevc: hevc),
                  hevc ? (32...34).contains(type) : (type == 7 || type == 8) else { continue }
            parameterSets[type] = nal
            if hevc && type == 34 { extraBits = PSNAL.extraSliceBits(nal) }
        }
        needsKeyframe = true
        // Incomplete units of the old profile cannot be decoded with the new profile's headers.
        frameIndex = -1
        received = 0
        units.removeAll(keepingCapacity: true)
    }
    /// Units received, units missing and units of frames the picture lost since the last call (the congestion report, 5.8).
    public mutating func takeStatistics() -> (received: Int, lost: Int, visible: Int) {
        defer { unitsReceived = 0; unitsLost = 0; visibleLoss = 0 }
        return (unitsReceived, unitsLost, visibleLoss)
    }
    /// A missing frame-index range, consumed once.
    public mutating func takeLoss() -> (Int, Int)? { defer { pendingLoss = nil }; return pendingLoss }
    /// Whether a frame is behind the newest one begun or finished, by 16-bit distance.
    func isOlder(_ index: Int) -> Bool {
        let newest = frameIndex >= 0 ? frameIndex : flushedIndex
        return newest >= 0 && (index - newest) & 0xFFFF >= 0x8000
    }
    public mutating func add(_ p: Unit, receiveTimeUs: UInt64 = DispatchTime.now().uptimeNanoseconds / 1000) -> [Result] {
        guard (0...65535).contains(p.frameIndex), p.unitsInFrame > 0, p.unitsInFrame <= 65536,
              p.fecUnits >= 0, p.fecUnits < p.unitsInFrame, p.unitIndex >= 0, p.unitIndex < p.unitsInFrame else { return [] }
        var out: [Result] = []
        if p.frameIndex == flushedIndex { statReceived += 1; if flushedShort { lateUnits += 1 }; return out }
        // A unit of an older frame: too late for its picture, and no gap in the count (chiaki-ng drops it too)
        if isOlder(p.frameIndex) { lateUnits += 1; return out }
        if p.frameIndex != frameIndex {
            if frameIndex >= 0 && received > 0 { flushedShort = received < sources; out.append(flush()) }
            unitsReceived += statReceived; unitsLost += max(0, statTotal - statReceived)
            statTotal = p.unitsInFrame; statReceived = 0
            frameIndex = p.frameIndex; beganUs = receiveTimeUs; sources = p.unitsInFrame - p.fecUnits
            unitSize = p.payload.count
            if p.unitIndex < sources && p.payload.count >= 2 { unitSize += Int(p.payload[0]) << 8 | Int(p.payload[1]) }
            units = Array(repeating: nil, count: sources + max(1, p.fecUnits)); received = 0; adaptive = p.adaptiveIndex
            let gap = (frameIndex - lastComplete) & 65535
            if lastComplete >= 0 && gap > 1 {
                pendingLoss = ((lastComplete + 1) & 65535, (frameIndex - 1) & 65535)
                // Each counted with this frame's size; one that came in part was counted as it was given up
                neverCame = ((frameIndex - flushedIndex) & 65535) - 1
                visibleLoss += neverCame * p.unitsInFrame; needsKeyframe = true
            }
        }
        guard p.unitIndex < units.count, p.payload.count <= unitSize, units[p.unitIndex] == nil else { return out }
        units[p.unitIndex] = p.payload + repeatElement(0, count: unitSize - p.payload.count)
        received += 1; statReceived += 1
        if received >= sources { flushedShort = false; out.append(flush()) }
        return out
    }
    private mutating func flush() -> Result {
        let index = frameIndex; frameIndex = -1; flushedIndex = index
        let recovered = units.prefix(sources).contains { $0 == nil }
        if recovered && !decode(&units, sources, units.count - sources) {
            visibleLoss += units.count - received; needsKeyframe = true; return .lost(from: index, to: index)
        }
        var lengths: [Int] = []; lengths.reserveCapacity(sources)
        var total = 0
        for i in 0..<sources {
            guard let unit = units[i], unit.count >= 2 else { needsKeyframe = true; return .lost(from: index, to: index) }
            let length = unitSize - (Int(unit[0]) << 8 | Int(unit[1]))
            guard length >= 2, length <= unit.count else { needsKeyframe = true; return .lost(from: index, to: index) }
            lengths.append(length); total += length - 2
        }
        var data: [UInt8] = []; data.reserveCapacity(total)
        for i in 0..<sources { data.append(contentsOf: units[i]![2..<lengths[i]]) }
        let nals = PSNAL.split(data)
        var key = false, first = true
        for nal in nals {
            guard let type = PSNAL.type(nal, hevc: hevc) else { continue }
            if hevc ? (32...34).contains(type) : (type == 7 || type == 8) {
                parameterSets[type] = nal
                if hevc && type == 34 { extraBits = PSNAL.extraSliceBits(nal) }
            } else if first && (hevc ? (0...21).contains(type) : (1...5).contains(type)) {
                first = false
                key = (hevc ? (16...21).contains(type) : type == 5) || PSNAL.sliceType(nal, hevc: hevc, extraBits: extraBits) == 2
            }
        }
        lastComplete = index
        if key { needsKeyframe = false }
        if key {
            var accessUnit: [UInt8] = []
            let picture = nals.filter {
                guard let type = PSNAL.type($0, hevc: hevc) else { return true }
                return !(hevc ? (32...34).contains(type) : (type == 7 || type == 8))
            }
            let sets = parameterSets.keys.sorted().compactMap { parameterSets[$0] }
            accessUnit.reserveCapacity(sets.reduce(0) { $0 + $1.count } + picture.reduce(0) { $0 + $1.count })
            for nal in sets { accessUnit.append(contentsOf: nal) }
            for nal in picture { accessUnit.append(contentsOf: nal) }
            data = accessUnit
        }
        return .frame(PSVideoAccessUnit(data: data, frameNumber: index, isIDRFrame: key, adaptiveIndex: adaptive, recovered: recovered, receiveTimeUs: beganUs))
    }
}

/// Annex B splitting and first-slice type parsing.
public enum PSNAL {
    public static func payloadOffset(_ nal: [UInt8]) -> Int { nal.count > 3 && nal[2] == 0 ? 4 : 3 }
    public static func type(_ nal: [UInt8], hevc: Bool) -> Int? {
        let start = payloadOffset(nal); guard start < nal.count else { return nil }
        return hevc ? Int(nal[start] >> 1 & 63) : Int(nal[start] & 31)
    }
    /// The NAL units of [data] at their 00 00 01 start codes (00 00 00 01 kept whole). Every byte of every frame is scanned:
    /// `memchr` finds each 01, so the scan stays quick in an unoptimized (debug) build too.
    public static func split(_ data: [UInt8]) -> [[UInt8]] {
        var starts: [Int] = []
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var i = 2
            while i < bytes.count, let found = memchr(base + i, 1, bytes.count - i) {
                let one = base.distance(to: UnsafeRawPointer(found))
                if bytes[one - 1] == 0 && bytes[one - 2] == 0 {
                    let start = one - 2
                    starts.append(start > 0 && bytes[start - 1] == 0 ? start - 1 : start)
                    i = one + 3
                } else {
                    i = one + 1
                }
            }
        }
        if starts.isEmpty { return data.isEmpty ? [] : [data] }
        return starts.enumerated().compactMap { n, start in
            let nal = Array(data[start..<(n + 1 < starts.count ? starts[n + 1] : data.count)])
            return nal.count > payloadOffset(nal) ? nal : nil
        }
    }
    /// The first 64 bytes of the NAL's payload without emulation-prevention bytes, enough for any header read here. Only the
    /// first 128 bytes are unescaped (at most one byte in three is removed), not the whole picture of every frame.
    public static func rbsp(_ nal: [UInt8], from: Int) -> [UInt8] {
        Array(PSHEVCReferences.unescape(nal, from: from, to: min(nal.count, from + 128)).prefix(64))
    }
    public static func sliceType(_ nal: [UInt8], hevc: Bool, extraBits: Int = 0) -> Int? {
        do {
            var r = PSBitReader(rbsp(nal, from: payloadOffset(nal) + (hevc ? 2 : 1)))
            if !hevc { _ = try r.ue(); return try r.ue() % 5 }
            guard let type = type(nal, hevc: true), try r.bit() == 1 else { return nil }
            if (16...23).contains(type) { _ = try r.bit() }
            _ = try r.ue(); _ = try r.bits(extraBits); return try r.ue()
        } catch { return nil }
    }
    static func extraSliceBits(_ nal: [UInt8]) -> Int {
        do { var r = PSBitReader(rbsp(nal, from: payloadOffset(nal) + 2)); _ = try r.ue(); _ = try r.ue(); _ = try r.bits(2); return try r.bits(3) } catch { return 0 }
    }
}

struct PSBitReader {
    enum Failure: Error { case truncated }
    let data: [UInt8]
    private(set) var position = 0
    init(_ data: [UInt8]) { self.data = data }
    mutating func bit() throws -> Int {
        guard position < data.count * 8 else { throw Failure.truncated }
        defer { position += 1 }; return Int(data[position / 8] >> (7 - position % 8) & 1)
    }
    mutating func bits(_ n: Int) throws -> Int {
        guard (0...32).contains(n) else { throw Failure.truncated }
        var value = 0; for _ in 0..<n { value = (value << 1) | (try bit()) }; return value
    }
    mutating func ue() throws -> Int {
        var zeros = 0
        while try bit() == 0 { zeros += 1; if zeros > 31 { throw Failure.truncated } }
        return (1 << zeros) - 1 + (try bits(zeros))
    }
}
