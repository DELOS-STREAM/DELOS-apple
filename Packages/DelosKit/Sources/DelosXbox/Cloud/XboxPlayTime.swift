#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Foundation

/// The port to an answer in bytes: the status and the body. Blocking.
protocol XboxBytes: Sendable {
    func get(_ url: String, _ headers: [String: String]) throws(XboxNoAnswer) -> (code: Int, body: Data)
}

/// ``XboxBytes`` over the account's session.
struct URLSessionXboxBytes: XboxBytes {
    func get(_ url: String, _ headers: [String: String]) throws(XboxNoAnswer) -> (code: Int, body: Data) {
        guard let address = URL(string: url) else { throw XboxNoAnswer(reason: "address") }
        var call = URLRequest(url: address)
        headers.forEach { call.setValue($1, forHTTPHeaderField: $0) }
        let answer = try XboxCall.run(call, limitMs: 15_000, maxBytes: 1024 * 1024)
        return (answer.response.statusCode, answer.body)
    }
}

/// The hours of the account's plan in the cloud (XboxPlayTime.kt): a protocol buffer, asked for with a Store token. Blocking.
struct XboxPlayTime: Sendable {
    let tokens: XboxTokens
    let log: XboxLog
    var http: any XboxBytes = URLSessionXboxBytes()
    var wall: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The answers for `market`, the last one being the good one if any is; a country the service does not know is refused with 400, then the USA's.
    func answers(_ market: String) throws(XboxException) -> [(code: Int, body: Data)] {
        let headers = try ["Authorization": tokens.storeToken().authorization, "Accept": "application/x-protobuf", "Calling-App-Name": "Play Xbox",
                           "Calling-App-Version": "1.0", "MS-CV": "\(UUID().uuidString.lowercased().replacing("-", with: "").prefix(22)).0"]
        var found: [(code: Int, body: Data)] = []
        for country in market == "US" ? ["US"] : [market, "US"] {
            do {
                found.append(try http.get("\(Self.url)?market=\(country)&offering=\(XboxOffering.cloud.id)", headers))
            } catch {
                throw XboxException(XboxStop.isStopped ? .cancelled : .noNetwork, Self.step)
            }
            if found.last?.code != 400 { break }
        }
        return found
    }

    /// The hours of the plan; nil when the service names none for this account. What was bought and the games with advertisements have times of their
    /// own, which say nothing of the plan.
    func time(_ market: String) throws(XboxException) -> CloudTime? {
        let (status, body) = try answers(market).last!
        log.line("\(Self.step): HTTP \(status)")
        if status != 200 { throw XboxException(.refused, Self.step, status, errorCode(String(decoding: body, as: UTF8.self))) }
        guard let times = Self.times(body) else { throw XboxException(.unreadable, Self.step, status) }
        guard let time = times.first(where: { $0.kind == Self.plan }), let left = time.number(2) else { return nil }
        let counted = time.number(3).flatMap { $0 > 0 ? $0 : nil }
        log.line("\(Self.step): \(left) s left of \(time.number(4).map(String.init) ?? "?") s, counted \(counted.map { "\(wall() / 1000 - $0) s ago" } ?? "at no said time")")
        if left < 0 { return CloudTime(leftMinutes: 0, totalMinutes: nil, unlimited: true) }
        let resets: CloudReset? = switch time.number(5) {
        case 2: .daily
        case 3: .weekly
        case 4: .monthly
        default: nil
        }
        return CloudTime(leftMinutes: Int(left / 60), totalMinutes: time.number(4).flatMap { $0 > 0 ? Int($0 / 60) : nil }, resets: resets,
                         leftSeconds: Int(left), countedAt: counted)
    }

    /// One time of the answer: its `kind` (``plan``, ``bought`` or ``advertisements``) and its `fields`.
    struct Time {
        let kind: Int
        let fields: [Field]
        func number(_ n: Int) -> Int64? { fields.first { $0.number == n }?.value }
    }

    /// One field of a message: its `number` with a varint, or the bytes of a text or a message inside.
    struct Field {
        let number: Int
        let value: Int64?
        let bytes: Data?
    }

    private static let url = "https://contentaccess.exp.xboxservices.com/all/v1"
    private static let step = "play time"
    static let plan = 2
    static let bought = 3
    static let advertisements = 4

    /// The times in `body`, by the description's layout; nil when it is no protocol buffer.
    static func times(_ body: Data) -> [Time]? {
        guard let root = fields(body) else { return nil }
        func inside(_ list: [Field], _ number: Int) -> [[Field]] { list.filter { $0.number == number }.compactMap { $0.bytes.flatMap(fields) } }
        return inside(root, 3).flatMap { inside($0, 2) }.flatMap { data in
            data.filter { (plan...advertisements).contains($0.number) }.compactMap { f in f.bytes.flatMap(fields).map { Time(kind: f.number, fields: $0) } }
        }
    }

    /// The fields of a message; nil when `data` is none.
    static func fields(_ data: Data) -> [Field]? {
        var at = data.startIndex
        func varint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard at < data.endIndex else { return nil }
                let b = data[at]
                at += 1
                if shift < 64 { value |= UInt64(b & 0x7F) << UInt64(shift) }
                if b & 0x80 == 0 { return value }
            }
            return nil
        }
        var found: [Field] = []
        while at < data.endIndex {
            guard let key = varint(), (1...100_000).contains(key >> 3) else { return nil }
            let number = Int(key >> 3)
            let size: UInt64
            switch key & 7 {
            case 0:
                guard let value = varint() else { return nil }
                found.append(Field(number: number, value: Int64(bitPattern: value), bytes: nil))
                continue
            case 1: size = 8
            case 2:
                guard let length = varint() else { return nil }
                size = length
            case 5: size = 4
            default: return nil
            }
            guard size <= UInt64(data.endIndex - at) else { return nil }
            found.append(Field(number: number, value: nil, bytes: data[at..<at + Int(size)]))
            at += Int(size)
        }
        return found
    }
}
#endif
