import DelosCore
import Foundation

/// What a console returned on a successful registration (3.5). The registration key and the morning are credentials.
public struct PSRegisteredConsole: Sendable, Equatable {
    public let target: PSTarget
    /// The registration key bytes (ASCII hex text, ≤ 16 bytes).
    public let registKey: [UInt8]
    /// RP-Key, 16 bytes: the input of the session key derivation.
    public let morning: [UInt8]
    public let mac: [UInt8]
    public let nickname: String?
    public let keyType: Int?

    public init(target: PSTarget, registKey: [UInt8], morning: [UInt8], mac: [UInt8], nickname: String? = nil, keyType: Int? = nil) {
        self.target = target
        self.registKey = registKey
        self.morning = morning
        self.mac = mac
        self.nickname = nickname
        self.keyType = keyType
    }
}

/// Registration failure reasons the console reports in RP-Application-Reason (3.5).
public enum PSRegistrationError: UInt64, Sendable {
    case failed = 0x80108b09, invalidPSNID = 0x80108b02, inUse = 0x80108b10
    case crashed = 0x80108b15, rpVersion = 0x80108b11, unknown = 0x80108bff

    public static func of(_ code: UInt64) -> Self { Self(rawValue: code) ?? .unknown }
}

/// The registration request (3.4): a 0x1E0-byte filler carrying the aeropause (the ambassador in disguise), then the inner header
/// encrypted with the registration crypt at counter 0. The builders are pure so the test vectors cover them.
struct PSRegistrationRequest: Sendable {
    static let clientType = "dabfa2ec873de5839bee8d3f4c0239c4282c07c25c6077a2931afcf0adc0d34f"
    let target: PSTarget
    let accountID: [UInt8]
    let ambassador: [UInt8]
    /// The filler the reference uses ('A'): key0_off = 1, key1_off = 8.
    let key0Off = 1
    let key1Off = 8
    let crypt: RPCrypt
    /// The `HOST` header: a dummy address on the LAN; the internet registration sends the client's address (Remote/).
    let hostHeader: String
    /// The internet registration's aeropause (``PSInternetRegistration/aeropause(target:ambassador:key1Off:)``), 9.9.
    private let internet: Bool

    init(target: PSTarget, accountID: [UInt8], pin: UInt32, ambassador: [UInt8] = SecureRandom.bytes(16)) {
        precondition(accountID.count == 8 && ambassador.count == 16)
        self.target = target
        self.accountID = accountID
        self.ambassador = ambassador
        crypt = .registration(target: target, ambassador: ambassador, pin: pin, key0Off: 1)
        hostHeader = "10.0.2.15"
        internet = false
    }

    /// The registration made at every internet connection (9.9): the LAN request with another bright and aeropause, no PIN,
    /// and the client's LAN address as `HOST`. [customData1] is what the console published (9.5), [data1] and [data2] the
    /// values sent with the start command (PsInternetRegistrationRequest of DELOS for Android).
    init(internet target: PSTarget, accountID: [UInt8], customData1: [UInt8], data1: [UInt8], data2: [UInt8], clientAddress: String,
         ambassador: [UInt8] = SecureRandom.bytes(16)) {
        precondition(accountID.count == 8 && ambassador.count == 16)
        precondition(customData1.count == 16 && data1.count == 16 && data2.count == 16, "customData1, data1 and data2 are 16 bytes")
        precondition(!target.isPre10, "internet registration needs PS4 10.0 or PS5")
        self.target = target
        self.accountID = accountID
        self.ambassador = ambassador
        crypt = RPCrypt(target: target, bright: PSInternetRegistration.bright(target: target, customData1: customData1, data1: data1,
                                                                               data2: data2, key0Off: 1), ambassador: ambassador)
        hostHeader = clientAddress
        internet = true
    }

    func aeropause() -> [UInt8] {
        if internet { return PSInternetRegistration.aeropause(target: target, ambassador: ambassador, key1Off: key1Off) }
        return (0..<16).map { i in
            let a = ambassador[i]
            switch target {
            case .ps4v8, .ps4v9:
                return (a &- UInt8(i) &- 0x29) ^ PsConstants.echoB[i]
            case .ps4v10:
                return (a ^ PsConstants.keys1Ps4[i * 32 + key1Off]) &+ 0x29 &+ UInt8(i)
            case .ps5v1:
                return (a ^ PsConstants.keys1Ps5[i * 32 + key1Off]) &- 0x2d &+ UInt8(i)
            }
        }
    }

    func innerHeader() -> String {
        "Client-Type: \(target.isPre10 ? "Windows" : Self.clientType)\r\nNp-AccountId: \(PSAccountID.toBase64(accountID))\r\n"
    }

    func payload() -> [UInt8] {
        var out = [UInt8](repeating: 0x41, count: 0x1e0)
        let aero = aeropause()
        if target.isPre10 {
            out.replaceSubrange(0x11c..<0x12c, with: aero)
        } else {
            out.replaceSubrange(0xc7..<0xcf, with: aero[8..<16])
            out.replaceSubrange(0x191..<0x199, with: aero[0..<8])
        }
        out.append(contentsOf: crypt.encrypt(0, Array(innerHeader().utf8)))
        return out
    }

    /// The whole request: the HTTP header as the console expects it, literal quirks included, then the payload.
    func bytes() -> [UInt8] {
        let body = payload()
        var head = "POST \(target.registPath) HTTP/1.1\r\n HTTP/1.1\r\nHOST: \(hostHeader)\r\n"
        head += "User-Agent: remoteplay Windows\r\nConnection: close\r\nContent-Length: \(body.count)\r\n"
        if target != .ps4v8 { head += "RP-Version: \(target.rpVersion)\r\n" }
        return Array((head + "\r\n").utf8) + body
    }

    /// Decrypts and reads the body of a 200 answer; nil when a required key is missing.
    func parseBody(_ body: [UInt8]) -> PSRegisteredConsole? {
        let fields = PSHTTPResponse.fields(PSHTTPResponse.latin1(crypt.decrypt(0, body)).components(separatedBy: "\r\n"), lowercase: false)
        let prefix = target.isPS5 ? "PS5" : "PS4"
        guard let regist = Self.decodeHex(fields["\(prefix)-RegistKey"]),
              let morning = Self.decodeHex(fields["RP-Key"]), morning.count == 16,
              let mac = Self.decodeHex(fields["\(prefix)-Mac"]), mac.count == 6 else { return nil }
        return PSRegisteredConsole(target: target, registKey: Array(regist.prefix(16)), morning: morning, mac: mac,
                                   nickname: fields["\(prefix)-Nickname"], keyType: fields["RP-KeyType"].flatMap(Int.init))
    }

    private static func decodeHex(_ text: String?) -> [UInt8]? {
        guard let text, text.utf8.count.isMultiple(of: 2),
              text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        return Hex.bytes(text)
    }
}

/// Registration (3.3–3.5), while the console shows its pairing screen. Owns each short-lived UDP/TCP connection.
public actor PSRegistration {
    public init() {}

    public func register(host: String, port: UInt16 = 9295, target: PSTarget, accountID: [UInt8], pin: UInt32) async throws -> PSRegisteredConsole {
        guard accountID.count == 8 else { throw PSControlError.invalidResponse("account id must be 8 bytes") }
        try await searchRegistration(host: host, target: target)
        try await Task.sleep(for: .milliseconds(100))
        let request = PSRegistrationRequest(target: target, accountID: accountID, pin: pin)
        let connection = PSNetworkConnection(host: host, port: port, udp: false)
        do {
            try await connection.connect(timeout: 3)
            try await connection.send(Data(request.bytes()), timeout: 3)
            let response = try await connection.readResponse(timeout: 3)
            guard response.status == 200 else {
                throw PSControlError.refused("registration: \(PSRegistrationError.of(response.reason ?? 0))", status: response.status, reason: response.reason)
            }
            guard let text = response.header("Content-Length"), let length = Int(text), length >= 0 else {
                throw PSControlError.invalidResponse("registration answer without a length")
            }
            let body = try await connection.readExactly(length, timeout: 3)
            guard let console = request.parseBody(Array(body)) else { throw PSControlError.invalidResponse("registration answer is missing a key") }
            await connection.close()
            return console
        } catch {
            await connection.close()
            throw error
        }
    }

    /// SRC2/SRC3 to UDP 9295, waits for RES2/RES3; a silent console has no pairing screen open.
    private func searchRegistration(host: String, target: PSTarget) async throws {
        let connection = PSNetworkConnection(host: host, port: 9295, udp: true)
        do {
            try await connection.connect(timeout: 3)
            try await connection.send(Data((target.isPS5 ? "SRC3\0" : "SRC2\0").utf8), timeout: 3)
            let until = ContinuousClock.now.advanced(by: .seconds(3))
            while ContinuousClock.now < until {
                let data = try await connection.receiveDatagram(timeout: PSNetworkConnection.seconds(until - .now))
                if String(decoding: data.prefix(4), as: UTF8.self) == (target.isPS5 ? "RES3" : "RES2") {
                    await connection.close()
                    return
                }
            }
            throw PSControlError.timedOut
        } catch {
            await connection.close()
            if error is CancellationError { throw error }
            throw PSControlError.invalidResponse("the console does not answer: open Settings › System › Remote Play › Pair Device on it")
        }
    }
}
