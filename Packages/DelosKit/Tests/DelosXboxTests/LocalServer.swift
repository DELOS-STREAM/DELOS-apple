#if DELOS_XBOX
import Foundation

/// An HTTP server on this Mac for one test: answers every request by its path and remembers it. It is closed when it goes.
final class LocalServer: @unchecked Sendable {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let text: String
    }
    /// `status` with its words, as "200 OK"; ``silence``: no answer ever.
    struct Answer {
        var status = "200 OK"
        var headers: [String: String] = [:]
        var body = Data()
        var hangs = false
        static let silence = Answer(hangs: true)
    }

    private let socket: Int32
    let port: UInt16
    private let lock = NSLock()
    private var asked: [Request] = []
    private var open: [Int32] = []
    var requests: [Request] { lock.withLock { asked } }

    init(_ answer: @escaping @Sendable (Request) -> Answer) {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = bind(socket, $0, size)
                _ = getsockname(socket, $0, &size)
            }
        }
        listen(socket, 8)
        port = UInt16(bigEndian: address.sin_port)
        self.socket = socket
        Thread { [weak self] in
            while true {
                let client = accept(socket, nil, nil)
                if client < 0 { return }
                self?.serve(client, answer)
            }
        }.start()
    }

    func url(_ path: String = "/") -> String { "http://127.0.0.1:\(port)\(path)" }

    private func serve(_ client: Int32, _ answer: (Request) -> Answer) {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        let end = Data("\r\n\r\n".utf8)
        func more() -> Bool {
            let n = recv(client, &buffer, buffer.count, 0)
            if n > 0 { data.append(contentsOf: buffer[0..<n]) }
            return n > 0
        }
        while data.range(of: end) == nil { if !more() { close(client); return } }
        let split = data.range(of: end)!
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            if let colon = line.firstIndex(of: ":") { headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        while data.count - split.upperBound < length { if !more() { break } }
        let first = head[0].split(separator: " ")
        let request = Request(method: String(first[0]), path: String(first[1]), headers: headers, text: String(decoding: data[split.upperBound...], as: UTF8.self))
        lock.withLock { asked.append(request) }
        let answer = answer(request)
        if answer.hangs { lock.withLock { open.append(client) }; return }
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var out = "HTTP/1.1 \(answer.status)\r\nContent-Length: \(answer.body.count)\r\nConnection: close\r\n"
        for (name, value) in answer.headers { out += "\(name): \(value)\r\n" }
        var bytes = Data((out + "\r\n").utf8) + answer.body
        while !bytes.isEmpty {
            let n = bytes.withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
            if n <= 0 { break }
            bytes.removeFirst(n)
        }
        close(client)
    }

    func stop() {
        close(socket)
        lock.withLock { open.forEach { close($0) }; open = [] }
    }
}
#endif
