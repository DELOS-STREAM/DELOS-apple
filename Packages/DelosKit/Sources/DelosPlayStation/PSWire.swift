/// A minimal protobuf (proto2) writer for the Takion messages DELOS sends.
final class PSProtoWriter {
    private var out: [UInt8] = []
    @discardableResult func uint(_ field: Int, _ value: UInt64) -> PSProtoWriter {
        tag(field, 0); varint(value); return self
    }
    @discardableResult func bool(_ field: Int, _ value: Bool) -> PSProtoWriter { uint(field, value ? 1 : 0) }
    @discardableResult func bytes(_ field: Int, _ value: [UInt8]) -> PSProtoWriter {
        tag(field, 2); varint(UInt64(value.count)); out.append(contentsOf: value); return self
    }
    @discardableResult func string(_ field: Int, _ value: String) -> PSProtoWriter { bytes(field, Array(value.utf8)) }
    @discardableResult func message(_ field: Int, _ value: PSProtoWriter) -> PSProtoWriter { bytes(field, value.out) }
    func toByteArray() -> [UInt8] { out }
    private func tag(_ field: Int, _ wire: UInt64) {
        precondition(field > 0 && field <= 0x1FFFFFFF)
        varint(UInt64(field) << 3 | wire)
    }
    private func varint(_ value: UInt64) {
        var x = value
        while x > 0x7F { out.append(UInt8(x & 0x7F) | 0x80); x >>= 7 }
        out.append(UInt8(x))
    }
}

/// A minimal protobuf reader: fields by number, repeated fields kept in order.
struct PSProtoMessage: Sendable {
    enum ParseError: Error { case truncated, invalidVarint, invalidField, unsupportedWireType }
    private var varints: [Int: [UInt64]] = [:]
    private var lengths: [Int: [[UInt8]]] = [:]
    init(_ bytes: [UInt8]) throws {
        var p = 0
        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard p < bytes.count else { throw ParseError.truncated }
                let b = bytes[p]; p += 1
                if shift == 63 && b > 1 { throw ParseError.invalidVarint }
                result |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return result }
            }
            throw ParseError.invalidVarint
        }
        while p < bytes.count {
            let key = try varint()
            guard key >> 3 > 0, key >> 3 <= 0x1FFFFFFF else { throw ParseError.invalidField }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0: varints[field, default: []].append(try varint())
            case 1, 5:
                let count = key & 7 == 1 ? 8 : 4
                guard count <= bytes.count - p else { throw ParseError.truncated }
                var value: UInt64 = 0
                for i in 0..<count { value |= UInt64(bytes[p + i]) << (8 * i) }
                p += count; varints[field, default: []].append(value)
            case 2:
                let n = try varint()
                guard n <= UInt64(bytes.count - p) else { throw ParseError.truncated }
                let end = p + Int(n)
                lengths[field, default: []].append(Array(bytes[p..<end])); p = end
            default: throw ParseError.unsupportedWireType
            }
        }
    }
    func uint(_ field: Int) -> UInt64? { varints[field]?.last }
    func bool(_ field: Int) -> Bool? { uint(field).map { $0 != 0 } }
    /// A 64-bit field (wire type 1) read as a double.
    func double(_ field: Int) -> Double? { uint(field).map(Double.init(bitPattern:)) }
    func bytes(_ field: Int) -> [UInt8]? { lengths[field]?.last }
    func string(_ field: Int) -> String? { bytes(field).map { String(decoding: $0, as: UTF8.self) } }
    func message(_ field: Int) throws -> PSProtoMessage? { try bytes(field).map { try PSProtoMessage($0) } }
    func messages(_ field: Int) throws -> [PSProtoMessage] { try (lengths[field] ?? []).map { try PSProtoMessage($0) } }
}

/// TakionMessage types.
enum PSMsg {
    static let big: UInt64 = 0, bang: UInt64 = 1, heartbeat: UInt64 = 3, corruptFrame: UInt64 = 5, disconnect: UInt64 = 8
    static let streamInfo: UInt64 = 13, streamInfoAck: UInt64 = 14, connectionQuality: UInt64 = 16, controllerConnection: UInt64 = 21
    static let idrRequest: UInt64 = 25, senkusha: UInt64 = 12, takionProtocolRequest: UInt64 = 31, takionProtocolRequestAck: UInt64 = 32
    static func simple(_ type: UInt64) -> [UInt8] { PSProtoWriter().uint(1, type).toByteArray() }
    /// The command and its payload in the specified field of SenkushaPayload.
    static func senkusha(command: UInt64, field: Int, payload: PSProtoWriter) -> [UInt8] {
        PSProtoWriter().uint(1, senkusha).message(14, PSProtoWriter().uint(1, command).message(field, payload)).toByteArray()
    }
}
