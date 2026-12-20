#if os(macOS)
import Darwin
import Foundation

/// The local Discord client's IPC socket (`discord-ipc-N`), the channel Rich Presence uses (DiscordIpc.kt of DELOS for
/// Linux): no login, no network; when Discord does not run there is no socket and ``connect()`` says so. A frame is its
/// opcode and length (little-endian 32-bit each) and a JSON body. One thread.
final class DiscordIPC {
    static let opHandshake: Int32 = 0
    static let opFrame: Int32 = 1
    static let opClose: Int32 = 2
    private static let maxFrame = 1 << 20

    private let clientID: String
    private let sockets: () -> [String]
    private var socket: Int32 = -1

    init(clientID: String, sockets: @escaping () -> [String] = { DiscordIPC.socketPaths() }) {
        self.clientID = clientID
        self.sockets = sockets
    }

    var connected: Bool { socket >= 0 }

    /// Opens the first socket that answers the handshake; false when Discord does not run (or refused).
    func connect() -> Bool {
        close()
        for path in sockets() {
            guard let open = Self.open(path) else { continue }
            do {
                try Self.write(open, Self.opHandshake, ["v": 1, "client_id": clientID])
                let (op, body) = try Self.read(open)
                let reply = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                if op == Self.opFrame, reply?["evt"] as? String == "READY" {
                    socket = open
                    return true
                }
            } catch {}
            Darwin.close(open)
        }
        return false
    }

    /// Shows [activity] for the process [pid], or clears the presence for nil; false (and closed) when the socket broke.
    func setActivity(_ activity: [String: Any]?, pid: Int32) -> Bool {
        guard connected else { return false }
        let args: [String: Any] = ["pid": pid, "activity": activity ?? NSNull()]
        do {
            try Self.write(socket, Self.opFrame, ["cmd": "SET_ACTIVITY", "args": args, "nonce": UUID().uuidString])
            let (op, _) = try Self.read(socket)
            if op == Self.opClose { throw Failure.closed }
            return true
        } catch {
            close()
            return false
        }
    }

    func close() {
        if socket >= 0 { Darwin.close(socket) }
        socket = -1
    }

    enum Failure: Error {
        case closed
        case frame(Int)
        case io(Int32)
    }

    /// Where Discord's socket may be, sockets 0 to 9: the temp folders of [env] and the user's own temp folder [userTemp]
    /// (``userTempFolder()``), where Discord makes it.
    static func socketPaths(env: [String: String] = ProcessInfo.processInfo.environment, userTemp: String? = userTempFolder()) -> [String] {
        var roots: [String] = []
        for root in [env["TMPDIR"], userTemp, env["TMP"], env["TEMP"], "/tmp"].compactMap({ $0 }) {
            let trimmed = root.count > 1 && root.hasSuffix("/") ? String(root.dropLast()) : root
            if !trimmed.isEmpty, !roots.contains(trimmed) { roots.append(trimmed) }
        }
        return roots.flatMap { dir in (0...9).map { "\(dir)/discord-ipc-\($0)" } }
    }

    /// The user's temp folder, where Discord (and every app outside the sandbox) has `TMPDIR`: `/var/folders/xx/…/T`. In the
    /// App Sandbox `TMPDIR` and `_CS_DARWIN_USER_TEMP_DIR` are the app's container, but the user's folder
    /// (`_CS_DARWIN_USER_DIR`, `/var/folders/xx/…/0/` with the app's own folder appended) still names the real one.
    static func userTempFolder(userDir: String? = confstrPath(_CS_DARWIN_USER_DIR)) -> String? {
        guard let userDir, let zero = userDir.range(of: "/0/") else { return nil }
        return String(userDir[..<zero.lowerBound]) + "/T"
    }

    static func confstrPath(_ name: Int32) -> String? {
        let size = confstr(name, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(name, &buffer, size) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func frame(_ op: Int32, _ body: Data) -> Data {
        var data = Data(capacity: 8 + body.count)
        withUnsafeBytes(of: op.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(body.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(body)
        return data
    }

    /// A connected socket to [path], nil when nothing listens there.
    private static func open(_ path: String) -> Int32? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        // A Discord that quits mid-write ends the write with an error, not with SIGPIPE
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private static func write(_ fd: Int32, _ op: Int32, _ body: [String: Any]) throws {
        let data = frame(op, try JSONSerialization.data(withJSONObject: body))
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = send(fd, raw.baseAddress! + sent, raw.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw Failure.io(errno)
                }
                sent += n
            }
        }
    }

    private static func read(_ fd: Int32) throws -> (op: Int32, body: Data) {
        let header = try fill(fd, 8)
        let op = header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 0, as: Int32.self)) }
        let length = Int(header.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: Int32.self)) })
        guard (0...maxFrame).contains(length) else { throw Failure.frame(length) }
        return (op, try fill(fd, length))
    }

    private static func fill(_ fd: Int32, _ size: Int) throws -> Data {
        var data = Data(count: size)
        try data.withUnsafeMutableBytes { raw in
            var got = 0
            while got < size {
                let n = recv(fd, raw.baseAddress! + got, size - got, 0)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { throw Failure.io(n < 0 ? errno : 0) }
                got += n
            }
        }
        return data
    }
}
#endif
