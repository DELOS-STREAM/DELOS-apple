#if DELOS_XBOX
import Foundation

/// A JSON value (the part Gson has in DELOS for Android): objects keep their fields' order, numbers their text. Written as a literal, with
/// `.text`, `.number` and `.flag` for what is not one.
enum Json: Hashable, Sendable {
    case text(String)
    /// As it stands in the text.
    case number(String)
    case flag(Bool)
    case list([Json])
    case object(JsonObject)
    case null

    static func number(_ value: some BinaryInteger) -> Json { .number(String(value)) }

    /// The text, or a number or a flag as text; null for a structure.
    var string: String? {
        switch self {
        case .text(let text), .number(let text): text
        case .flag(let flag): flag ? "true" : "false"
        case .list, .object, .null: nil
        }
    }

    var object: JsonObject? { if case .object(let object) = self { object } else { nil } }
    var list: [Json]? { if case .list(let list) = self { list } else { nil } }
}

struct JsonObject: Hashable, Sendable {
    private(set) var fields: [Field] = []

    struct Field: Hashable, Sendable {
        let name: String
        var value: Json
    }

    /// The last one of a name counts.
    subscript(key: String) -> Json? {
        get { fields.last { $0.name == key }?.value }
        set {
            fields.removeAll { $0.name == key }
            if let newValue { fields.append(Field(name: key, value: newValue)) }
        }
    }

    /// Adds a field without looking for one of the same name.
    mutating func append(_ name: String, _ value: Json) { fields.append(Field(name: name, value: value)) }

    /// The text (or number, as text) under `key`; nil when it is missing, null or a structure.
    func text(_ key: String) -> String? { self[key]?.string }

    func long(_ key: String) -> Int64? {
        guard let text = text(key) else { return nil }
        if let whole = Int64(text) { return whole }
        guard let value = Double(text), !value.isNaN else { return nil }
        return value >= 9.2e18 ? .max : value <= -9.2e18 ? .min : Int64(value)
    }

    func flag(_ key: String) -> Bool { self[key] == .flag(true) }

    func child(_ key: String) -> JsonObject? { self[key]?.object }

    /// The objects in the array under `key`; none when there is no array.
    func children(_ key: String) -> [JsonObject] { self[key]?.list?.compactMap(\.object) ?? [] }
}

/// `text` as a JSON object; nil when it is something else.
func parseObject(_ text: String) -> JsonObject? { Json(parsing: text)?.object }

extension Json: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral,
                ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .text(value) }
    init(integerLiteral value: Int) { self = .number(String(value)) }
    init(booleanLiteral value: Bool) { self = .flag(value) }
    init(arrayLiteral elements: Json...) { self = .list(elements) }
    init(dictionaryLiteral elements: (String, Json)...) { self = .object(JsonObject(elements)) }
}

extension JsonObject: ExpressibleByDictionaryLiteral {
    init(dictionaryLiteral elements: (String, Json)...) { self.init(elements) }
    init(_ elements: [(String, Json)]) { fields = elements.map { Field(name: $0.0, value: $0.1) } }
}

// MARK: - Writing

extension Json: CustomStringConvertible {
    var description: String {
        var out = ""
        write(to: &out)
        return out
    }

    fileprivate func write(to out: inout String) {
        switch self {
        case .text(let text): Self.write(text, to: &out)
        case .number(let text): out += text
        case .flag(let flag): out += flag ? "true" : "false"
        case .null: out += "null"
        case .list(let list):
            out += "["
            for (i, value) in list.enumerated() {
                if i > 0 { out += "," }
                value.write(to: &out)
            }
            out += "]"
        case .object(let object): object.write(to: &out)
        }
    }

    fileprivate static func write(_ text: String, to out: inout String) {
        out += "\""
        defer { out += "\"" }
        // Most texts need no escape; U+2028 and U+2029 begin with E2
        if text.utf8.allSatisfy({ $0 >= 0x20 && $0 != 0x22 && $0 != 0x5C && $0 != 0xE2 }) { out += text; return }
        for c in text.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{0}"..."\u{1F}", "\u{2028}", "\u{2029}": out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(c)
            }
        }
    }
}

extension JsonObject: CustomStringConvertible {
    var description: String { Json.object(self).description }

    fileprivate func write(to out: inout String) {
        out += "{"
        for (i, field) in fields.enumerated() {
            if i > 0 { out += "," }
            Json.write(field.name, to: &out)
            out += ":"
            field.value.write(to: &out)
        }
        out += "}"
    }
}

// MARK: - Reading

extension Json {
    /// `text` as JSON; nil when it is not, or nested more than ``Reader/maxDepth`` deep.
    init?(parsing text: String) {
        var text = text
        let value = text.withUTF8 { bytes -> Json? in
            var reader = Reader(bytes: bytes)
            guard let value = reader.value(depth: 0) else { return nil }
            reader.skipSpace()
            return reader.at == bytes.count ? value : nil
        }
        guard let value else { return nil }
        self = value
    }

    struct Reader {
        static let maxDepth = 64
        let bytes: UnsafeBufferPointer<UInt8>
        var at = 0

        init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

        private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

        mutating func skipSpace() { while let c = next, c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 { at += 1 } }

        private mutating func take(_ c: Character) -> Bool {
            guard next == c.asciiValue else { return false }
            at += 1
            return true
        }

        private mutating func literal(_ word: StaticString, _ value: Json) -> Json? {
            let count = word.utf8CodeUnitCount
            guard at + count <= bytes.count, memcmp(bytes.baseAddress! + at, word.utf8Start, count) == 0 else { return nil }
            at += count
            return value
        }

        mutating func value(depth: Int) -> Json? {
            guard depth <= Self.maxDepth else { return nil }
            skipSpace()
            switch next {
            case UInt8(ascii: "{"): return object(depth: depth)
            case UInt8(ascii: "["): return list(depth: depth)
            case UInt8(ascii: "\""): return string().map(Json.text)
            case UInt8(ascii: "t"): return literal("true", .flag(true))
            case UInt8(ascii: "f"): return literal("false", .flag(false))
            case UInt8(ascii: "n"): return literal("null", .null)
            default: return number()
            }
        }

        private mutating func object(depth: Int) -> Json? {
            at += 1
            var object = JsonObject()
            skipSpace()
            if take("}") { return .object(object) }
            while true {
                skipSpace()
                guard next == UInt8(ascii: "\""), let name = string() else { return nil }
                skipSpace()
                guard take(":"), let value = value(depth: depth + 1) else { return nil }
                object.append(name, value)
                skipSpace()
                if take("}") { return .object(object) }
                guard take(",") else { return nil }
            }
        }

        private mutating func list(depth: Int) -> Json? {
            at += 1
            var list: [Json] = []
            skipSpace()
            if take("]") { return .list(list) }
            while true {
                guard let value = value(depth: depth + 1) else { return nil }
                list.append(value)
                skipSpace()
                if take("]") { return .list(list) }
                guard take(",") else { return nil }
            }
        }

        private mutating func number() -> Json? {
            let start = at
            func isDigit(_ c: UInt8?) -> Bool { c.map { $0 >= 0x30 && $0 <= 0x39 } == true }
            func digits(_ r: inout Reader) -> Bool {
                guard isDigit(r.next) else { return false }
                while isDigit(r.next) { r.at += 1 }
                return true
            }
            _ = take("-")
            if take("0") { if isDigit(next) { return nil } } else if !digits(&self) { return nil }
            if take("."), !digits(&self) { return nil }
            if take("e") || take("E") {
                if !take("+") { _ = take("-") }
                if !digits(&self) { return nil }
            }
            return .number(String(decoding: bytes[start..<at], as: UTF8.self))
        }

        private mutating func string() -> String? {
            at += 1
            var out = ""
            var start = at
            while let c = next {
                switch c {
                case UInt8(ascii: "\""):
                    // Most texts have no escape: one copy
                    let rest = String(decoding: bytes[start..<at], as: UTF8.self)
                    at += 1
                    return out.isEmpty ? rest : out + rest
                case UInt8(ascii: "\\"):
                    out += String(decoding: bytes[start..<at], as: UTF8.self)
                    at += 1
                    guard let escape = escape() else { return nil }
                    out.unicodeScalars.append(escape)
                    start = at
                case 0..<0x20: return nil
                default: at += 1
                }
            }
            return nil
        }

        private mutating func escape() -> Unicode.Scalar? {
            guard let c = next else { return nil }
            at += 1
            switch c {
            case UInt8(ascii: "\""): return "\""
            case UInt8(ascii: "\\"): return "\\"
            case UInt8(ascii: "/"): return "/"
            case UInt8(ascii: "b"): return "\u{8}"
            case UInt8(ascii: "f"): return "\u{C}"
            case UInt8(ascii: "n"): return "\n"
            case UInt8(ascii: "r"): return "\r"
            case UInt8(ascii: "t"): return "\t"
            case UInt8(ascii: "u"):
                guard let unit = unit() else { return nil }
                guard unit & 0xFC00 == 0xD800 else { return Unicode.Scalar(unit) ?? "\u{FFFD}" }
                // The first half of a pair
                let before = at
                if take("\\"), take("u"), let low = self.unit(), low & 0xFC00 == 0xDC00 {
                    return Unicode.Scalar(0x10000 + (UInt32(unit & 0x3FF) << 10) + UInt32(low & 0x3FF))
                }
                at = before
                return "\u{FFFD}"
            default: return nil
            }
        }

        private mutating func unit() -> UInt16? {
            guard at + 4 <= bytes.count else { return nil }
            var value: UInt16 = 0
            for _ in 0..<4 {
                guard let digit = Character(Unicode.Scalar(bytes[at])).hexDigitValue else { return nil }
                value = value << 4 | UInt16(digit)
                at += 1
            }
            return value
        }
    }
}
#endif
