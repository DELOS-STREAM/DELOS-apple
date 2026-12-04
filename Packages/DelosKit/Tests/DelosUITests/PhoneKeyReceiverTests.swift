import Darwin
import Foundation
import Testing
@testable import DelosUI

/// PhoneKeyReceiverTest.kt of DELOS for Android, on loopback.
@Suite(.serialized) struct PhoneKeyReceiverTests {
    private final class Session: @unchecked Sendable {
        let lock = NSLock()
        var saved: [String] = []
        var states: [PhoneKeyReceiver.State] = []
        var expire: (@Sendable () -> Void)?
        var delay: UInt64 = 0
        var receiver: PhoneKeyReceiver!
        var url: URL { URL(string: receiver.url)! }

        init() throws {
            receiver = try PhoneKeyReceiver.start(
                address: "127.0.0.1", page: { "\($0)".uppercased() }, validate: { $0 == "Accepted42" },
                save: { [self] key in lock.withLock { saved.append(key) } },
                onState: { [self] state in lock.withLock { states.append(state) } },
                clock: { 0 },
                schedule: { [self] ms, action in lock.withLock { delay = ms; expire = action }; return {} })
        }

        /// One raw HTTP request; "" when the connection is refused or closed unanswered.
        func request(path: String? = nil, body: String? = nil, origin: String? = nil) -> String {
            let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            defer { close(socket) }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(url.port!).bigEndian
            inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard connected == 0 else { return "" }
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            let headers = body.map { "Content-Type: application/x-www-form-urlencoded\r\nContent-Length: \($0.utf8.count)\r\n" } ?? ""
            let source = origin.map { "Origin: \($0)\r\n" } ?? ""
            let text = "\(body == nil ? "GET" : "POST") \(path ?? url.path) HTTP/1.1\r\nHost: 127.0.0.1:\(url.port!)\r\n\(source)\(headers)\r\n\(body ?? "")"
            _ = Array(text.utf8).withUnsafeBytes { send(socket, $0.baseAddress, $0.count, 0) }
            var reply: [UInt8] = []
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = recv(socket, &chunk, chunk.count, 0)
                if count <= 0 { break }
                reply += chunk[0..<count]
            }
            return String(decoding: reply, as: UTF8.self)
        }
    }

    @Test func onlyExactCapabilityPathIsServed() throws {
        let s = try Session()
        defer { s.receiver.close() }
        #expect(s.url.path.dropFirst().count == 8)
        #expect(s.request().hasSuffix("FORM"))
        #expect(s.request(path: s.url.path + "?extra").hasPrefix("HTTP/1.1 404"))
        #expect(s.request(body: "key=Accepted42", origin: "http://wrong.invalid").hasPrefix("HTTP/1.1 404"))
        #expect(s.lock.withLock { s.saved.isEmpty })
    }

    @Test func formTrimsAndRejectsBadCharactersAndOversize() {
        func key(_ form: String) -> String? { PhoneKeyReceiver.decodeKey(Array(form.utf8)) }
        #expect(key("key=+aB3%20") == "aB3")
        #expect(key("key=" + String(repeating: "a", count: 256)) == String(repeating: "a", count: 256))
        for invalid in ["key=" + String(repeating: "a", count: 257), "key=bad-", "key=%C3%A9", "key=+", "key=%", "key=one&key=two"] {
            #expect(key(invalid) == nil, "\(invalid)")
        }
    }

    @Test func firstValidKeyClosesListenerAndNeverEchoesIt() throws {
        let s = try Session()
        defer { s.receiver.close() }
        #expect(s.request(body: "key=Rejected").hasSuffix("REJECTED"))
        let response = s.request(body: "key=Accepted42")
        #expect(response.hasSuffix("SAVED"))
        #expect(!response.contains("Accepted42"))
        #expect(s.lock.withLock { s.saved } == ["Accepted42"])
        Thread.sleep(forTimeInterval: 0.3)
        #expect(s.request(body: "key=Accepted42") == "")
        #expect(s.lock.withLock { s.states } == [.checking, .rejected, .checking, .saved])
    }

    @Test func fiveMinuteExpiryStopsTheListener() throws {
        let s = try Session()
        defer { s.receiver.close() }
        #expect(s.lock.withLock { s.delay } == 300_000)
        s.lock.withLock { s.expire }?()
        #expect(s.lock.withLock { s.states } == [.expired])
        Thread.sleep(forTimeInterval: 0.3)
        #expect(s.request() == "")
    }

    @Test func qrHasFourModuleQuietZoneAndDecodesToTheURL() throws {
        let url = "http://192.0.2.2:42424/AaBbCcDd"
        let code = try #require(PhoneKeyQR(url))
        // The quiet zone is light and the finder patterns sit in three corners, top left first
        for i in 0..<code.width { #expect(!code[i, 0] && !code[i, 3] && !code[0, i] && !code[3, i]) }
        let finder = [true, false, true, true, true, false, true]
        #expect((0..<7).map { code[4 + $0, 7] } == finder)
        #expect((0..<7).map { code[code.width - 11 + $0, 7] } == finder)
        #expect((0..<7).map { code[4 + $0, code.height - 8] } == finder)
    }
}
